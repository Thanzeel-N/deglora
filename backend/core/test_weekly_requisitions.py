from datetime import date
from django.test import TestCase
from django.utils import timezone
from rest_framework.test import APIClient
from .models import (User, Product, SampleRequest, ProductNotification,
                     Hospital, Doctor, StaffSampleInventory)
from .weekly_samples import period_start


class WeeklyRequisitionTests(TestCase):
    def setUp(self):
        self.staff = User.objects.create(username='staff', role='staff')
        self.owner = User.objects.create(username='owner', role='owner')
        self.product = Product.objects.create(name='Sample')
        self.client = APIClient()
        self.client.force_authenticate(self.staff)

    def submit(self, items=None):
        return self.client.post('/api/sample-requests/batch-owner-request/', {'items': items if items is not None else [
            {'product_id': self.product.pk, 'quantity_requested': 5, 'notes': 'For clinic'}]}, format='json')

    def test_catch_up_period_crosses_year_boundary(self):
        self.assertEqual(period_start(self.staff, date(2027, 1, 1)), date(2026, 12, 28))

    def test_submission_notifies_owner_and_retry_cannot_duplicate(self):
        self.assertEqual(self.submit().status_code, 201)
        self.assertTrue(ProductNotification.objects.filter(recipient=self.owner).exists())
        self.assertEqual(self.submit().status_code, 409)
        self.assertEqual(SampleRequest.objects.count(), 1)

    def test_invalid_batch_is_atomic_and_does_not_stamp_date(self):
        response = self.submit([
            {'product_id': self.product.pk, 'quantity_requested': 5},
            {'product_id': self.product.pk, 'quantity_requested': 'bad'},
        ])
        self.assertEqual(response.status_code, 400)
        self.assertFalse(SampleRequest.objects.exists())
        self.staff.refresh_from_db()
        self.assertIsNone(self.staff.last_sample_request_date)

    def test_empty_and_duplicate_products_rejected(self):
        self.assertEqual(self.submit([]).status_code, 400)
        item = {'product_id': self.product.pk, 'quantity_requested': 1}
        self.assertEqual(self.submit([item, item]).status_code, 400)

    def test_false_historical_stamp_can_be_recovered(self):
        self.staff.last_sample_request_date = timezone.localdate()
        self.staff.save()
        self.assertFalse(self.client.get('/api/sample-requests/weekly-draft/').data['submitted_this_period'])
        self.assertEqual(self.submit().status_code, 201)

    def test_supervisor_routing_is_preserved(self):
        supervisor = User.objects.create(username='supervisor', role='staff', is_supervisor=True, sup_can_approve_samples=True)
        self.staff.supervisor = supervisor
        self.staff.save()
        self.assertEqual(self.submit().status_code, 201)
        self.assertEqual(SampleRequest.objects.get().status, 'pending_supervisor')
        self.assertTrue(ProductNotification.objects.filter(recipient=supervisor).exists())

    def doctor_request(self, quantity=10, given=0):
        hospital = Hospital.objects.create(name='Clinic', created_by=self.staff)
        doctor = Doctor.objects.create(name='Doctor', hospital=hospital, created_by=self.staff)
        return SampleRequest.objects.create(staff=self.staff, doctor=doctor,
            product=self.product, request_type='doctor_asked', status='pending',
            quantity_requested=quantity, quantity_given=given)

    def test_draft_deducts_partial_delivery_stock_and_all_pending_stages(self):
        self.doctor_request(given=2)
        StaffSampleInventory.objects.create(staff=self.staff, product=self.product, quantity=2)
        for state in ['pending', 'pending_supervisor', 'supervisor_approved']:
            SampleRequest.objects.create(staff=self.staff, product=self.product,
                request_type='owner_request', status=state, quantity_requested=1)
        row = self.client.get('/api/sample-requests/weekly-draft/').data['items'][0]
        self.assertEqual(row['total_requested'], 8)
        self.assertEqual(row['pending_quantity'], 3)
        self.assertEqual(row['quantity_requested'], 3)

    def test_covered_demand_does_not_create_another_weekly_suggestion(self):
        self.doctor_request(quantity=5)
        StaffSampleInventory.objects.create(staff=self.staff, product=self.product, quantity=5)
        self.assertEqual(self.client.get('/api/sample-requests/weekly-draft/').data['items'], [])

    def test_rejected_requests_do_not_reduce_demand(self):
        self.doctor_request(quantity=5)
        SampleRequest.objects.create(staff=self.staff, product=self.product,
            request_type='owner_request', status='rejected', quantity_requested=5)
        row = self.client.get('/api/sample-requests/weekly-draft/').data['items'][0]
        self.assertEqual(row['quantity_requested'], 5)

    def test_inactive_supervisor_routes_to_owner(self):
        supervisor = User.objects.create(username='inactive', is_supervisor=True, is_active=False)
        self.staff.supervisor = supervisor
        self.staff.save()
        self.assertEqual(self.submit().status_code, 201)
        self.assertEqual(SampleRequest.objects.get().status, 'pending')
        self.assertFalse(ProductNotification.objects.filter(recipient=supervisor).exists())
        self.assertTrue(ProductNotification.objects.filter(recipient=self.owner).exists())

    def test_approval_retry_does_not_duplicate_inventory(self):
        self.assertEqual(self.submit().status_code, 201)
        request_id = SampleRequest.objects.get().pk
        self.client.force_authenticate(self.owner)
        url = f'/api/sample-requests/{request_id}/action/'
        self.assertEqual(self.client.post(url, {'action': 'approve'}).status_code, 200)
        self.assertEqual(self.client.post(url, {'action': 'approve'}).status_code, 409)
        self.assertEqual(StaffSampleInventory.objects.get().quantity, 5)

    def test_supervisor_stage_retry_does_not_repeat_owner_notifications(self):
        supervisor = User.objects.create(username='reviewer', is_supervisor=True)
        self.staff.supervisor = supervisor
        self.staff.save()
        self.assertEqual(self.submit().status_code, 201)
        request_id = SampleRequest.objects.get().pk
        self.client.force_authenticate(supervisor)
        url = f'/api/sample-requests/{request_id}/action/'
        self.assertEqual(self.client.post(url, {'action': 'supervisor_approve'}).status_code, 200)
        self.assertEqual(self.client.post(url, {'action': 'supervisor_approve'}).status_code, 409)
        self.assertEqual(ProductNotification.objects.filter(recipient=self.owner,
            notification_type='sample_request_submitted').count(), 1)

    def test_weekly_day_accepts_whitespace_and_case(self):
        self.staff.sample_request_day = ' friday '
        self.assertEqual(period_start(self.staff, date(2027, 1, 2)), date(2027, 1, 1))

    def test_expense_report_preserves_all_descriptions_and_claim_note(self):
        from .models import ExpenseClaim, ExpenseCategory, ExpenseItem
        claim = ExpenseClaim.objects.create(staff=self.staff, date=date(2026, 12, 1), remarks='Clinic travel', total_amount=100)
        category = ExpenseCategory.objects.create(name='Travel')
        ExpenseItem.objects.create(claim=claim, category=category, description='Bus fare', calculated_amount=60)
        ExpenseItem.objects.create(claim=claim, category=category, description='Taxi fare', calculated_amount=40)
        self.client.force_authenticate(self.owner)
        response = self.client.get('/api/reports/expenses/')
        self.assertEqual(response.status_code, 200)
        row = response.data['rows'][0]
        self.assertEqual(row['remarks'], 'Clinic travel')
        self.assertIn('Bus fare', row['description'])
        self.assertIn('Taxi fare', row['description'])
