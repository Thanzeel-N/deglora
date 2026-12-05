from django.test import TestCase
from rest_framework.test import APIRequestFactory, force_authenticate

from core.models import Doctor, Hospital, User
from core.views import DoctorViewSet


class DoctorAssignmentTests(TestCase):
    @classmethod
    def setUpTestData(cls):
        cls.supervisor = User.objects.create(username='supervisor', is_supervisor=True)
        cls.staff = User.objects.create(username='team', supervisor=cls.supervisor)
        cls.other = User.objects.create(username='other')
        cls.owner = User.objects.create(username='owner', role='owner')
        cls.hospital = Hospital.objects.create(name='Hospital', created_by=cls.supervisor)

    def request(self, user, method='post', data=None, pk=None):
        factory = APIRequestFactory()
        request = getattr(factory, method)('/doctors/', data, format='json')
        force_authenticate(request, user=user)
        action = {'post': 'create', 'get': 'list', 'patch': 'partial_update'}[method]
        return DoctorViewSet.as_view({method: action})(request, **({'pk': pk} if pk else {}))

    def payload(self, **extra):
        return {'name': 'Assigned doctor', 'hospital': self.hospital.pk, **extra}

    def test_supervisor_assigns_to_direct_staff_and_visibility_follows_staff(self):
        response = self.request(self.supervisor, data=self.payload(staff_id=self.staff.pk))
        self.assertEqual(response.status_code, 201)
        doctor = Doctor.objects.get(pk=response.data['id'])
        self.assertEqual(doctor.created_by, self.staff)
        for user, visible in [(self.staff, True), (self.supervisor, True), (self.other, False)]:
            response = self.request(user, method='get')
            rows = response.data['results'] if isinstance(response.data, dict) else response.data
            self.assertEqual(doctor.pk in [row['id'] for row in rows], visible)

    def test_omitted_staff_keeps_existing_self_assignment(self):
        for user in [self.supervisor, self.staff, self.owner]:
            response = self.request(user, data=self.payload())
            self.assertEqual(response.status_code, 201)
            self.assertEqual(Doctor.objects.get(pk=response.data['id']).created_by, user)

    def test_outside_team_invalid_and_non_staff_targets_are_rejected(self):
        for target in [self.other.pk, self.owner.pk, 999999, 'invalid', None]:
            response = self.request(self.supervisor, data=self.payload(staff_id=target))
            self.assertEqual(response.status_code, 400)
            self.assertIn('staff_id', response.data)
        self.assertFalse(Doctor.objects.exists())

    def test_regular_staff_cannot_assign_even_if_given_subordinates(self):
        self.other.supervisor = self.staff
        self.other.save()
        response = self.request(self.staff, data=self.payload(staff_id=self.other.pk))
        self.assertEqual(response.status_code, 400)
        self.assertFalse(Doctor.objects.exists())

    def test_edit_cannot_reassign_doctor(self):
        doctor = Doctor.objects.create(name='Existing', hospital=self.hospital, created_by=self.supervisor)
        response = self.request(self.supervisor, method='patch', pk=doctor.pk,
                                data={'staff_id': self.staff.pk})
        self.assertEqual(response.status_code, 400)
        doctor.refresh_from_db()
        self.assertEqual(doctor.created_by, self.supervisor)
