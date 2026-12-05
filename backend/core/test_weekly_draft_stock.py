from django.test import TestCase
from rest_framework.test import APIRequestFactory, force_authenticate

from core.models import Doctor, Hospital, Product, SampleRequest, StaffSampleInventory, User
from core.views import sample_request_weekly_draft


class WeeklyDraftStockTests(TestCase):
    def setUp(self):
        self.staff = User.objects.create(username='draft-staff')
        self.other = User.objects.create(username='draft-other')
        hospital = Hospital.objects.create(name='Hospital', created_by=self.staff)
        self.doctor = Doctor.objects.create(name='Doctor', hospital=hospital, created_by=self.staff)
        self.product = Product.objects.create(name='Product')
        SampleRequest.objects.create(staff=self.staff, doctor=self.doctor,
            product=self.product, request_type='doctor_asked',
            quantity_requested=20, quantity_given=2, status='pending')
        StaffSampleInventory.objects.create(staff=self.staff, product=self.product, quantity=4)
        for status in ['pending', 'pending_supervisor', 'supervisor_approved']:
            SampleRequest.objects.create(staff=self.staff, product=self.product,
                request_type='owner_request', quantity_requested=2, status=status)
        SampleRequest.objects.create(staff=self.other, product=self.product,
            request_type='owner_request', quantity_requested=100, status='pending')

    def draft(self):
        request = APIRequestFactory().get('/sample-requests/weekly-draft/')
        force_authenticate(request, user=self.staff)
        response = sample_request_weekly_draft(request)
        self.assertEqual(response.status_code, 200)
        return response.data['items']

    def test_draft_subtracts_stock_and_all_pending_stages_for_this_staff(self):
        item, = self.draft()
        self.assertEqual(item['total_requested'], 18)
        self.assertEqual(item['current_stock'], 4)
        self.assertEqual(item['pending_quantity'], 6)
        self.assertEqual(item['quantity_requested'], 8)

    def test_fully_covered_demand_does_not_create_another_request(self):
        StaffSampleInventory.objects.filter(staff=self.staff).update(quantity=30)
        self.assertEqual(self.draft(), [])
