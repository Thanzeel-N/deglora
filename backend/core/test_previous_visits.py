from datetime import timedelta
from django.test import TestCase
from django.utils import timezone
from rest_framework.test import APIClient
from .models import Doctor, DoctorVisit, Hospital, PunchSession, User


class PreviousVisitTests(TestCase):
    def setUp(self):
        self.owner = User.objects.create(username='owner', role='owner')
        self.staff = User.objects.create(username='B')
        self.other = User.objects.create(username='C')
        hospital = Hospital.objects.create(name='Clinic', created_by=self.staff)
        self.doctor = Doctor.objects.create(name='Doctor', hospital=hospital, created_by=self.staff)
        self.second = Doctor.objects.create(name='Another', hospital=hospital, created_by=self.staff)
        self.now = timezone.now()
        self.session = PunchSession.objects.create(staff=self.staff, date=self.now.date(), punch_in_time=self.now)
        self.current = self.visit(self.staff, self.doctor, 0)
        self.client = APIClient()

    def visit(self, staff, doctor, days):
        return DoctorVisit.objects.create(staff=staff, doctor=doctor, punch_session=self.session,
            visit_time=self.now - timedelta(days=days))

    def test_latest_five_only_for_same_doctor_and_staff_before_current(self):
        visits = [self.visit(self.staff, self.doctor, days) for days in range(1, 8)]
        self.visit(self.other, self.doctor, 1)
        self.visit(self.staff, self.second, 1)
        self.visit(self.staff, self.doctor, -1)
        self.client.force_authenticate(self.owner)
        response = self.client.get(f'/api/visits/{self.current.pk}/previous-visits/')
        self.assertEqual(response.status_code, 200)
        self.assertEqual([row['id'] for row in response.data], [v.pk for v in visits[:5]])

    def test_other_staff_cannot_read_history(self):
        self.client.force_authenticate(self.other)
        self.assertEqual(self.client.get(f'/api/visits/{self.current.pk}/previous-visits/').status_code, 404)

    def test_no_earlier_visits_returns_empty(self):
        self.client.force_authenticate(self.staff)
        self.assertEqual(self.client.get(f'/api/visits/{self.current.pk}/previous-visits/').data, [])

    def test_joint_supervisor_history_retains_visit_visibility(self):
        supervisor = User.objects.create(username='supervisor', role='supervisor', is_supervisor=True)
        self.current.abm_supervisor = supervisor
        self.current.save()
        shared = self.visit(self.staff, self.doctor, 1)
        shared.abm_supervisor = supervisor
        shared.save()
        self.visit(self.staff, self.doctor, 2)
        self.client.force_authenticate(supervisor)
        response = self.client.get(f'/api/visits/{self.current.pk}/previous-visits/')
        self.assertEqual(response.status_code, 200)
        self.assertEqual([row['id'] for row in response.data], [shared.pk])
