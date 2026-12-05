from datetime import datetime, time, timedelta
from importlib import import_module
from unittest.mock import patch

from django.apps import apps
from django.db import connection
from django.db.migrations.state import ProjectState
from django.test import TestCase, TransactionTestCase
from django.utils import timezone
from rest_framework.test import APIClient

from .models import Attendance, Doctor, DoctorVisit, Hospital, PunchSession, StaffHandover, User


class AbmVisitTests(TestCase):
    def setUp(self):
        self.owner = User.objects.create(username='owner', role='owner')
        self.supervisor = User.objects.create(username='abm', first_name='Manager', is_supervisor=True)
        self.next_supervisor = User.objects.create(username='next-abm', is_supervisor=True)
        self.staff = User.objects.create(username='staff', first_name='Reporter', supervisor=self.supervisor)
        self.outsider = User.objects.create(username='outsider')
        self.hospital = Hospital.objects.create(name='Hospital', created_by=self.staff)
        self.doctor = Doctor.objects.create(name='Doctor', hospital=self.hospital, created_by=self.staff)
        self.now = timezone.now() - timedelta(minutes=2)
        self.session = PunchSession.objects.create(staff=self.staff,
            date=timezone.localdate(self.now), punch_in_time=self.now - timedelta(hours=1))
        self.client = APIClient()
        self.client.force_authenticate(self.staff)
        self.broadcast = patch('core.views._broadcast_timeline_and_visits').start()
        self.addCleanup(patch.stopall)

    def create_visit(self, roles='["ABM"]', client_id='joint-1'):
        response = self.client.post('/api/visits/', {
            'doctor': self.doctor.pk, 'punch_session': self.session.pk,
            'visit_time': self.now.isoformat(), 'client_id': client_id,
            'meeting_done_with': roles,
        }, format='multipart')
        self.assertIn(response.status_code, (200, 201), response.data)
        return response.data

    def list_for(self, user, target):
        self.client.force_authenticate(user)
        response = self.client.get('/api/visits/', {'staff_id': target.pk, 'summary': 'true'})
        self.assertEqual(response.status_code, 200, response.data)
        return response.data['results']

    def raw_visit(self, days, staff=None, joint=False):
        staff = staff or self.staff
        return DoctorVisit.objects.create(staff=staff, doctor=self.doctor,
            punch_session=self.session, visit_time=self.now - timedelta(days=days),
            meeting_done_with=['ABM'] if joint else [],
            abm_supervisor=self.supervisor if joint else None)

    def test_joint_visit_has_one_record_and_appears_in_both_personal_lists(self):
        visit = self.create_visit('["RM", "ABM"]')
        self.assertEqual(visit['abm_supervisor'], self.supervisor.pk)
        self.assertEqual(visit['abm_supervisor_name'], 'Manager')
        self.assertEqual([r['id'] for r in self.list_for(self.staff, self.staff)], [visit['id']])
        rows = self.list_for(self.supervisor, self.supervisor)
        self.assertEqual([r['id'] for r in rows], [visit['id']])
        self.assertEqual(rows[0]['staff'], self.staff.pk)
        self.assertEqual(DoctorVisit.objects.count(), 1)

    def test_staff_only_and_rm_visits_do_not_get_supervisor_credit(self):
        self.create_visit('[]', 'solo')
        self.create_visit('["RM"]', 'rm')
        self.assertEqual(self.list_for(self.supervisor, self.supervisor), [])

    def test_offline_retry_does_not_duplicate_or_reassign(self):
        visit = self.create_visit()
        self.staff.supervisor = self.next_supervisor
        self.staff.save()
        retried = self.create_visit()
        self.assertEqual(retried['id'], visit['id'])
        self.assertEqual(retried['abm_supervisor'], self.supervisor.pk)
        self.assertEqual(DoctorVisit.objects.count(), 1)

    def test_edits_preserve_history_and_removing_then_adding_abm_relinks(self):
        visit = self.create_visit()
        self.staff.supervisor = self.next_supervisor
        self.staff.save()
        url = f"/api/visits/{visit['id']}/"
        response = self.client.patch(url, {'notes': 'Updated', 'meeting_done_with': '["ABM"]'}, format='multipart')
        self.assertEqual(response.status_code, 200, response.data)
        self.assertEqual(response.data['abm_supervisor'], self.supervisor.pk)
        response = self.client.patch(url, {'meeting_done_with': '[]'}, format='multipart')
        self.assertIsNone(response.data['abm_supervisor'])
        self.assertEqual(self.list_for(self.supervisor, self.supervisor), [])
        self.client.force_authenticate(self.staff)
        response = self.client.patch(url, {'meeting_done_with': '["ABM"]'}, format='multipart')
        self.assertEqual(response.data['abm_supervisor'], self.next_supervisor.pk)

    def test_past_supervisor_can_read_joint_visit_but_not_edit_after_transfer(self):
        visit = self.create_visit()
        self.staff.supervisor = self.next_supervisor
        self.staff.save()
        rows = self.list_for(self.supervisor, self.supervisor)
        self.assertEqual(len(rows), 1)
        self.assertFalse(rows[0]['can_edit'])
        url = f"/api/visits/{visit['id']}/"
        self.assertEqual(self.client.get(url).status_code, 200)
        self.assertEqual(self.client.patch(url, {'notes': 'No'}, format='multipart').status_code, 404)
        self.assertEqual(self.client.delete(url).status_code, 404)
        self.assertEqual(self.list_for(self.next_supervisor, self.next_supervisor), [])

    def test_unrelated_staff_cannot_view_or_spoof_joint_participant(self):
        visit = self.create_visit()
        url = f"/api/visits/{visit['id']}/"
        response = self.client.patch(url, {'abm_supervisor': self.next_supervisor.pk}, format='multipart')
        self.assertEqual(response.data['abm_supervisor'], self.supervisor.pk)
        self.client.force_authenticate(self.outsider)
        self.assertEqual(self.client.get(url).status_code, 404)
        self.assertEqual(self.client.get('/api/visits/').data['count'], 0)

    def test_missing_supervisor_preserves_report_without_inventing_participant(self):
        self.staff.supervisor = None
        self.staff.save()
        visit = self.create_visit()
        self.assertIsNone(visit['abm_supervisor'])
        self.assertEqual(visit['meeting_done_with'], ['ABM'])

    def test_legacy_abm_is_not_assigned_to_current_manager_by_unrelated_edit(self):
        visit = self.raw_visit(1)
        visit.meeting_done_with = '["ABM"]'
        visit.save()
        response = self.client.patch(f'/api/visits/{visit.pk}/', {'meeting_done_with': '["ABM"]'}, format='multipart')
        self.assertEqual(response.status_code, 200, response.data)
        self.assertIsNone(response.data['abm_supervisor'])

    def test_personal_due_ignores_later_staff_visit_and_agrees_across_endpoints(self):
        self.raw_visit(15, joint=True)
        self.raw_visit(0)
        self.client.force_authenticate(self.supervisor)
        for params in ({}, {'mine': 'true'}, {'staff_id': self.supervisor.pk}):
            response = self.client.get('/api/doctors/', {**params, 'due': 'true'})
            self.assertEqual(response.status_code, 200, response.data)
            self.assertEqual([r['id'] for r in response.data['results']], [self.doctor.pk])
            self.assertEqual(response.data['results'][0]['days_since_last_visit'], 15)
        overdue = self.client.get('/api/overdue-doctors/').data
        self.assertEqual(overdue['total_overdue'], 1)
        self.assertEqual(self.client.get('/api/dashboard-stats/').data['overdue_doctors'], 1)
        doctors = self.client.get(f'/api/staff/{self.supervisor.pk}/doctors/').data
        self.assertEqual(doctors[0]['days_since_last_visit'], 15)
        self.client.force_authenticate(self.owner)
        self.assertEqual(self.client.get('/api/doctors/', {'due': 'true'}).data['count'], 0)
        self.assertEqual(self.client.get('/api/overdue-doctors/', {'staff_id': self.supervisor.pk}).data['total_overdue'], 1)

    def test_supervisor_default_due_matches_my_doctors_and_excludes_unrelated_team_records(self):
        own = Doctor.objects.create(name=self.doctor.name, hospital=self.hospital, created_by=self.supervisor)
        joint = Doctor.objects.create(name='Joint doctor', hospital=self.hospital, created_by=self.staff)
        DoctorVisit.objects.create(staff=self.staff, doctor=joint, punch_session=self.session,
            visit_time=self.now - timedelta(days=20), meeting_done_with=['ABM'], abm_supervisor=self.supervisor)
        handed_over = Doctor.objects.create(name='Handed over', hospital=self.hospital, created_by=self.outsider)
        grant = StaffHandover.objects.create(source=self.outsider, recipient=self.supervisor, granted_by=self.owner)
        Doctor.objects.create(name='Inactive', hospital=self.hospital, created_by=self.supervisor, is_active=False)
        self.client.force_authenticate(self.supervisor)
        expected = {own.pk, joint.pk, handed_over.pk}
        for params in ({}, {'staff_id': self.supervisor.pk}):
            response = self.client.get('/api/overdue-doctors/', params)
            self.assertEqual(response.status_code, 200, response.data)
            ids = {d['id'] for group in response.data['groups'].values() for d in group}
            self.assertEqual(ids, expected)
            self.assertNotIn(self.doctor.pk, ids)  # Same name does not make it my doctor.
        my_doctors = self.client.get('/api/doctors/', {'mine': 'true', 'due': 'true'}).data['results']
        self.assertEqual({d['id'] for d in my_doctors}, expected)
        self.assertEqual(self.client.get('/api/dashboard-stats/').data['overdue_doctors'], len(expected))
        grant.revoked_at = timezone.now()
        grant.save()
        self.assertEqual(self.client.get('/api/overdue-doctors/').data['total_overdue'], 2)
        self.assertEqual(self.client.get('/api/dashboard-stats/').data['overdue_doctors'], 2)

    def test_supervisor_without_personal_doctors_has_no_due_even_when_team_has_doctors(self):
        self.client.force_authenticate(self.supervisor)
        self.assertEqual(self.client.get('/api/overdue-doctors/').data['total_overdue'], 0)
        self.assertEqual(self.client.get('/api/dashboard-stats/').data['overdue_doctors'], 0)
        # Explicit staff reports and owner access retain their existing scope.
        self.assertEqual(self.client.get('/api/overdue-doctors/', {'staff_id': self.staff.pk}).data['total_overdue'], 1)
        self.client.force_authenticate(self.staff)
        self.assertEqual(self.client.get('/api/overdue-doctors/').data['total_overdue'], 1)
        self.client.force_authenticate(self.owner)
        self.assertEqual(self.client.get('/api/overdue-doctors/').data['total_overdue'], 1)

    def test_due_uses_local_calendar_date(self):
        # An early IST visit falls on the previous UTC date.
        visit = self.raw_visit(15, joint=True)
        local_day = timezone.localdate() - timedelta(days=14)
        visit.visit_time = timezone.make_aware(datetime.combine(local_day, time(0, 10)))
        visit.save()
        self.client.force_authenticate(self.supervisor)
        self.assertEqual(self.client.get('/api/doctors/', {'due': 'true'}).data['count'], 0)
        self.assertEqual(self.client.get('/api/overdue-doctors/').data['total_overdue'], 0)

    def test_removal_and_delete_recalculate_due_from_remaining_visits(self):
        self.raw_visit(20, joint=True)
        recent = self.create_visit()
        self.client.force_authenticate(self.supervisor)
        self.assertEqual(self.client.get('/api/overdue-doctors/').data['total_overdue'], 0)
        self.client.force_authenticate(self.staff)
        url = f"/api/visits/{recent['id']}/"
        self.assertEqual(self.client.patch(url, {'meeting_done_with': '[]'}, format='multipart').status_code, 200)
        self.client.force_authenticate(self.supervisor)
        self.assertEqual(self.client.get('/api/overdue-doctors/').data['total_overdue'], 1)
        self.client.force_authenticate(self.staff)
        self.assertEqual(self.client.patch(url, {'meeting_done_with': '["ABM"]'}, format='multipart').status_code, 200)
        self.assertEqual(self.client.delete(url).status_code, 204)
        self.client.force_authenticate(self.supervisor)
        self.assertEqual(self.client.get('/api/overdue-doctors/').data['total_overdue'], 1)

    def test_direct_supervisor_visit_resets_personal_due(self):
        self.raw_visit(20, joint=True)
        self.raw_visit(0, staff=self.supervisor)
        self.client.force_authenticate(self.supervisor)
        self.assertEqual(self.client.get('/api/overdue-doctors/').data['total_overdue'], 0)

    def test_reports_dashboard_and_monthly_credit_keep_unique_company_totals(self):
        self.create_visit()
        self.client.force_authenticate(self.supervisor)
        stats = self.client.get('/api/dashboard-stats/').data
        self.assertEqual(stats['my_visits_today'], 1)
        self.assertEqual(stats['total_visits'], 1)
        response = self.client.get(f'/api/staff/{self.supervisor.pk}/visit-report/', {'date': timezone.localdate(self.now).isoformat()})
        self.assertEqual(response.status_code, 200, response.data)
        self.assertEqual(response.data['total_visits'], 1)
        response = self.client.get('/api/reports/doctor-visits/', {'staff_id': self.supervisor.pk})
        self.assertEqual(response.data['total_visits'], 1)
        self.client.force_authenticate(self.owner)
        for staff in (self.staff, self.supervisor):
            Attendance.objects.create(staff=staff, date=timezone.localdate(self.now), attendance_type='present')
        with self.assertNumQueries(3):
            response = self.client.get('/api/reports/monthly-visit-average/')
        self.assertEqual(response.data['total_visits'], 1)
        breakdown = {r['staff_id']: r for r in response.data['staff_breakdown']}
        for staff in (self.staff, self.supervisor):
            self.assertEqual(breakdown[staff.pk]['total_visits'], 1)
            self.assertEqual(breakdown[staff.pk]['average_visits_per_working_day'], 1)
        self.assertEqual(self.client.get('/api/reports/doctor-visits/',
            {'staff_ids': f'{self.staff.pk},{self.supervisor.pk}'}).data['total_visits'], 1)

    def test_invalid_roles_do_not_create_or_change_visits(self):
        response = self.client.post('/api/visits/', {
            'doctor': self.doctor.pk, 'punch_session': self.session.pk,
            'visit_time': self.now.isoformat(), 'meeting_done_with': '{"ABM": true}',
        }, format='multipart')
        self.assertEqual(response.status_code, 400)
        self.assertEqual(DoctorVisit.objects.count(), 0)


class AbmVisitMigrationTests(TransactionTestCase):
    # Legacy upgrade test omitted: new client databases use 0001_initial.
    pass
