from datetime import datetime, time, timedelta
from unittest.mock import patch

from asgiref.sync import async_to_sync
from django.test import TestCase
from django.utils import timezone
from rest_framework.test import APIClient

from .consumers import _build_live_locations_for_user
from .models import Doctor, DoctorVisit, Hospital, LocationLog, PunchSession, User


class LiveMapExitedStaffTests(TestCase):
    def setUp(self):
        self.owner = User.objects.create(username='owner_map', role='owner', first_name='Owner')
        self.supervisor = User.objects.create(
            username='sup_map', role='staff', is_supervisor=True, first_name='Demo', last_name='Supervisor'
        )
        self.staff = User.objects.create(
            username='rep_map', role='staff', supervisor=self.supervisor, first_name='Arjun', last_name='Mehta'
        )
        self.other_staff = User.objects.create(
            username='other_map', role='staff', first_name='Riya', last_name='Shah'
        )
        clinic = Hospital.objects.create(name='City Clinic', created_by=self.staff)
        self.doctor = Doctor.objects.create(name='Dr. Rao', hospital=clinic, created_by=self.staff)
        self.client = APIClient()

    def test_punched_out_staff_today_prefers_explicit_punch_out_location(self):
        now = timezone.now()
        session = PunchSession.objects.create(
            staff=self.staff,
            date=timezone.localdate(now),
            punch_in_time=now - timedelta(hours=3),
            punch_out_time=now - timedelta(minutes=5),
            start_latitude='10.0000000',
            start_longitude='76.0000000',
            end_latitude='10.2500000',
            end_longitude='76.2500000',
            is_closed=True,
        )
        # Even if a LocationLog exists at or near the end timestamp, the explicit
        # punch-out location stays pinned for punched-out staff.
        LocationLog.objects.create(
            staff=self.staff,
            punch_session=session,
            latitude='10.1000000',
            longitude='76.1000000',
            timestamp=now - timedelta(minutes=2),
        )

        self.client.force_authenticate(self.owner)
        response = self.client.get('/api/live-locations/')
        self.assertEqual(response.status_code, 200)
        self.assertEqual(len(response.data), 1)
        row = response.data[0]
        self.assertFalse(row['is_active'])
        self.assertAlmostEqual(float(row['latitude']), 10.25, places=4)
        self.assertAlmostEqual(float(row['longitude']), 76.25, places=4)

    def test_manual_or_gpsless_punch_out_falls_back_to_last_log_then_visit(self):
        now = timezone.now()
        with_log = PunchSession.objects.create(
            staff=self.staff,
            date=timezone.localdate(now),
            punch_in_time=now - timedelta(hours=4),
            punch_out_time=now - timedelta(minutes=10),
            is_closed=True,
        )
        LocationLog.objects.create(
            staff=self.staff,
            punch_session=with_log,
            latitude='10.3500000',
            longitude='76.3500000',
            timestamp=now - timedelta(minutes=20),
        )
        with_visit = PunchSession.objects.create(
            staff=self.other_staff,
            date=timezone.localdate(now),
            punch_in_time=now - timedelta(hours=4),
            punch_out_time=now - timedelta(minutes=10),
            is_closed=True,
        )
        DoctorVisit.objects.create(
            staff=self.other_staff,
            doctor=self.doctor,
            punch_session=with_visit,
            visit_time=now - timedelta(hours=1),
            latitude='10.4500000',
            longitude='76.4500000',
        )

        self.client.force_authenticate(self.owner)
        response = self.client.get('/api/live-locations/')
        self.assertEqual(response.status_code, 200)
        by_id = {row['staff_id']: row for row in response.data}
        self.assertAlmostEqual(float(by_id[self.staff.id]['latitude']), 10.35, places=4)
        self.assertAlmostEqual(float(by_id[self.other_staff.id]['latitude']), 10.45, places=4)
        self.assertFalse(by_id[self.staff.id]['is_active'])
        self.assertFalse(by_id[self.other_staff.id]['is_active'])

    def test_when_all_staff_exited_on_previous_day_live_map_stays_at_out_locations(self):
        yesterday = timezone.localdate() - timedelta(days=2)
        in_time = timezone.make_aware(datetime.combine(yesterday, time(9, 30)))
        out_time = timezone.make_aware(datetime.combine(yesterday, time(17, 15)))

        # Older session should be superseded by latest exited session for same staff
        older_day = yesterday - timedelta(days=2)
        PunchSession.objects.create(
            staff=self.supervisor,
            date=older_day,
            punch_in_time=timezone.make_aware(datetime.combine(older_day, time(9, 0))),
            punch_out_time=timezone.make_aware(datetime.combine(older_day, time(17, 0))),
            end_latitude='9.9000000',
            end_longitude='75.5000000',
            is_closed=True,
        )
        PunchSession.objects.create(
            staff=self.supervisor,
            date=yesterday,
            punch_in_time=in_time,
            punch_out_time=out_time,
            end_latitude='10.9558816',
            end_longitude='75.9538988',
            is_closed=True,
        )
        # Session without any location must not block showing GPS out location from staff who do
        PunchSession.objects.create(
            staff=self.other_staff,
            date=yesterday,
            punch_in_time=in_time,
            punch_out_time=out_time,
            is_closed=True,
        )

        self.client.force_authenticate(self.owner)
        rest_resp = self.client.get('/api/live-locations/')
        self.assertEqual(rest_resp.status_code, 200)
        self.assertEqual(len(rest_resp.data), 1)
        self.assertEqual(rest_resp.data[0]['staff_id'], self.supervisor.id)
        self.assertFalse(rest_resp.data[0]['is_active'])
        self.assertAlmostEqual(float(rest_resp.data[0]['latitude']), 10.9558816, places=5)
        self.assertAlmostEqual(float(rest_resp.data[0]['longitude']), 75.9538988, places=5)

        ws_rows = async_to_sync(_build_live_locations_for_user)(self.owner)
        self.assertEqual(len(ws_rows), 1)
        self.assertEqual(ws_rows[0]['staff_id'], self.supervisor.id)
        self.assertFalse(ws_rows[0]['is_active'])
        self.assertAlmostEqual(ws_rows[0]['latitude'], 10.9558816, places=5)

    def test_supervisor_fallback_scope_and_today_active_override(self):
        yesterday = timezone.localdate() - timedelta(days=1)
        in_prev = timezone.make_aware(datetime.combine(yesterday, time(9, 0)))
        out_prev = timezone.make_aware(datetime.combine(yesterday, time(17, 0)))

        PunchSession.objects.create(
            staff=self.staff,
            date=yesterday,
            punch_in_time=in_prev,
            punch_out_time=out_prev,
            end_latitude='10.5000000',
            end_longitude='76.1000000',
            is_closed=True,
        )
        PunchSession.objects.create(
            staff=self.other_staff,
            date=yesterday,
            punch_in_time=in_prev,
            punch_out_time=out_prev,
            end_latitude='11.5000000',
            end_longitude='76.9000000',
            is_closed=True,
        )

        # Supervisor sees only subordinate's last out location when all exited
        self.client.force_authenticate(self.supervisor)
        sup_resp = self.client.get('/api/live-locations/')
        self.assertEqual(sup_resp.status_code, 200)
        self.assertEqual([r['staff_id'] for r in sup_resp.data], [self.staff.id])

        # Once a staff member punches in today, today's activity is shown
        now = timezone.now()
        with patch('core.views._broadcast_timeline_and_visits'):
            PunchSession.objects.create(
                staff=self.other_staff,
                date=timezone.localdate(now),
                punch_in_time=now - timedelta(minutes=5),
                start_latitude='12.0000000',
                start_longitude='77.0000000',
            )
        self.client.force_authenticate(self.owner)
        today_resp = self.client.get('/api/live-locations/')
        self.assertEqual(today_resp.status_code, 200)
        self.assertEqual([r['staff_id'] for r in today_resp.data], [self.other_staff.id])
        self.assertTrue(today_resp.data[0]['is_active'])

        # Regular staff remains forbidden
        self.client.force_authenticate(self.staff)
        self.assertEqual(self.client.get('/api/live-locations/').status_code, 403)
