from io import StringIO
from unittest.mock import patch, Mock

import requests
from django.core.management import call_command, CommandError
from django.test import TestCase
from django.utils import timezone
from rest_framework.test import APIClient
from .models import User, Hospital, Doctor, DoctorVisit, PunchSession
from .serializers import DoctorVisitCreateSerializer


class VisitLocationTests(TestCase):
    def setUp(self):
        self.owner = User.objects.create(username='owner', role='owner')
        self.staff = User.objects.create(username='staff')
        clinic = Hospital.objects.create(name='Clinic', created_by=self.staff)
        self.doctor = Doctor.objects.create(name='Doctor', hospital=clinic, created_by=self.staff)
        now = timezone.now()
        self.session = PunchSession.objects.create(staff=self.staff, date=now.date(), punch_in_time=now)
        self.visit = DoctorVisit.objects.create(staff=self.staff, doctor=self.doctor,
            punch_session=self.session, visit_time=now, latitude='11.25', longitude='75.77')

    def command(self):
        call_command('backfill_visit_locations', url='https://geocoder.example/reverse',
                     delay=0, stdout=StringIO(), stderr=StringIO())

    def test_saved_place_is_used_by_pdf_data_without_requests(self):
        self.visit.location_name = 'Clinic Road, Kozhikode, Kerala'
        self.visit.save()
        client = APIClient()
        client.force_authenticate(self.owner)
        with patch('requests.get', side_effect=AssertionError('No geocoding in PDF requests')):
            data = client.get('/api/reports/doctor-visits/').data
        self.assertEqual(data['rows'][0]['location'], self.visit.location_name)

    def test_unresolved_report_does_not_substitute_registered_clinic_or_coordinates(self):
        client = APIClient()
        client.force_authenticate(self.owner)
        self.assertEqual(client.get('/api/reports/doctor-visits/').data['rows'][0]['location'],
                         'Visit address pending')

    def test_backfill_looks_up_each_coordinate_once_and_persists_names(self):
        second = DoctorVisit.objects.create(staff=self.staff, doctor=self.doctor,
            punch_session=self.session, visit_time=timezone.now(), latitude='11.25', longitude='75.77')
        response = Mock()
        response.json.return_value = {'display_name': 'Clinic Road, Kozhikode, Kerala'}
        with patch('core.management.commands.backfill_visit_locations.requests.get', return_value=response) as lookup:
            self.command()
            self.command()
        self.assertEqual(lookup.call_count, 1)
        self.visit.refresh_from_db()
        second.refresh_from_db()
        self.assertEqual(self.visit.location_name, 'Clinic Road, Kozhikode, Kerala')
        self.assertEqual(second.location_name, self.visit.location_name)

    def test_provider_failure_preserves_visit_and_pending_status(self):
        with patch('core.management.commands.backfill_visit_locations.requests.get',
                   side_effect=requests.Timeout):
            self.command()
        self.visit.refresh_from_db()
        self.assertEqual(self.visit.location_name, '')
        self.assertEqual(float(self.visit.latitude), 11.25)

    def test_gps_correction_invalidates_saved_address(self):
        self.visit.location_name = 'Old road'
        self.visit.save()
        serializer = DoctorVisitCreateSerializer(self.visit, data={'latitude': 12.25}, partial=True)
        self.assertTrue(serializer.is_valid(), serializer.errors)
        serializer.save()
        self.visit.refresh_from_db()
        self.assertEqual(self.visit.location_name, '')

    def test_place_names_are_accepted_and_coordinate_labels_are_rejected(self):
        serializer = DoctorVisitCreateSerializer(self.visit,
            data={'location_name': 'Clinic Road, Kozhikode'}, partial=True)
        self.assertTrue(serializer.is_valid(), serializer.errors)
        serializer.save()
        for name in ['11.25,75.77', 'Address unavailable', 'unknown']:
            serializer = DoctorVisitCreateSerializer(self.visit, data={'location_name': name}, partial=True)
            self.assertFalse(serializer.is_valid())

    def test_public_service_requires_explicit_opt_in(self):
        with self.assertRaises(CommandError):
            call_command('backfill_visit_locations', url='https://nominatim.openstreetmap.org/reverse')
