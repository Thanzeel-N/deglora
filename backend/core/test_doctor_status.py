from django.test import TestCase, TransactionTestCase
from django.utils import timezone
from rest_framework.test import APIClient
from .models import Doctor, Hospital, StaffHandover, StaffDoctorPortfolio, User


class DoctorStatusTests(TestCase):
    def setUp(self):
        self.owner = User.objects.create(username='owner', role='owner')
        self.manager = User.objects.create(username='manager', is_supervisor=True)
        self.source = User.objects.create(username='source', supervisor=self.manager)
        self.a = User.objects.create(username='a', supervisor=self.manager)
        self.b = User.objects.create(username='b')
        hospital = Hospital.objects.create(name='Clinic', created_by=self.source)
        self.doctor = Doctor.objects.create(name='Shared', hospital=hospital, created_by=self.source)
        for person in [self.a, self.b]:
            StaffHandover.objects.create(source=self.source, recipient=person, granted_by=self.owner)
        self.url = f'/api/doctors/{self.doctor.pk}/'
        self.client = APIClient()

    def set_status(self, actor, ids, active=False):
        self.client.force_authenticate(actor)
        return self.client.post(self.url + 'toggle-active/',
                                {'staff_ids': ids, 'is_active': active}, format='json')

    def test_selected_people_only_and_idempotent_reactivation(self):
        for _ in range(2):
            self.assertEqual(self.set_status(self.owner, [self.source.pk, self.a.pk]).status_code, 200)
        self.doctor.refresh_from_db()
        self.assertTrue(self.doctor.is_active)
        for person, active in [(self.source, False), (self.a, False), (self.b, True)]:
            self.client.force_authenticate(person)
            self.assertEqual(self.client.get(self.url).data['is_active'], active)
            rows = self.client.get('/api/doctors/', {'mine': 'true'}).data['results']
            self.assertEqual(bool(rows), active)
            inactive = self.client.get('/api/doctors/', {'mine': 'true', 'is_active': 'false'}).data['results']
            self.assertEqual(bool(inactive), not active)
        self.assertEqual(self.set_status(self.owner, [self.a.pk], True).status_code, 200)
        self.assertFalse(StaffDoctorPortfolio.objects.get(staff=self.source, doctor=self.doctor).is_active)

    def test_staff_can_change_self_but_not_source_or_other_recipient(self):
        self.assertEqual(self.set_status(self.a, [self.a.pk]).status_code, 200)
        self.assertEqual(self.set_status(self.a, [self.source.pk, self.b.pk]).status_code, 400)
        options = self.client.get(self.url).data['activation_options']
        self.assertEqual([option['id'] for option in options], [self.a.pk])

    def test_manager_cannot_change_outside_team_and_request_is_atomic(self):
        self.assertEqual(self.set_status(self.manager, [self.a.pk, self.b.pk]).status_code, 400)
        self.assertFalse(StaffDoctorPortfolio.objects.filter(is_active=False).exists())
        self.assertEqual(self.set_status(self.manager, [self.source.pk, self.a.pk]).status_code, 200)

    def test_revoked_recipient_and_empty_or_invalid_selections_are_rejected(self):
        StaffHandover.objects.filter(recipient=self.a).update(revoked_at=timezone.now())
        for ids in [[], [self.a.pk], ['1'], [True]]:
            self.assertEqual(self.set_status(self.owner, ids).status_code, 400)

    def test_legacy_toggle_and_profile_edit_cannot_globally_deactivate_shared_doctor(self):
        self.client.force_authenticate(self.owner)
        self.assertEqual(self.client.post(self.url + 'toggle-active/').status_code, 400)
        self.assertEqual(self.client.patch(self.url, {'is_active': False}, format='json').status_code, 400)

    def test_staff_filter_and_overdue_use_selected_staff_status(self):
        self.set_status(self.owner, [self.a.pk])
        self.client.force_authenticate(self.owner)
        for person, active in [(self.a, False), (self.b, True)]:
            response = self.client.get(self.url, {'staff_id': person.pk})
            self.assertEqual(response.data['is_active'], active)
            response = self.client.get(f'/api/staff/{person.pk}/doctors/')
            self.assertEqual(response.data[0]['is_active'], active)
            response = self.client.get('/api/overdue-doctors/', {'staff_id': person.pk})
            self.assertEqual(response.status_code, 200)
            self.assertEqual(response.data['total'], int(active))


class DoctorStatusMigrationTests(TransactionTestCase):
    def test_new_migration_adds_nullable_status_without_changing_portfolio(self):
        from importlib import import_module
        from django.apps import apps
        from django.db import connection
        from django.db.migrations.state import ProjectState
        person = User.objects.create(username='existing')
        clinic = Hospital.objects.create(name='Existing', created_by=person)
        doctor = Doctor.objects.create(name='Existing', hospital=clinic, created_by=person)
        portfolio = StaffDoctorPortfolio.objects.create(staff=person, doctor=doctor)
        before = ProjectState.from_apps(apps)
        before.remove_field('core', 'staffdoctorportfolio', 'is_active')
        before.remove_field('core', 'doctorvisit', 'location_name')
        migration = import_module('core.migrations.0003_doctor_status_and_visit_location').Migration(
            '0003_doctor_status_and_visit_location', 'core')
        field = StaffDoctorPortfolio._meta.get_field('is_active')
        with connection.schema_editor() as editor:
            editor.remove_field(StaffDoctorPortfolio, field)
            from .models import DoctorVisit
            editor.remove_field(DoctorVisit, DoctorVisit._meta.get_field('location_name'))
        with connection.schema_editor() as editor:
            migration.apply(before, editor)
        portfolio.refresh_from_db()
        self.assertIsNone(portfolio.is_active)
        self.assertEqual(portfolio.doctor_id, doctor.pk)
        self.assertEqual(portfolio.staff_id, person.pk)
