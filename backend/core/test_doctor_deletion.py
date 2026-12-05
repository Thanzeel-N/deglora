from django.test import TestCase
from rest_framework.test import APIClient, APIRequestFactory, force_authenticate

from core.models import Doctor, DoctorUpload, Hospital, User
from core.views import DoctorViewSet


class DoctorDeletionPermissionTests(TestCase):
    def setUp(self):
        self.owner = User.objects.create(username='owner', role='owner')
        self.supervisor = User.objects.create(username='supervisor', is_supervisor=True)
        self.staff = User.objects.create(username='staff', supervisor=self.supervisor)
        self.other = User.objects.create(username='other')
        self.hospital = Hospital.objects.create(name='Hospital', created_by=self.staff)
        self.upload = DoctorUpload.objects.create(
            uploaded_by=self.staff, original_filename='doctors.csv')
        self.doctor = Doctor.objects.create(
            name='Doctor', hospital=self.hospital, created_by=self.staff,
            doctor_upload=self.upload)
        self.client = APIClient()

    def test_staff_cannot_delete_doctors_through_any_public_endpoint(self):
        self.client.force_authenticate(self.staff)
        for method, url, data in [
            ('delete', f'/api/doctors/{self.doctor.pk}/', {}),
            ('delete', '/api/doctors/bulk-delete/', {'doctor_ids': [self.doctor.pk]}),
            ('post', '/api/doctors/bulk-delete/', {'doctor_ids': [self.doctor.pk]}),
            ('delete', f'/api/doctors/uploads/{self.upload.pk}/', {'delete_doctors': True}),
        ]:
            with self.subTest(method=method, url=url):
                response = getattr(self.client, method)(url, data, format='json')
                self.assertEqual(response.status_code, 403)
                self.assertTrue(Doctor.objects.filter(pk=self.doctor.pk).exists())
                self.assertTrue(Hospital.objects.filter(pk=self.hospital.pk).exists())
                self.assertTrue(DoctorUpload.objects.filter(pk=self.upload.pk).exists())

    def test_staff_cannot_use_viewset_bulk_delete(self):
        request = APIRequestFactory().delete(
            '/doctors/bulk-delete/', {'doctor_ids': [self.doctor.pk]}, format='json')
        force_authenticate(request, user=self.staff)
        response = DoctorViewSet.as_view({'delete': 'bulk_delete'})(request)
        self.assertEqual(response.status_code, 403)
        self.assertTrue(Doctor.objects.filter(pk=self.doctor.pk).exists())

    def test_staff_can_remove_upload_record_without_deleting_doctors(self):
        self.client.force_authenticate(self.staff)
        response = self.client.delete(
            f'/api/doctors/uploads/{self.upload.pk}/', {'delete_doctors': False}, format='json')
        self.assertEqual(response.status_code, 200)
        self.assertFalse(DoctorUpload.objects.filter(pk=self.upload.pk).exists())
        self.assertTrue(Doctor.objects.filter(pk=self.doctor.pk).exists())
        self.assertTrue(Hospital.objects.filter(pk=self.hospital.pk).exists())

    def test_owner_and_supervisor_keep_single_and_bulk_delete_access(self):
        for user in [self.owner, self.supervisor]:
            self.client.force_authenticate(user)
            for bulk in [False, True]:
                with self.subTest(user=user.username, bulk=bulk):
                    doctor = Doctor.objects.create(
                        name='Deletable', hospital=self.hospital, created_by=self.staff)
                    url = '/api/doctors/bulk-delete/' if bulk else f'/api/doctors/{doctor.pk}/'
                    data = {'doctor_ids': [doctor.pk]} if bulk else {}
                    response = self.client.delete(url, data, format='json')
                    self.assertEqual(response.status_code, 200 if bulk else 204)
                    self.assertFalse(Doctor.objects.filter(pk=doctor.pk).exists())

    def test_supervisor_cannot_delete_another_teams_doctor(self):
        self.doctor.created_by = self.other
        self.doctor.save()
        self.client.force_authenticate(self.supervisor)
        response = self.client.delete(f'/api/doctors/{self.doctor.pk}/')
        self.assertEqual(response.status_code, 404)
        response = self.client.delete('/api/doctors/bulk-delete/',
                                      {'doctor_ids': [self.doctor.pk]}, format='json')
        self.assertEqual(response.status_code, 200)
        self.assertTrue(Doctor.objects.filter(pk=self.doctor.pk).exists())

    def test_owner_and_supervisor_can_delete_their_imported_doctors(self):
        for user in [self.owner, self.supervisor]:
            with self.subTest(user=user.username):
                upload = DoctorUpload.objects.create(uploaded_by=user, original_filename='own.csv')
                doctor = Doctor.objects.create(
                    name='Imported', hospital=self.hospital, created_by=user, doctor_upload=upload)
                self.client.force_authenticate(user)
                response = self.client.delete(f'/api/doctors/uploads/{upload.pk}/',
                                              {'delete_doctors': True}, format='json')
                self.assertEqual(response.status_code, 200)
                self.assertFalse(Doctor.objects.filter(pk=doctor.pk).exists())
