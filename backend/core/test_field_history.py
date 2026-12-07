from datetime import date, timedelta
from django.test import TestCase
from django.utils import timezone
from rest_framework.test import APIClient
from .models import (User, Hospital, Doctor, Product, DoctorPrescribing, StaffHandover,
                     PunchSession, DoctorVisit, SampleGivenItem, SampleRequest, ExpenseClaim, Attendance, ScheduledVisit)


class FieldHistoryTests(TestCase):
    def test_profile_save_includes_work_information_and_handover_atomically(self):
        self.login(self.owner)
        response = self.client.patch(f'/api/staff/{self.new.pk}/update/', {
            'first_name': 'Updated', 'supervisor': self.supervisor.pk,
            'is_expense_enabled': False, 'shift': 'Morning Shift',
            'handover_sources': [self.old.pk],
        }, format='json')
        self.assertEqual(response.status_code, 200, response.data)
        self.new.refresh_from_db()
        self.assertEqual(self.new.supervisor_id, self.supervisor.pk)
        self.assertEqual(self.new.shift, 'Morning Shift')
        self.assertFalse(self.new.is_expense_enabled)
        grant = StaffHandover.objects.get(recipient=self.new, revoked_at=None)
        response = self.client.patch(f'/api/staff/{self.new.pk}/update/', {
            'first_name': 'Do not save', 'handover_sources': [self.new.pk],
        }, format='json')
        self.assertEqual(response.status_code, 400)
        self.new.refresh_from_db()
        grant.refresh_from_db()
        self.assertEqual(self.new.first_name, 'Updated')
        self.assertIsNone(grant.revoked_at)
        response = self.client.patch(f'/api/staff/{self.new.pk}/update/', {'handover_sources': []}, format='json')
        self.assertEqual(response.status_code, 200)
        grant.refresh_from_db()
        self.assertEqual(grant.revoked_by_id, self.owner.pk)

    def test_toggle_selection_updates_access_atomically_and_keeps_audit(self):
        grant = self.grant()
        self.login(self.supervisor)
        response = self.client.post('/api/staff-handovers/configure/',
            {'recipient': self.new.pk, 'sources': [self.other.pk]}, format='json')
        self.assertEqual(response.status_code, 400)
        self.assertIsNone(StaffHandover.objects.get(pk=grant).revoked_at)
        response = self.client.post('/api/staff-handovers/configure/',
            {'recipient': self.new.pk, 'sources': []}, format='json')
        self.assertEqual(response.status_code, 200, response.data)
        self.assertEqual(StaffHandover.objects.get(pk=grant).revoked_by_id, self.supervisor.pk)
        response = self.client.post('/api/staff-handovers/configure/',
            {'recipient': self.new.pk, 'sources': [self.old.pk]}, format='json')
        self.assertEqual(response.status_code, 200)
        self.assertEqual(StaffHandover.objects.filter(recipient=self.new).count(), 2)

    def test_create_staff_saves_selected_handover_and_invalid_selection_rolls_back(self):
        self.login(self.owner)
        payload = {'username': 'replacement', 'password': 'test-password-123', 'role': 'staff',
                   'handover_sources': [self.old.pk]}
        response = self.client.post('/api/staff/', payload, format='json')
        self.assertEqual(response.status_code, 201, response.data)
        self.assertTrue(StaffHandover.objects.filter(recipient_id=response.data['id'], source=self.old).exists())
        response = self.client.post('/api/staff/', {**payload, 'username': 'invalid-owner', 'role': 'owner'}, format='json')
        self.assertEqual(response.status_code, 403)
        self.assertFalse(User.objects.filter(username='invalid-owner').exists())

    def test_edit_staff_saves_handover_with_profile_and_denies_self_grants(self):
        self.login(self.owner)
        response = self.client.patch(f'/api/staff/{self.new.pk}/',
            {'first_name': 'Replacement', 'handover_sources': [self.old.pk]}, format='json')
        self.assertEqual(response.status_code, 200, response.data)
        self.assertTrue(StaffHandover.objects.filter(recipient=self.new, source=self.old, revoked_at=None).exists())
        self.login(self.new)
        response = self.client.patch(f'/api/staff/{self.new.pk}/',
            {'first_name': 'Not saved', 'handover_sources': []}, format='json')
        self.assertEqual(response.status_code, 400)
        self.new.refresh_from_db()
        self.assertEqual(self.new.first_name, 'Replacement')
        self.assertEqual(self.client.post('/api/staff-handovers/configure/',
            {'recipient': self.new.pk, 'sources': []}, format='json').status_code, 403)

    @classmethod
    def setUpTestData(cls):
        cls.owner = User.objects.create(username='owner', role='owner')
        cls.supervisor = User.objects.create(username='supervisor', is_supervisor=True)
        cls.old = User.objects.create(username='old', first_name='Previous', supervisor=cls.supervisor, is_active=False)
        cls.new = User.objects.create(username='new', first_name='New', supervisor=cls.supervisor)
        cls.other = User.objects.create(username='outside')
        cls.hospital = Hospital.objects.create(name='Hospital', created_by=cls.old)
        cls.doctor = Doctor.objects.create(name='Doctor', hospital=cls.hospital, created_by=cls.old)
        cls.own_doctor = Doctor.objects.create(name='New doctor', hospital=cls.hospital, created_by=cls.new)
        cls.product = Product.objects.create(name='Product')
        cls.prescribing = DoctorPrescribing.objects.create(doctor=cls.doctor, product=cls.product, recorded_by=cls.old, notes='Original')
        cls.session = PunchSession.objects.create(staff=cls.old, date=timezone.localdate(), punch_in_time=timezone.now())
        cls.visit = DoctorVisit.objects.create(staff=cls.old, doctor=cls.doctor, punch_session=cls.session, visit_time=timezone.now(), notes='History', latitude=10, longitude=20)
        cls.sample = SampleGivenItem.objects.create(staff=cls.old, doctor=cls.doctor, product=cls.product, quantity=3)
        cls.request = SampleRequest.objects.create(staff=cls.old, doctor=cls.doctor, product=cls.product)

    def setUp(self):
        self.client = APIClient()

    def login(self, user):
        self.client.force_authenticate(user)

    def grant(self, user=None):
        self.login(user or self.owner)
        response = self.client.post('/api/staff-handovers/', {'source': self.old.pk, 'recipient': self.new.pk}, format='json')
        self.assertEqual(response.status_code, 201, response.data)
        return response.data['id']

    def test_owner_and_supervisor_can_grant_without_reassigning_data(self):
        for user in [self.owner, self.supervisor]:
            pk = self.grant(user)
            self.doctor.refresh_from_db()
            self.assertEqual(self.doctor.created_by_id, self.old.pk)
            self.assertEqual(StaffHandover.objects.get(pk=pk).granted_by_id, user.pk)
            self.assertEqual(self.client.post(f'/api/staff-handovers/{pk}/revoke/').status_code, 200)

    def test_staff_cannot_grant_and_supervisor_cannot_grant_outside_team(self):
        self.login(self.new)
        self.assertEqual(self.client.post('/api/staff-handovers/', {'source': self.old.pk, 'recipient': self.new.pk}).status_code, 403)
        self.login(self.supervisor)
        self.assertEqual(self.client.post('/api/staff-handovers/', {'source': self.old.pk, 'recipient': self.other.pk}).status_code, 403)

    def test_invalid_duplicate_self_and_inactive_recipient_grants(self):
        self.grant()
        for payload in [
            {'source': self.old.pk, 'recipient': self.new.pk},
            {'source': self.old.pk, 'recipient': self.old.pk},
            {'source': self.new.pk, 'recipient': self.old.pk},
        ]:
            response = self.client.post('/api/staff-handovers/', payload)
            self.assertEqual(response.status_code, 400, response.data)

    def test_recipient_sees_all_field_history_kinds_but_no_private_fields(self):
        pk = self.grant()
        self.login(self.new)
        for kind in ['doctors', 'prescribing', 'visits', 'samples', 'sample_requests']:
            response = self.client.get(f'/api/staff-handovers/{pk}/history/', {'kind': kind})
            self.assertEqual(response.status_code, 200, response.data)
            self.assertEqual(response.data['count'], 1)
            self.assertEqual(response['Cache-Control'], 'no-store')
            for row in response.data['results']:
                self.assertTrue({'latitude', 'longitude', 'punch_session', 'salary', 'bank_account'}.isdisjoint(row))
        self.assertEqual(self.client.get(f'/api/staff-handovers/{pk}/history/', {'kind': 'expenses'}).status_code, 400)

    def test_recipient_cannot_mutate_grant_or_original_records(self):
        pk = self.grant()
        self.login(self.new)
        self.assertEqual(self.client.post(f'/api/staff-handovers/{pk}/revoke/').status_code, 403)
        # No generic update route exists; avoid rendering Django's HTML 404.
        from django.urls import resolve, Resolver404
        with self.assertRaises(Resolver404):
            resolve(f'/api/staff-handovers/{pk}/')
        self.assertEqual(self.client.post(f'/api/staff-handovers/{pk}/history/', {}).status_code, 405)
        self.assertEqual(self.client.patch(f'/api/doctors/{self.doctor.pk}/', {'name': 'Changed'}).status_code, 404)
        self.assertEqual(self.client.delete(f'/api/visits/{self.visit.pk}/').status_code, 404)
        self.assertEqual(self.client.patch(f'/api/doctor-prescribing/{self.prescribing.pk}/', {'notes': 'Changed'}).status_code, 404)
        self.assertEqual(self.client.get(f'/api/staff/{self.old.pk}/visit-report/').status_code, 403)
        self.doctor.refresh_from_db()
        self.assertEqual(self.doctor.name, 'Doctor')

    def test_revocation_and_unrelated_users_cannot_access_history(self):
        pk = self.grant()
        self.login(self.other)
        self.assertEqual(self.client.get(f'/api/staff-handovers/{pk}/history/').status_code, 404)
        self.login(self.owner)
        self.client.post(f'/api/staff-handovers/{pk}/revoke/')
        self.login(self.new)
        self.assertEqual(self.client.get(f'/api/staff-handovers/{pk}/history/').status_code, 404)
        self.assertEqual(self.client.get('/api/staff-handovers/').data['count'], 0)

    def test_source_options_include_inactive_and_exclude_outside_team(self):
        self.login(self.supervisor)
        ids = [s['id'] for s in self.client.get('/api/staff-handovers/staff_options/').data]
        self.assertIn(self.old.pk, ids)
        self.assertNotIn(self.other.pk, ids)
        self.assertNotIn(self.owner.pk, ids)

    def test_prescribing_create_update_duplicate_and_spoofed_ownership(self):
        self.login(self.new)
        payload = {'doctor': self.own_doctor.pk, 'product': self.product.pk, 'recorded_by': self.old.pk}
        response = self.client.post('/api/doctor-prescribing/', payload)
        self.assertEqual(response.status_code, 201, response.data)
        self.assertEqual(response.data['recorded_by'], self.new.pk)
        pk = response.data['id']
        self.assertEqual(self.client.post('/api/doctor-prescribing/', payload).status_code, 400)
        response = self.client.patch(f'/api/doctor-prescribing/{pk}/', {'is_active': False, 'notes': 'Stopped'})
        self.assertEqual(response.status_code, 200, response.data)
        self.assertFalse(response.data['is_active'])
        self.assertEqual(self.client.patch(f'/api/doctor-prescribing/{pk}/', {'reported_on': (timezone.localdate() + timedelta(days=1)).isoformat()}).status_code, 400)

    def test_handover_allows_own_prescribing_without_changing_original(self):
        self.grant()
        self.login(self.new)
        response = self.client.post('/api/doctor-prescribing/', {'doctor': self.doctor.pk, 'product': self.product.pk})
        self.assertEqual(response.status_code, 201, response.data)
        self.assertEqual(response.data['recorded_by'], self.new.pk)
        self.prescribing.refresh_from_db()
        self.assertEqual(self.prescribing.notes, 'Original')

    def test_shared_doctors_appear_in_mine_but_stay_read_only(self):
        pk = self.grant()
        self.login(self.new)
        rows = self.client.get('/api/doctors/', {'mine': 'true'}).data['results']
        shared = next(row for row in rows if row['id'] == self.doctor.pk)
        self.assertFalse(shared['can_edit'])
        self.assertFalse(self.client.get(f'/api/doctors/{self.doctor.pk}/').data['can_edit'])
        self.assertEqual(self.client.post(f'/api/doctors/{self.doctor.pk}/toggle-active/').status_code, 400)
        self.doctor.refresh_from_db()
        self.assertTrue(self.doctor.is_active)
        self.assertIn(self.client.delete(f'/api/doctors/{self.doctor.pk}/').status_code, (403, 404))
        self.login(self.owner)
        self.client.post(f'/api/staff-handovers/{pk}/revoke/')
        self.login(self.new)
        self.assertEqual(self.client.get(f'/api/doctors/{self.doctor.pk}/').status_code, 404)

    def test_recipient_creates_own_visit_and_revocation_blocks_new_reports(self):
        grant = self.grant()
        session = PunchSession.objects.create(staff=self.new, date=timezone.localdate(), punch_in_time=timezone.now())
        self.login(self.new)
        payload = {'doctor': self.doctor.pk, 'visit_time': timezone.now().isoformat(),
                   'punch_session': session.pk, 'notes': 'New staff visit'}
        response = self.client.post('/api/visits/', payload, format='multipart')
        self.assertEqual(response.status_code, 201, response.data)
        self.assertTrue(DoctorVisit.objects.filter(staff=self.new, doctor=self.doctor, notes='New staff visit').exists())
        self.visit.refresh_from_db()
        self.assertEqual(self.visit.notes, 'History')
        self.login(self.owner)
        self.client.post(f'/api/staff-handovers/{grant}/revoke/')
        self.login(self.new)
        self.assertEqual(self.client.post('/api/visits/', payload, format='multipart').status_code, 400)
        self.assertEqual(self.client.post('/api/doctor-prescribing/', {'doctor': self.doctor.pk, 'product': self.product.pk}).status_code, 403)

    def test_handover_recipient_filter_is_scoped(self):
        self.grant()
        self.assertEqual(self.client.get('/api/staff-handovers/', {'recipient': self.new.pk}).data['count'], 1)
        self.assertEqual(self.client.get('/api/staff-handovers/', {'recipient': self.other.pk}).data['count'], 0)
        self.login(self.other)
        self.assertEqual(self.client.get('/api/staff-handovers/', {'recipient': self.new.pk}).data['count'], 0)

    def test_monthly_averages_use_grouped_queries_and_preserve_counts(self):
        Attendance.objects.create(staff=self.old, date=timezone.localdate(), attendance_type='present')
        self.login(self.owner)
        with self.assertNumQueries(3):
            response = self.client.get('/api/reports/monthly-visit-average/')
        self.assertEqual(response.status_code, 200, response.data)
        self.assertEqual(response.data['total_visits'], 1)
        self.assertEqual(response.data['overall_working_days'], 1)
        self.assertEqual(response.data['overall_average_visits_per_working_day'], 1.0)

    def test_supervisor_export_intersects_staff_filter_with_team_scope(self):
        self.login(self.supervisor)
        response = self.client.get('/api/reports/doctor-visits/', {'staff_id': self.old.pk})
        self.assertEqual(response.status_code, 200, response.data)
        self.assertEqual(response.data['total_visits'], 1)
        self.assertEqual(self.client.get('/api/reports/doctor-visits/', {'staff_id': self.other.pk}).data['total_visits'], 0)
        self.assertEqual(self.client.get('/api/reports/doctor-visits/', {'staff_id': 'bad'}).status_code, 400)

    def test_old_month_summary_is_small_paginated_and_constant_queries(self):
        old_time = timezone.now().replace(year=2025, month=6, day=12)
        DoctorVisit.objects.bulk_create([DoctorVisit(staff=self.old, doctor=self.doctor,
            punch_session=self.session, visit_time=old_time, notes=f'Visit {i}') for i in range(105)])
        self.login(self.owner)
        params = {'summary': 'true', 'start_date': '2025-06-01', 'end_date': '2025-06-30', 'page_size': 100}
        with self.assertNumQueries(2):
            response = self.client.get('/api/visits/', params)
        self.assertEqual(response.status_code, 200, response.data)
        self.assertEqual(response.data['count'], 105)
        self.assertEqual(len(response.data['results']), 100)
        self.assertNotIn('products_shown_detail', response.data['results'][0])
        self.assertEqual(len(self.client.get('/api/visits/', {**params, 'page': 2}).data['results']), 5)
        self.login(self.other)
        self.assertEqual(self.client.get('/api/visits/', params).data['count'], 0)

    def test_doctor_owner_can_read_manager_record_without_edit_permission(self):
        row = DoctorPrescribing.objects.create(doctor=self.own_doctor, product=self.product, recorded_by=self.owner)
        self.login(self.new)
        response = self.client.get('/api/doctor-prescribing/', {'doctor': self.own_doctor.pk})
        self.assertEqual(response.data['count'], 1)
        self.assertFalse(response.data['results'][0]['can_edit'])
        self.assertEqual(self.client.patch(f'/api/doctor-prescribing/{row.pk}/', {'notes': 'Changed'}).status_code, 404)

    def test_prescribing_report_doctor_product_filters_and_scope(self):
        product2 = Product.objects.create(name='Another')
        DoctorPrescribing.objects.create(doctor=self.own_doctor, product=product2, recorded_by=self.new)
        self.login(self.owner)
        response = self.client.get('/api/doctor-prescribing/', {'doctor': self.doctor.pk, 'product': self.product.pk})
        self.assertEqual(response.data['count'], 1)
        self.assertEqual(response.data['results'][0]['id'], self.prescribing.pk)
        self.assertEqual(self.client.get('/api/doctor-prescribing/', {'doctor': self.doctor.pk, 'product': product2.pk}).data['count'], 0)
        self.login(self.other)
        self.assertEqual(self.client.get('/api/doctor-prescribing/').data['count'], 0)
        self.login(self.supervisor)
        self.assertEqual(self.client.get('/api/doctor-prescribing/').data['count'], 2)

    def test_history_pagination_does_not_drop_records(self):
        Doctor.objects.bulk_create([Doctor(name=f'Doctor {i}', hospital=self.hospital, created_by=self.old) for i in range(102)])
        pk = self.grant()
        self.login(self.new)
        first = self.client.get(f'/api/staff-handovers/{pk}/history/').data
        second = self.client.get(f'/api/staff-handovers/{pk}/history/', {'page': 2}).data
        self.assertEqual(first['count'], 103)
        self.assertEqual(len(first['results']), 100)
        self.assertEqual(len(second['results']), 3)
        self.assertTrue(set(r['id'] for r in first['results']).isdisjoint(r['id'] for r in second['results']))

    def test_expense_all_pending_and_month_filters(self):
        for status, d in [('pending', date(2025, 1, 2)), ('pending', date(2026, 10, 2)), ('approved', date(2026, 10, 3))]:
            ExpenseClaim.objects.create(staff=self.new, status=status, date=d)
        ExpenseClaim.objects.create(staff=self.other, date=date(2026, 10, 3))
        self.login(self.new)
        self.assertEqual(len(self.client.get('/api/expense-claims/', {'status': 'all'}).data), 3)
        self.assertEqual(len(self.client.get('/api/expense-claims/', {'status': 'pending'}).data), 2)
        self.assertEqual(len(self.client.get('/api/expense-claims/', {'month': 10, 'year': 2026}).data), 2)
        self.assertEqual(len(self.client.get('/api/expense-claims/', {'date': '2026-10-02'}).data), 1)
        self.assertEqual(len(self.client.get('/api/expense-claims/', {'date_from': '2026-10-01', 'date_to': '2026-10-31'}).data), 2)
        for params in [{'status': 'invalid'}, {'month': 13}, {'year': 'bad'}, {'date': 'bad-date'}, {'category_id': 'bad'}]:
            self.assertEqual(self.client.get('/api/expense-claims/', params).status_code, 400)

    def test_remove_prescribing_keeps_product_and_allows_readding(self):
        self.login(self.new)
        payload = {'doctor': self.own_doctor.pk, 'product': self.product.pk}
        created = self.client.post('/api/doctor-prescribing/', payload)
        self.assertEqual(created.status_code, 201)
        response = self.client.delete(f"/api/doctor-prescribing/{created.data['id']}/")
        self.assertEqual(response.status_code, 204)
        self.assertFalse(DoctorPrescribing.objects.filter(pk=created.data['id']).exists())
        self.assertTrue(Product.objects.filter(pk=self.product.pk).exists())
        self.assertTrue(Doctor.objects.filter(pk=self.own_doctor.pk).exists())
        self.assertEqual(self.client.post('/api/doctor-prescribing/', payload).status_code, 201)

    def test_handover_and_outside_staff_cannot_remove_original_prescribing(self):
        self.grant()
        for user in (self.new, self.other):
            self.login(user)
            self.assertEqual(self.client.delete(f'/api/doctor-prescribing/{self.prescribing.pk}/').status_code, 404)
        self.assertTrue(DoctorPrescribing.objects.filter(pk=self.prescribing.pk).exists())
        self.login(self.supervisor)
        self.assertEqual(self.client.delete(f'/api/doctor-prescribing/{self.prescribing.pk}/').status_code, 204)

    def test_handover_includes_overdue_doctors_in_dashboard_and_overdue_list(self):
        # Create an overdue doctor created by the old (inactive) staff member
        overdue_doc = Doctor.objects.create(name='Dr. Overdue', hospital=self.hospital, created_by=self.old)

        # Before handover: new staff should NOT see it
        self.login(self.new)
        stats = self.client.get('/api/dashboard-stats/').data
        self.assertEqual(stats['overdue_doctors'], 1)  # only self.own_doctor (which has no visits)
        overdue_list = self.client.get('/api/overdue-doctors/').data
        ids = [d['id'] for group in overdue_list['groups'].values() for d in group]
        self.assertNotIn(overdue_doc.pk, ids)

        # Grant handover
        pk = self.grant()

        # After handover: new staff should see the overdue doctor in dashboard_stats and overdue-doctors
        self.login(self.new)
        stats = self.client.get('/api/dashboard-stats/').data
        self.assertEqual(stats['overdue_doctors'], 3)  # Previous staff visits do not reset the recipient's clock.
        overdue_list = self.client.get('/api/overdue-doctors/').data
        self.assertEqual(overdue_list['total'], 3)
        self.assertEqual(overdue_list['total_overdue'], 3)
        ids = [d['id'] for group in overdue_list['groups'].values() for d in group]
        self.assertIn(overdue_doc.pk, ids)

        # Supervisor filtering by new staff should see the handed-over overdue doctor
        self.login(self.supervisor)
        sup_filter = self.client.get('/api/overdue-doctors/', {'staff_id': self.new.pk}).data
        sup_filter_ids = [d['id'] for group in sup_filter['groups'].values() for d in group]
        self.assertIn(overdue_doc.pk, sup_filter_ids)

        # A handover to a subordinate must not inflate the supervisor's personal dues.
        sup_stats = self.client.get('/api/dashboard-stats/').data
        self.assertEqual(sup_stats['overdue_doctors'], 0)

        # Owner filtering by new staff should see the handed-over overdue doctor
        self.login(self.owner)
        owner_filter = self.client.get('/api/overdue-doctors/', {'staff_id': self.new.pk}).data
        owner_filter_ids = [d['id'] for group in owner_filter['groups'].values() for d in group]
        self.assertIn(overdue_doc.pk, owner_filter_ids)

        # History endpoint kind=doctors should include overdue info
        self.login(self.new)
        history = self.client.get(f'/api/staff-handovers/{pk}/history/', {'kind': 'doctors'}).data
        overdue_entry = next(d for d in history['results'] if d['id'] == overdue_doc.pk)
        self.assertTrue(overdue_entry['is_overdue'])
        self.assertIn('days_since', overdue_entry)

        # Revoking handover removes the overdue doctor for new staff
        self.login(self.owner)
        self.client.post(f'/api/staff-handovers/{pk}/revoke/')
        self.login(self.new)
        stats = self.client.get('/api/dashboard-stats/').data
        self.assertEqual(stats['overdue_doctors'], 1)
        overdue_list = self.client.get('/api/overdue-doctors/').data
        ids = [d['id'] for group in overdue_list['groups'].values() for d in group]
        self.assertNotIn(overdue_doc.pk, ids)

    def test_doctor_list_handover_due_and_scheduled_visits(self):
        # Doctor created by old staff without recent visit
        old_doctor_due = Doctor.objects.create(name='Dr. Old Due', hospital=self.hospital, created_by=self.old)
        # Doctor created by old staff with recent visit
        old_doctor_recent = Doctor.objects.create(name='Dr. Old Recent', hospital=self.hospital, created_by=self.old)
        DoctorVisit.objects.create(
            staff=self.old, doctor=old_doctor_recent, punch_session=self.session,
            visit_time=timezone.now() - timedelta(days=2), notes='Recent visit'
        )

        # Before handover: new staff only sees own doctor in /doctors/
        self.login(self.new)
        docs = self.client.get('/api/doctors/').data
        doc_ids = [d['id'] for d in docs['results']]
        self.assertIn(self.own_doctor.pk, doc_ids)
        self.assertNotIn(old_doctor_due.pk, doc_ids)
        self.assertNotIn(old_doctor_recent.pk, doc_ids)

        # Grant handover to new staff
        pk = self.grant()

        # After handover: new staff sees own doctor + old staff's doctors
        self.login(self.new)
        docs = self.client.get('/api/doctors/').data
        doc_map = {d['id']: d for d in docs['results']}
        self.assertIn(self.own_doctor.pk, doc_map)
        self.assertIn(old_doctor_due.pk, doc_map)
        self.assertIn(old_doctor_recent.pk, doc_map)

        # DoctorListSerializer fields check
        self.assertFalse(doc_map[self.own_doctor.pk]['is_handed_over'])
        self.assertTrue(doc_map[old_doctor_due.pk]['is_handed_over'])
        self.assertTrue(doc_map[old_doctor_due.pk]['is_overdue'])
        self.assertIsNone(doc_map[old_doctor_due.pk]['days_since_last_visit'])

        self.assertTrue(doc_map[old_doctor_recent.pk]['is_handed_over'])
        self.assertTrue(doc_map[old_doctor_recent.pk]['is_overdue'])
        self.assertIsNone(doc_map[old_doctor_recent.pk]['days_since_last_visit'])

        # Previous staff visits are history, not the recipient's own visits.
        due_docs = self.client.get('/api/doctors/', {'due': 'true'}).data
        due_ids = [d['id'] for d in due_docs['results']]
        self.assertIn(self.own_doctor.pk, due_ids)
        self.assertIn(old_doctor_due.pk, due_ids)
        self.assertIn(old_doctor_recent.pk, due_ids)

        # Supervisor / Owner filtering by new staff includes handed over doctors
        self.login(self.supervisor)
        sup_filtered = self.client.get('/api/doctors/', {'created_by': self.new.pk}).data
        sup_ids = [d['id'] for d in sup_filtered['results']]
        self.assertIn(self.own_doctor.pk, sup_ids)
        self.assertIn(old_doctor_due.pk, sup_ids)

        # Replacement staff can set preferred products on handed over doctor
        self.login(self.new)
        pref_resp = self.client.post(f'/api/doctors/{old_doctor_due.pk}/preferred_products/', {
            'product_id': self.product.pk
        }, format='json')
        self.assertEqual(pref_resp.status_code, 200, pref_resp.data)
        old_doctor_due.refresh_from_db()
        self.assertNotIn(self.product, old_doctor_due.preferred_products.all())
        detail = self.client.get(f'/api/doctors/{old_doctor_due.pk}/').data
        self.assertIn(self.product.pk, [p['id'] for p in detail['preferred_products']])

        # Sharing doctors does not share the previous staff's live schedule.
        today = timezone.localdate()
        sched_old = ScheduledVisit.objects.create(
            doctor=old_doctor_due, staff=self.old, scheduled_date=today, is_completed=False
        )
        sched_today = self.client.get('/api/scheduled-visits/today/').data
        sched_ids = [s['id'] for s in sched_today]
        self.assertNotIn(sched_old.pk, sched_ids)

        sched_all = self.client.get('/api/scheduled-visits/').data
        all_ids = [s['id'] for s in (sched_all if isinstance(sched_all, list) else sched_all.get('results', []))]
        self.assertNotIn(sched_old.pk, all_ids)
