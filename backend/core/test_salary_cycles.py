from datetime import date
from types import SimpleNamespace

from django.test import SimpleTestCase, TestCase
from rest_framework.test import APIClient

from core.models import Attendance, User
from core.views import _salary_period, _working_days_in_period


class SalaryCycleTestCase(SimpleTestCase):
    def test_25th_cycle_runs_to_24th_of_next_month(self):
        staff = SimpleNamespace(salary_cycle_start_day=25)
        self.assertEqual(
            _salary_period(staff, 10, 2026),
            (date(2026, 10, 25), date(2026, 11, 24)),
        )

    def test_5th_cycle_runs_to_4th_of_next_month(self):
        staff = SimpleNamespace(salary_cycle_start_day=5)
        self.assertEqual(
            _salary_period(staff, 10, 2026),
            (date(2026, 10, 5), date(2026, 11, 4)),
        )

    def test_december_cycle_rolls_into_next_year(self):
        staff = SimpleNamespace(salary_cycle_start_day=25)
        self.assertEqual(
            _salary_period(staff, 12, 2026),
            (date(2026, 12, 25), date(2027, 1, 24)),
        )

    def test_31st_is_clamped_for_short_months(self):
        staff = SimpleNamespace(salary_cycle_start_day=31)
        self.assertEqual(
            _salary_period(staff, 2, 2027),
            (date(2027, 2, 28), date(2027, 3, 30)),
        )

    def test_working_days_exclude_sundays(self):
        self.assertEqual(
            _working_days_in_period(date(2026, 10, 5), date(2026, 11, 4)),
            27,
        )


class StaffDeactivationTestCase(TestCase):
    def setUp(self):
        self.owner = User.objects.create_user(
            username='owner', password='test-pass-123', role='owner'
        )
        self.staff = User.objects.create_user(
            username='staff', password='test-pass-123', role='staff',
            salary_cycle_start_day=25,
        )
        self.client = APIClient()
        self.client.force_authenticate(self.owner)

    def test_deactivate_preserves_staff_and_moves_them_out_of_active_list(self):
        response = self.client.post(
            f'/api/staff/{self.staff.pk}/set-active/',
            {'is_active': False},
            format='json',
        )
        self.assertEqual(response.status_code, 200)
        self.staff.refresh_from_db()
        self.assertFalse(self.staff.is_active)

        active_response = self.client.get('/api/staff/', {'active': 'true'})
        payload = active_response.data.get('results', active_response.data)
        self.assertNotIn(self.staff.pk, [entry['id'] for entry in payload])

        inactive_response = self.client.get('/api/staff/', {'active': 'false'})
        payload = inactive_response.data.get('results', inactive_response.data)
        self.assertIn(self.staff.pk, [entry['id'] for entry in payload])

    def test_attendance_list_uses_staff_salary_cycle_dates(self):
        for attendance_date in (
            date(2026, 10, 24),
            date(2026, 10, 25),
            date(2026, 11, 24),
            date(2026, 11, 25),
        ):
            Attendance.objects.create(
                staff=self.staff,
                date=attendance_date,
                attendance_type='present',
                status='approved',
            )

        response = self.client.get('/api/attendance/', {
            'staff_id': self.staff.pk,
            'month': 10,
            'year': 2026,
            'salary_cycle': 'true',
        })

        self.assertEqual(response.status_code, 200)
        self.assertEqual(
            [row['date'] for row in response.data['records']],
            ['2026-11-24', '2026-10-25'],
        )
        self.assertEqual(response.data['summary']['period_start'], '2026-10-25')
        self.assertEqual(response.data['summary']['period_end'], '2026-11-24')
