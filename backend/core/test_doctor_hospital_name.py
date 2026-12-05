from django.test import TestCase
from rest_framework.test import APIClient
from core.models import Doctor, Hospital, User


class DoctorHospitalNameTests(TestCase):
    def setUp(self):
        self.staff = User.objects.create(username='doctor-name-staff')
        self.client = APIClient()
        self.client.force_authenticate(self.staff)

    def test_create_with_name_only_and_read_back(self):
        response = self.client.post('/api/doctors/', {
            'name': 'Doctor One', 'hospital_name': '  City Clinic  ',
        }, format='json')
        self.assertEqual(response.status_code, 201, response.data)
        doctor = Doctor.objects.get(pk=response.data['id'])
        self.assertEqual(doctor.hospital.name, 'City Clinic')
        self.assertEqual(doctor.hospital.address, '')
        self.assertEqual(self.client.get(f'/api/doctors/{doctor.pk}/').data['hospital_name'], 'City Clinic')

    def test_edit_and_clear_without_renaming_shared_hospital(self):
        hospital = Hospital.objects.create(name='Old Clinic', address='Existing address', created_by=self.staff)
        first = Doctor.objects.create(name='First', hospital=hospital, created_by=self.staff)
        second = Doctor.objects.create(name='Second', hospital=hospital, created_by=self.staff)
        response = self.client.patch(f'/api/doctors/{first.pk}/', {'hospital_name': 'New Clinic'}, format='json')
        self.assertEqual(response.status_code, 200, response.data)
        second.refresh_from_db()
        self.assertEqual(second.hospital.name, 'Old Clinic')
        first.refresh_from_db()
        self.assertEqual(first.hospital.name, 'New Clinic')
        response = self.client.patch(f'/api/doctors/{first.pk}/', {'hospital_name': ''}, format='json')
        self.assertEqual(response.status_code, 200)
        first.refresh_from_db()
        self.assertIsNone(first.hospital)

    def test_omitting_name_preserves_existing_link_and_address(self):
        hospital = Hospital.objects.create(name='Clinic', address='Street', created_by=self.staff)
        doctor = Doctor.objects.create(name='First', hospital=hospital, created_by=self.staff)
        self.client.patch(f'/api/doctors/{doctor.pk}/', {'name': 'Updated'}, format='json')
        doctor.refresh_from_db()
        self.assertEqual(doctor.hospital_id, hospital.pk)
        self.assertEqual(doctor.hospital.address, 'Street')

    def test_doctor_without_hospital_is_supported(self):
        response = self.client.post('/api/doctors/', {
            'name': 'Independent Doctor', 'hospital_name': '',
        }, format='json')
        self.assertEqual(response.status_code, 201, response.data)
        doctor = Doctor.objects.get(pk=response.data['id'])
        self.assertIsNone(doctor.hospital)
        self.assertEqual(str(doctor), 'Dr. Independent Doctor')
