from datetime import timedelta
from io import StringIO
from unittest.mock import patch

from django.core.management import call_command
from django.core.management.base import CommandError
from django.test import TestCase
from django.utils import timezone
from rest_framework.test import APIClient

from .models import Doctor, DoctorVisit, Hospital, PunchSession, User


class BackfillAbmVisitsTests(TestCase):
    def setUp(self):
        self.supervisor = User.objects.create(username='abm', is_supervisor=True)
        self.next_supervisor = User.objects.create(username='next', is_supervisor=True)
        self.staff = User.objects.create(username='staff', supervisor=self.supervisor)
        self.hospital = Hospital.objects.create(name='Hospital', created_by=self.staff)
        self.doctor = Doctor.objects.create(name='Doctor', hospital=self.hospital, created_by=self.staff)
        self.old_time = timezone.now() - timedelta(days=20)
        self.session = PunchSession.objects.create(staff=self.staff,
            date=timezone.localdate(self.old_time), punch_in_time=self.old_time)

    def visit(self, roles, **kwargs):
        return DoctorVisit.objects.create(staff=self.staff, doctor=self.doctor,
            punch_session=self.session, visit_time=self.old_time, meeting_done_with=roles, **kwargs)

    def run_command(self, *args):
        output = StringIO()
        call_command('backfill_abm_visits', *args, stdout=output)
        return output.getvalue()

    def test_preview_is_default_and_apply_recognizes_legacy_formats(self):
        selected = [['ABM'], ['Manager'], ['RM', 'manager'], '["ABM"]',
                    '["Manager"]', 'Manager', ' abm ', '"Manager"']
        visits = [self.visit(roles) for roles in selected]
        for roles in [[], None, ['RM'], 'RM', {'Manager': True}, '[broken', ['Assistant Manager']]:
            self.visit(roles if roles is not None else '')
        for args in [(), ('--dry-run',)]:
            self.assertIn('Would link: 8.', self.run_command(*args))
            self.assertFalse(DoctorVisit.objects.filter(abm_supervisor__isnull=False).exists())
        self.assertIn('Linked: 8.', self.run_command('--apply'))
        self.assertEqual(DoctorVisit.objects.filter(abm_supervisor=self.supervisor).count(), 8)
        for visit in visits:
            roles = visit.meeting_done_with
            visit.refresh_from_db()
            self.assertEqual(visit.visit_time, self.old_time)
            self.assertEqual(visit.meeting_done_with, roles)

    def test_existing_links_stay_with_old_supervisor_after_reassignment_and_rerun(self):
        previous = self.visit(['ABM'], abm_supervisor=self.next_supervisor)
        legacy = self.visit(['Manager'])
        self.run_command('--apply')
        previous.refresh_from_db()
        self.assertEqual(previous.abm_supervisor_id, self.next_supervisor.pk)
        self.staff.supervisor = self.next_supervisor
        self.staff.save()
        self.assertIn('Linked: 0.', self.run_command('--apply'))
        legacy.refresh_from_db()
        self.assertEqual(legacy.abm_supervisor_id, self.supervisor.pk)

    def test_missing_inactive_non_supervisor_and_self_assignment_are_skipped(self):
        self.visit(['Manager'])
        inactive = User.objects.create(username='inactive', is_supervisor=True, is_active=False)
        ordinary = User.objects.create(username='ordinary')
        for manager in [None, inactive, ordinary, self.staff]:
            self.staff.supervisor = manager
            self.staff.save()
            self.assertIn('Skipped without supervisor: 1.', self.run_command('--apply'))
            self.assertFalse(DoctorVisit.objects.filter(abm_supervisor__isnull=False).exists())

    def test_staff_filter_and_multiple_batches(self):
        DoctorVisit.objects.bulk_create([
            DoctorVisit(staff=self.staff, doctor=self.doctor, punch_session=self.session,
                        visit_time=self.old_time, meeting_done_with=['Manager']) for _ in range(501)
        ])
        other = User.objects.create(username='other', supervisor=self.supervisor)
        other_visit = DoctorVisit.objects.create(staff=other, doctor=self.doctor,
            punch_session=self.session, visit_time=self.old_time, meeting_done_with=['ABM'])
        self.assertIn('Linked: 501.', self.run_command('--apply', '--staff-id', str(self.staff.pk)))
        other_visit.refresh_from_db()
        self.assertIsNone(other_visit.abm_supervisor_id)
        with self.assertRaises(CommandError):
            self.run_command('--staff-id', '999999')

    @patch('core.views._broadcast_timeline_and_visits')
    def test_backfilled_report_due_and_edits_keep_old_link_while_new_reports_use_new_abm(self, broadcast):
        old = self.visit('["Manager"]')
        self.run_command('--apply')
        client = APIClient()
        client.force_authenticate(self.supervisor)
        report = client.get('/api/visits/', {'staff_id': self.supervisor.pk})
        self.assertEqual(report.data['count'], 1)
        self.assertEqual(client.get('/api/overdue-doctors/').data['total_overdue'], 1)

        self.staff.supervisor = self.next_supervisor
        self.staff.save()
        client.force_authenticate(self.staff)
        response = client.patch(f'/api/visits/{old.pk}/', {
            'meeting_done_with': '["ABM"]', 'notes': 'Edited legacy report',
        }, format='multipart')
        self.assertEqual(response.status_code, 200, response.data)
        old.refresh_from_db()
        self.assertEqual(old.abm_supervisor_id, self.supervisor.pk)

        now = timezone.now() - timedelta(minutes=1)
        session = PunchSession.objects.create(staff=self.staff,
            date=timezone.localdate(now), punch_in_time=now - timedelta(hours=1))
        response = client.post('/api/visits/', {
            'doctor': self.doctor.pk, 'punch_session': session.pk,
            'visit_time': now.isoformat(), 'meeting_done_with': '["Manager"]',
        }, format='multipart')
        self.assertEqual(response.status_code, 201, response.data)
        self.assertEqual(response.data['abm_supervisor'], self.next_supervisor.pk)
        client.force_authenticate(self.supervisor)
        self.assertEqual(client.get('/api/overdue-doctors/').data['total_overdue'], 1)
        client.force_authenticate(self.next_supervisor)
        self.assertEqual(client.get('/api/overdue-doctors/').data['total_overdue'], 0)
