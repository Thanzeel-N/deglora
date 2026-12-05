from datetime import date
from unittest.mock import patch

from django.test import TestCase
from rest_framework.test import APIClient

from core.models import Attendance, LeaveApplication, User


class LeaveApplicationTests(TestCase):
    def setUp(self):
        self.owner = User.objects.create(username='owner', role='owner')
        self.supervisor = User.objects.create(username='supervisor', is_supervisor=True)
        self.staff = User.objects.create(username='staff', supervisor=self.supervisor)
        self.other = User.objects.create(username='other')
        self.client = APIClient()
        self.day = date(2026, 12, 4)

    def create(self, user=None):
        self.client.force_authenticate(user or self.staff)
        return self.client.post('/api/leave-applications/create/', {
            'leave_date': self.day.isoformat(), 'reason': 'Family event',
            'remarks': 'Forged approval remarks',
        }, format='json')

    def action(self, request_id, action='approved', user=None):
        self.client.force_authenticate(user or self.owner)
        return self.client.post(f'/api/leave-applications/{request_id}/action/',
                                {'action': action}, format='json')

    def test_duplicate_submission_is_rejected(self):
        first = self.create()
        self.assertEqual(first.status_code, 201)
        self.assertEqual(first.data['remarks'], '')
        self.assertEqual(self.create().status_code, 409)
        self.assertEqual(LeaveApplication.objects.count(), 1)

    def test_supervisor_scope_and_self_approval(self):
        own = self.create(self.supervisor).data['id']
        unrelated = self.create(self.other).data['id']
        subordinate = self.create().data['id']
        self.client.force_authenticate(self.supervisor)
        visible = self.client.get('/api/leave-applications/').data
        self.assertEqual({item['id'] for item in visible}, {own, subordinate})
        self.assertEqual(self.action(own, user=self.supervisor).status_code, 403)
        self.assertEqual(self.action(unrelated, user=self.supervisor).status_code, 403)
        self.assertEqual(self.action(subordinate, user=self.supervisor).status_code, 200)

    def test_staff_can_only_read_own_requests_and_cannot_review(self):
        own = self.create().data['id']
        self.create(self.other)
        self.client.force_authenticate(self.staff)
        self.assertEqual([r['id'] for r in self.client.get('/api/leave-applications/').data], [own])
        self.assertEqual(self.action(own, user=self.staff).status_code, 403)

    def test_approval_updates_summary_and_cannot_be_reversed(self):
        pk = self.create().data['id']
        self.assertEqual(self.action(pk).status_code, 200)
        self.assertEqual(self.action(pk).status_code, 200)  # safe retry
        self.assertEqual(self.action(pk, 'rejected').status_code, 409)
        self.assertEqual(LeaveApplication.objects.get(pk=pk).status, 'approved')
        att = Attendance.objects.get(staff=self.staff, date=self.day)
        self.assertEqual((att.attendance_type, att.status), ('leave', 'approved'))
        self.client.force_authenticate(self.staff)
        result = self.client.get('/api/attendance/', {'month': 12, 'year': 2026})
        self.assertEqual(result.data['summary']['leaves'], 1)

    def test_rejection_has_no_attendance_and_allows_reapplication(self):
        pk = self.create().data['id']
        self.assertEqual(self.action(pk, 'rejected').status_code, 200)
        self.assertFalse(Attendance.objects.exists())
        self.assertEqual(self.create().status_code, 201)

    def test_approval_does_not_overwrite_recorded_work(self):
        pk = self.create().data['id']
        Attendance.objects.create(staff=self.staff, date=self.day,
                                  attendance_type='present', total_hours=8)
        self.assertEqual(self.action(pk).status_code, 409)
        self.assertEqual(LeaveApplication.objects.get(pk=pk).status, 'pending')
        self.assertEqual(Attendance.objects.get(staff=self.staff).total_hours, 8)

    def test_attendance_failure_rolls_back_approval(self):
        pk = self.create().data['id']
        with patch('core.views.Attendance.objects.get_or_create', side_effect=RuntimeError('failure')):
            with self.assertRaises(RuntimeError):
                self.action(pk)
        self.assertEqual(LeaveApplication.objects.get(pk=pk).status, 'pending')

    def test_invalid_staff_filter_returns_400(self):
        self.client.force_authenticate(self.owner)
        self.assertEqual(self.client.get('/api/leave-applications/', {'staff_id': 'bad'}).status_code, 400)
