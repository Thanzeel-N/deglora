from django.db import connection
from django.test import TestCase
from django.test.utils import CaptureQueriesContext
from django.utils import timezone
from rest_framework.test import APIClient
from .models import Doctor, DoctorVisit, Hospital, PunchSession, User


class DoctorVisitReportTests(TestCase):
    def test_report_counts_doctors_once_preserves_zero_gps_and_has_bounded_queries(self):
        owner = User.objects.create(username='owner', role='owner')
        staff = User.objects.create(username='staff')
        hospital = Hospital.objects.create(name='Clinic', created_by=staff)
        doctor = Doctor.objects.create(name='Doctor', hospital=hospital, created_by=staff)
        now = timezone.now()
        session = PunchSession.objects.create(staff=staff, date=now.date(), punch_in_time=now)
        client = APIClient()
        client.force_authenticate(owner)
        def visit():
            DoctorVisit.objects.create(staff=staff, doctor=doctor, punch_session=session,
                                       visit_time=timezone.now(), latitude=0, longitude=0)
        visit()
        with CaptureQueriesContext(connection) as small:
            client.get('/api/reports/doctor-visits/')
        for _ in range(24):
            visit()
        with CaptureQueriesContext(connection) as large:
            response = client.get('/api/reports/doctor-visits/')
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.data['total_visits'], 25)
        self.assertEqual(response.data['unique_doctors'], 1)
        self.assertEqual(len(response.data['rows']), 25)
        self.assertEqual(response.data['rows'][0]['location'], 'Visit address pending')
        self.assertLessEqual(len(large), len(small))
        self.assertLessEqual(len(large), 3)
