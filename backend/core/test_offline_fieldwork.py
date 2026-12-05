from datetime import datetime, time, timedelta
from io import StringIO
from types import SimpleNamespace
from unittest.mock import patch

from django.test import TestCase
from django.core.management import call_command
from django.utils import timezone
from rest_framework.test import APIRequestFactory, force_authenticate

from .models import User, Hospital, Doctor, PunchSession, DoctorVisit, LocationLog, Attendance
from .shift_closing import close_stale_shifts, shift_midnight
from .views import (DoctorVisitViewSet, active_session_view, punch_out_view, punch_in_view, punch_out_manual_view,
                    location_log_batch, _calculate_day_stats, _haversine_km)


class OfflineFieldworkTests(TestCase):
    def setUp(self):
        self.factory = APIRequestFactory()
        self.user = User.objects.create(username='offline-staff')
        self.other = User.objects.create(username='other-staff')
        self.doctor = Doctor.objects.create(name='Doctor', created_by=self.user,
            hospital=Hospital.objects.create(name='Hospital', created_by=self.user))
        self.start = timezone.make_aware(datetime.combine(
            timezone.localdate() - timedelta(days=1), time(9)))
        self.session = PunchSession.objects.create(staff=self.user, date=timezone.localdate(self.start), punch_in_time=self.start)
        self.broadcast = patch('core.views._broadcast_timeline_and_visits').start()
        self.addCleanup(patch.stopall)

    def post(self, view, data, user=None):
        request = self.factory.post('/', data, format='json' if view == location_log_batch else 'multipart')
        force_authenticate(request, user=user or self.user)
        return view(request)

    def visit(self, **extra):
        return self.post(DoctorVisitViewSet.as_view({'post': 'create'}), {
            'doctor': self.doctor.id, 'visit_time': (self.start + timedelta(minutes=30)).isoformat(),
            'punch_session': self.session.id, 'client_id': 'visit-1', **extra,
        })

    def test_previous_day_shift_closes_at_midnight_when_status_is_read(self):
        request = self.factory.get('/')
        force_authenticate(request, user=self.user)
        self.assertIsNone(active_session_view(request).data)
        self.session.refresh_from_db()
        self.assertEqual(self.session.punch_out_time, shift_midnight(self.session))
        self.assertTrue(self.session.is_closed)
        attendance = Attendance.objects.get(punch_session=self.session)
        self.assertEqual(attendance.status, 'pending')
        self.assertEqual(float(attendance.total_hours), 15)

    def test_uploaded_visit_keeps_resolved_place_name(self):
        response = self.visit(latitude='11.25', longitude='75.77',
                              location_name='Clinic Road, Kozhikode')
        self.assertEqual(response.status_code, 201, response.data)
        self.assertEqual(response.data['location_name'], 'Clinic Road, Kozhikode')
        self.assertEqual(DoctorVisit.objects.get(pk=response.data['id']).location_name,
                         'Clinic Road, Kozhikode')

    def test_meeting_roles_are_preserved_in_report_and_can_be_cleared(self):
        import json
        for index, roles in enumerate([None, ['ABM'], ['RM'], ['RM', 'ABM']]):
            with self.subTest(roles=roles):
                payload = {} if roles is None else {'meeting_done_with': json.dumps(roles)}
                response = self.visit(client_id=f'meeting-{index}', **payload)
                self.assertEqual(response.status_code, 201, response.data)
                self.assertEqual(response.data['meeting_done_with'], roles or [])
                visit_id = response.data['id']

                request = self.factory.get('/', {'summary': 'true'})
                force_authenticate(request, user=self.user)
                report = DoctorVisitViewSet.as_view({'get': 'list'})(request)
                row = next(r for r in report.data['results'] if r['id'] == visit_id)
                self.assertEqual(row['meeting_done_with'], roles or [])

                request = self.factory.patch('/', {'meeting_done_with': '[]'}, format='multipart')
                force_authenticate(request, user=self.user)
                updated = DoctorVisitViewSet.as_view({'patch': 'partial_update'})(request, pk=visit_id)
                self.assertEqual(updated.status_code, 200, updated.data)
                self.assertEqual(DoctorVisit.objects.get(pk=visit_id).meeting_done_with, [])

    def test_sweep_waits_until_exact_ist_midnight_and_is_idempotent(self):
        end = shift_midnight(self.session)
        self.assertEqual(close_stale_shifts(now=end - timedelta(seconds=1)), 0)
        self.assertEqual(close_stale_shifts(now=end), 1)
        self.assertEqual(close_stale_shifts(now=end + timedelta(days=3)), 0)
        self.session.refresh_from_db()
        self.assertEqual(self.session.punch_out_time, end)
        self.assertEqual(Attendance.objects.count(), 1)

    def test_new_day_punch_in_closes_old_shift_and_creates_new_one(self):
        response = self.post(punch_in_view, {'client_id': 'new-day'})
        self.assertEqual(response.status_code, 201, response.data)
        self.assertNotEqual(response.data['id'], self.session.id)
        self.session.refresh_from_db()
        self.assertEqual(self.session.punch_out_time, shift_midnight(self.session))

    def test_visit_before_midnight_uploads_but_after_midnight_is_rejected(self):
        close_stale_shifts()
        self.assertEqual(self.visit().status_code, 201)
        response = self.visit(client_id='too-late',
            visit_time=shift_midnight(self.session).isoformat())
        self.assertEqual(response.status_code, 400, response.data)

    def test_delayed_manual_out_replaces_auto_estimate_with_real_time(self):
        close_stale_shifts()
        end = self.start + timedelta(hours=8)
        data = {'punch_session': self.session.id, 'captured_at': end.isoformat(), 'force': True}
        self.assertEqual(self.post(punch_out_view, data).status_code, 200)
        self.assertEqual(self.post(punch_out_view, data).status_code, 200)
        self.session.refresh_from_db()
        self.assertEqual(self.session.punch_out_time, end)
        attendance = Attendance.objects.get(punch_session=self.session)
        self.assertEqual(attendance.status, 'approved')
        self.assertEqual(attendance.remarks, '')

    def test_late_punch_out_cannot_extend_the_previous_day(self):
        response = self.post(punch_out_view, {'punch_session': self.session.id,
            'force': True})
        self.assertEqual(response.status_code, 200, response.data)
        self.session.refresh_from_db()
        self.assertEqual(self.session.punch_out_time, shift_midnight(self.session))

    def test_scheduled_command_closes_shifts_without_staff_opening_app(self):
        output = StringIO()
        call_command('close_stale_shifts', stdout=output)
        self.assertIn('Closed 1 overdue shift(s)', output.getvalue())
        self.session.refresh_from_db()
        self.assertEqual(self.session.punch_out_time, shift_midnight(self.session))

    def test_owner_manual_out_cannot_extend_an_overdue_shift(self):
        owner = User.objects.create(username='owner', role='owner')
        request = self.factory.post('/')
        force_authenticate(request, user=owner)
        response = punch_out_manual_view(request, self.user.id, self.session.date.isoformat())
        self.assertEqual(response.status_code, 200, response.data)
        self.session.refresh_from_db()
        self.assertEqual(self.session.punch_out_time, shift_midnight(self.session))

    def test_delayed_visit_goes_to_original_closed_shift(self):
        self.session.punch_out_time = self.start + timedelta(hours=1)
        self.session.save()
        response = self.visit()
        self.assertEqual(response.status_code, 201, response.data)
        self.assertEqual(DoctorVisit.objects.get().punch_session_id, self.session.id)

    def test_client_id_retry_is_idempotent_but_distinct_visits_are_retained(self):
        self.assertEqual(self.visit().status_code, 201)
        self.assertEqual(self.visit().status_code, 200)
        self.assertEqual(self.visit(client_id='visit-2').status_code, 201)
        self.assertEqual(DoctorVisit.objects.count(), 2)

    def test_foreign_session_and_out_of_shift_time_are_rejected(self):
        foreign = PunchSession.objects.create(staff=self.other, date=self.session.date, punch_in_time=self.start)
        self.assertEqual(self.visit(punch_session=foreign.id).status_code, 400)
        self.assertEqual(self.visit(visit_time=(self.start - timedelta(minutes=1)).isoformat()).status_code, 400)
        self.assertFalse(DoctorVisit.objects.exists())

    def test_offline_punch_out_keeps_capture_time_and_retries_safely(self):
        end = self.start + timedelta(hours=1)
        data = {'punch_session': self.session.id, 'captured_at': end.isoformat(), 'force': True}
        self.assertEqual(self.post(punch_out_view, data).status_code, 200)
        self.assertEqual(self.post(punch_out_view, data).status_code, 200)
        self.session.refresh_from_db()
        self.assertEqual(self.session.punch_out_time, end)

    def test_batch_preserves_timestamps_deduplicates_and_acknowledges_individually(self):
        captured = self.start + timedelta(minutes=10)
        point = {'client_id': 'gps-1', 'punch_session': self.session.id,
                 'timestamp': captured.isoformat(), 'latitude': 10, 'longitude': 76, 'accuracy': 5}
        data = {'points': [point, {**point, 'client_id': 'bad', 'latitude': 200}]}
        for _ in range(2):
            response = self.post(location_log_batch, data)
            self.assertEqual(response.status_code, 200, response.data)
            self.assertEqual(response.data['accepted_ids'], ['gps-1'])
            self.assertEqual(len(response.data['rejected']), 1)
        self.assertEqual(LocationLog.objects.count(), 1)
        self.assertEqual(LocationLog.objects.get().timestamp, captured)

    def test_reports_expose_next_page_without_losing_tied_times(self):
        DoctorVisit.objects.bulk_create([DoctorVisit(staff=self.user, doctor=self.doctor,
            punch_session=self.session, visit_time=self.start) for _ in range(105)])
        ids = []
        for page in (1, 2):
            request = self.factory.get('/', {'page_size': 100, 'page': page})
            force_authenticate(request, user=self.user)
            response = DoctorVisitViewSet.as_view({'get': 'list'})(request)
            ids.extend(v['id'] for v in response.data['results'])
        self.assertEqual(len(set(ids)), 105)

    def test_turning_route_retains_intermediate_points(self):
        scale = _haversine_km(0, 0, 0, 1) * 1000
        coords = [(0, 0)]
        x = y = 0
        for _ in range(100):
            x += 60
            coords.append((y / scale, x / scale))
            y += 60
            coords.append((y / scale, x / scale))
        logs = [SimpleNamespace(latitude=a, longitude=b, timestamp=self.start + timedelta(seconds=15*i))
                for i, (a, b) in enumerate(coords)]
        with patch('core.views._get_batch_road_distances', return_value=[0.06] * 200):
            stats = _calculate_day_stats(self.session, SimpleNamespace(order_by=lambda _: logs))
        self.assertAlmostEqual(stats['total_km'], 12, places=2)

    def test_return_to_start_gap_is_marked_as_missing_evidence(self):
        logs = [SimpleNamespace(latitude=10, longitude=76, timestamp=self.start + timedelta(minutes=30*i)) for i in range(2)]
        with patch('core.views._get_batch_road_distances', return_value=[0]):
            stats = _calculate_day_stats(self.session, SimpleNamespace(order_by=lambda _: logs))
        self.assertTrue(stats['has_gps_gaps'])
        self.assertEqual(stats['gps_gap_minutes'], 30)
