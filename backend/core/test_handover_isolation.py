from importlib import import_module
from datetime import timedelta
from django.apps import apps
from django.db import connection
from django.test import TestCase
from django.utils import timezone
from rest_framework.test import APIClient, APIRequestFactory
from .models import (User, Doctor, Hospital, Product, DoctorPreferredProduct,
                     DoctorVisit, PunchSession, StaffDoctorPortfolio, StaffHandover,
                     DoctorPrescribing, SampleRequest, SampleGivenItem, ScheduledVisit)


class HandoverIsolationTests(TestCase):
    def record_visit(self, staff, days=0):
        timestamp = timezone.now() - timedelta(days=days)
        session, _ = PunchSession.objects.get_or_create(
            staff=staff, date=timezone.localdate(timestamp),
            defaults={'punch_in_time': timestamp})
        return DoctorVisit.objects.create(staff=staff, doctor=self.doctor,
                                         punch_session=session, visit_time=timestamp)

    def setUp(self):
        self.owner = User.objects.create(username='owner', role='owner')
        self.source = User.objects.create(username='source')
        self.b = User.objects.create(username='b')
        self.c = User.objects.create(username='c')
        hospital = Hospital.objects.create(name='Hospital', created_by=self.owner)
        self.doctor = Doctor.objects.create(name='Doctor', hospital=hospital, created_by=self.source)
        self.product = Product.objects.create(name='Original')
        self.new_product = Product.objects.create(name='New')
        DoctorPreferredProduct.objects.create(doctor=self.doctor, product=self.product)
        self.client = APIClient()
        self.client.force_authenticate(self.owner)
        for staff in (self.b, self.c):
            response = self.client.post('/api/staff-handovers/',
                {'source': self.source.pk, 'recipient': staff.pk}, format='json')
            self.assertEqual(response.status_code, 201, response.data)
        self.url = f'/api/doctors/{self.doctor.pk}/'

    def products(self, user):
        self.client.force_authenticate(user)
        return [p['id'] for p in self.client.get(self.url).data['preferred_products']]

    def test_staff_visit_filters_and_reports_do_not_mix_shared_doctor(self):
        b_visit = self.record_visit(self.b)
        self.record_visit(self.c)
        for viewer in (self.owner, self.b):
            self.client.force_authenticate(viewer)
            response = self.client.get('/api/visits/', {'doctor': self.doctor.pk, 'staff_id': self.b.pk})
            self.assertEqual([r['id'] for r in response.data['results']], [b_visit.pk])
        self.client.force_authenticate(self.owner)
        report = self.client.get('/api/reports/doctor-visits/', {'staff_id': self.b.pk})
        self.assertEqual(report.data['total_visits'], 1)
        report = self.client.get('/api/reports/doctor-visits/', {'staff_ids': f'{self.b.pk},{self.c.pk}'})
        self.assertEqual(report.data['total_visits'], 2)

    def test_prescribing_is_separate_for_recipients_and_source_history(self):
        records = {staff.pk: DoctorPrescribing.objects.create(doctor=self.doctor,
            product=self.product, recorded_by=staff) for staff in (self.source, self.b, self.c)}
        self.client.force_authenticate(self.b)
        rows = self.client.get('/api/doctor-prescribing/', {'doctor': self.doctor.pk}).data['results']
        self.assertEqual({r['id'] for r in rows}, {records[self.source.pk].pk, records[self.b.pk].pk})
        grant = StaffHandover.objects.get(recipient=self.b)
        rows = self.client.get(f'/api/staff-handovers/{grant.pk}/history/', {'kind': 'prescribing'}).data['results']
        self.assertEqual([r['id'] for r in rows], [records[self.source.pk].pk])
        self.client.force_authenticate(self.owner)
        rows = self.client.get('/api/doctor-prescribing/', {'doctor': self.doctor.pk, 'staff_id': self.c.pk}).data['results']
        self.assertEqual([r['id'] for r in rows], [records[self.c.pk].pk])

    def test_supervisor_sample_filters_do_not_include_other_staff(self):
        supervisor = User.objects.create(username='manager', is_supervisor=True)
        for staff in (self.b, self.c):
            staff.supervisor = supervisor
            staff.save()
            SampleRequest.objects.create(staff=staff, doctor=self.doctor,
                product=self.product, request_type='doctor_asked')
            SampleGivenItem.objects.create(staff=staff, doctor=self.doctor,
                product=self.product, quantity=1)
        outsider = User.objects.create(username='outside')
        SampleGivenItem.objects.create(staff=outsider, doctor=self.doctor, product=self.product, quantity=1)
        self.client.force_authenticate(supervisor)
        for endpoint in ['/api/sample-requests/', '/api/sample-inventory/all-given-logs/',
                         f'/api/sample-inventory/product-given-log/{self.product.pk}/']:
            response = self.client.get(endpoint, {'staff_id': self.b.pk, 'doctor_id': self.doctor.pk})
            self.assertEqual(response.status_code, 200)
            self.assertEqual(len(response.data), 1)
        self.assertEqual(len(self.client.get('/api/sample-inventory/all-given-logs/').data), 2)

    def test_handover_does_not_share_or_allow_editing_source_schedule(self):
        source_schedule = ScheduledVisit.objects.create(staff=self.source,
            doctor=self.doctor, scheduled_date=timezone.localdate())
        own_schedule = ScheduledVisit.objects.create(staff=self.b,
            doctor=self.doctor, scheduled_date=timezone.localdate())
        self.client.force_authenticate(self.b)
        data = self.client.get('/api/scheduled-visits/').data
        rows = data['results'] if isinstance(data, dict) else data
        self.assertEqual([r['id'] for r in rows], [own_schedule.pk])
        self.assertEqual(self.client.patch(f'/api/scheduled-visits/{source_schedule.pk}/',
            {'is_completed': True}, format='json').status_code, 404)

    def test_selected_joint_visit_participant_can_read_but_not_change_source_products(self):
        supervisor = User.objects.create(username='joint-manager', is_supervisor=True)
        visit = self.record_visit(self.source)
        visit.abm_supervisor = supervisor
        visit.save(update_fields=['abm_supervisor'])
        self.client.force_authenticate(self.owner)
        response = self.client.get(self.url, {'staff_id': supervisor.pk})
        self.assertEqual(response.status_code, 200)
        self.assertEqual([p['id'] for p in response.data['preferred_products']], [self.product.pk])
        response = self.client.post(self.url + f'preferred_products/?staff_id={supervisor.pk}',
            {'product_id': self.new_product.pk}, format='json')
        self.assertEqual(response.status_code, 403)

    def test_products_are_independent_and_empty_stays_empty(self):
        self.assertEqual(self.products(self.b), [self.product.pk])
        response = self.client.delete(self.url + 'preferred_products/', {'product_id': self.product.pk}, format='json')
        self.assertEqual(response.status_code, 200)
        self.assertEqual(self.products(self.b), [])
        self.assertEqual(self.products(self.c), [self.product.pk])
        self.assertEqual(self.products(self.source), [self.product.pk])
        self.client.force_authenticate(self.b)
        self.assertEqual(self.client.post(self.url + 'preferred_products/',
            {'product_id': self.new_product.pk}, format='json').status_code, 200)
        self.assertEqual(self.products(self.c), [self.product.pk])
        self.assertEqual(self.products(self.b), [self.new_product.pk])
        self.assertEqual(self.client.post(self.url + f'preferred_products/?staff_id={self.c.pk}',
            {'product_id': self.product.pk}, format='json').status_code, 403)

    def test_visit_resets_only_recording_staff_across_endpoints(self):
        session = PunchSession.objects.create(staff=self.b, date=timezone.localdate(), punch_in_time=timezone.now())
        DoctorVisit.objects.create(staff=self.b, doctor=self.doctor, punch_session=session, visit_time=timezone.now())
        for staff, due in ((self.b, False), (self.c, True)):
            self.client.force_authenticate(staff)
            rows = self.client.get('/api/doctors/').data['results']
            self.assertEqual(rows[0]['is_overdue'], due)
            self.assertEqual(self.client.get('/api/dashboard-stats/').data['overdue_doctors'], int(due))
            self.assertEqual(self.client.get('/api/overdue-doctors/').data['total_overdue'], int(due))
            # A staff filter must not let a recipient borrow another person's clock.
            rows = self.client.get('/api/doctors/', {'staff_id': self.source.pk}).data['results']
            if rows:
                self.assertEqual(rows[0]['is_overdue'], due)
        self.client.force_authenticate(self.owner)
        self.assertTrue(self.client.get('/api/doctors/', {'staff_id': self.c.pk}).data['results'][0]['is_overdue'])

    # Legacy upgrade test omitted: new client databases use 0001_initial.
    pass

    def test_reporting_visit_does_not_clear_other_recipients_existing_overdue(self):
        old_time = timezone.now() - timedelta(days=20)
        for staff in (self.source, self.b, self.c):
            session = PunchSession.objects.create(
                staff=staff, date=timezone.localdate(old_time), punch_in_time=old_time)
            DoctorVisit.objects.create(staff=staff, doctor=self.doctor,
                                       punch_session=session, visit_time=old_time)
        self.client.force_authenticate(self.c)
        before = self.client.get('/api/overdue-doctors/').data
        self.assertEqual(before['total_overdue'], 1)
        session = PunchSession.objects.create(
            staff=self.b, date=timezone.localdate(), punch_in_time=timezone.now())
        self.client.force_authenticate(self.b)
        response = self.client.post('/api/visits/', {
            'doctor': self.doctor.pk, 'punch_session': session.pk,
            'visit_time': timezone.now().isoformat(), 'notes': 'Recipient B report',
        }, format='multipart')
        self.assertEqual(response.status_code, 201, response.data)
        self.assertEqual(self.client.get('/api/overdue-doctors/').data['total_overdue'], 0)
        self.client.force_authenticate(self.c)
        self.assertEqual(self.client.get('/api/overdue-doctors/').data, before)
        self.assertEqual(self.client.get('/api/dashboard-stats/').data['overdue_doctors'], 1)
        row = self.client.get('/api/doctors/', {'due': 'true', 'mine': 'true'}).data['results'][0]
        self.assertEqual(row['id'], self.doctor.pk)
        self.assertTrue(row['is_overdue'])
        self.assertEqual(row['days_since_last_visit'], 20)

    def test_owner_combined_views_keep_other_recipients_overdue(self):
        self.source.is_active = False
        self.source.save(update_fields=['is_active'])
        self.record_visit(self.b)
        self.record_visit(self.c, days=20)
        self.client.force_authenticate(self.owner)
        self.assertEqual(self.client.get('/api/dashboard-stats/').data['overdue_doctors'], 1)
        data = self.client.get('/api/overdue-doctors/').data
        self.assertEqual(data['total_overdue'], 1)
        self.assertEqual(data['groups']['15_30'][0]['days_since'], 20)
        row = self.client.get('/api/doctors/', {'due': 'true'}).data['results'][0]
        self.assertEqual(row['days_since_last_visit'], 20)
        # B is up to date while C is still overdue in explicitly selected views.
        self.assertEqual(self.client.get('/api/overdue-doctors/', {'staff_id': self.b.pk}).data['total_overdue'], 0)
        self.assertEqual(self.client.get('/api/overdue-doctors/', {'staff_id': self.c.pk}).data['total_overdue'], 1)
        self.record_visit(self.c)
        self.assertEqual(self.client.get('/api/overdue-doctors/').data['total_overdue'], 0)

    def test_never_visited_recipient_remains_due_until_revoked_or_inactive(self):
        self.source.is_active = False
        self.source.save(update_fields=['is_active'])
        self.record_visit(self.b)
        self.client.force_authenticate(self.owner)
        data = self.client.get('/api/overdue-doctors/').data
        self.assertEqual(data['groups']['never'][0]['id'], self.doctor.pk)
        self.c.is_active = False
        self.c.save(update_fields=['is_active'])
        self.assertEqual(self.client.get('/api/overdue-doctors/').data['total_overdue'], 0)
        self.c.is_active = True
        self.c.save(update_fields=['is_active'])
        StaffHandover.objects.filter(recipient=self.c).update(revoked_at=timezone.now())
        self.assertEqual(self.client.get('/api/overdue-doctors/').data['total_overdue'], 0)

    def test_hospital_and_unannotated_doctors_use_requesting_staff_clock(self):
        from .serializers import DoctorListSerializer, HospitalDetailSerializer
        self.record_visit(self.b)
        self.record_visit(self.c, days=20)
        request = APIRequestFactory().get('/')
        request.user = self.c
        context = {'request': request}
        row = DoctorListSerializer(self.doctor, context=context).data
        self.assertTrue(row['is_overdue'])
        self.assertEqual(row['days_since_last_visit'], 20)
        rows = HospitalDetailSerializer(self.doctor.hospital, context=context).data['doctors']
        self.assertEqual(len(rows), 1)
        self.assertEqual(rows[0]['days_since_last_visit'], 20)
        self.client.force_authenticate(self.c)
        response = self.client.get(f'/api/hospitals/{self.doctor.hospital_id}/')
        self.assertEqual(response.status_code, 200, response.data)
        self.assertEqual(response.data['doctors'][0]['days_since_last_visit'], 20)
        self.assertEqual(self.client.patch(f'/api/hospitals/{self.doctor.hospital_id}/',
            {'name': 'Cannot change handed-over hospital'}, format='json').status_code, 404)
