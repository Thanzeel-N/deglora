import json
from datetime import timedelta
from importlib import import_module
from unittest.mock import patch

from django.apps import apps
from django.db import connection
from django.test import TestCase
from django.utils import timezone
from rest_framework.test import APIClient

from core.models import (Doctor, Hospital, Product, PunchSession, SampleGivenItem,
                         SampleRequest, StaffSampleInventory, User)


class DirectSampleTests(TestCase):
    def setUp(self):
        self.staff = User.objects.create(username='staff')
        hospital = Hospital.objects.create(name='Hospital', created_by=self.staff)
        self.doctor = Doctor.objects.create(name='Doctor', hospital=hospital, created_by=self.staff)
        self.product = Product.objects.create(name='Product')
        self.now = timezone.now() - timedelta(minutes=2)
        self.session = PunchSession.objects.create(
            staff=self.staff, date=timezone.localdate(self.now),
            punch_in_time=self.now - timedelta(hours=1))
        self.inventory = StaffSampleInventory.objects.create(
            staff=self.staff, product=self.product, quantity=10)
        self.client = APIClient()
        self.client.force_authenticate(self.staff)
        patcher = patch('core.views._broadcast_timeline_and_visits')
        patcher.start()
        self.addCleanup(patcher.stop)

    def create_visit(self):
        response = self.client.post('/api/visits/', {
            'doctor': self.doctor.pk, 'punch_session': self.session.pk,
            'visit_time': self.now.isoformat(), 'sample_asked': 'false',
            'sample_given': 'true',
            'sample_given_items': json.dumps([{'product': self.product.pk, 'quantity': 2}]),
        }, format='multipart')
        self.assertEqual(response.status_code, 201, response.data)
        return response.data

    def test_direct_given_is_not_asked_and_inventory_is_deducted(self):
        visit = self.create_visit()
        self.assertEqual(visit['sample_requests_detail'], [])
        self.assertEqual(visit['samples_given_detail'][0]['quantity'], 2)
        self.assertFalse(SampleRequest.objects.exists())
        self.inventory.refresh_from_db()
        self.assertEqual((self.inventory.quantity, self.inventory.total_given), (8, 2))

    def test_edit_direct_given_does_not_create_request_or_double_deduct(self):
        visit = self.create_visit()
        response = self.client.patch(f"/api/visits/{visit['id']}/", {
            'sample_given_items': json.dumps([{'product': self.product.pk, 'quantity': 3}]),
        }, format='multipart')
        self.assertEqual(response.status_code, 200, response.data)
        self.assertFalse(SampleRequest.objects.exists())
        self.assertEqual(SampleGivenItem.objects.get().quantity, 3)
        self.inventory.refresh_from_db()
        self.assertEqual((self.inventory.quantity, self.inventory.total_given), (7, 3))

    def test_reading_requests_does_not_invent_requests(self):
        self.create_visit()
        for params in ({}, {'request_type': 'doctor_asked'}):
            response = self.client.get('/api/sample-requests/', params)
            self.assertEqual(response.status_code, 200, response.data)
            self.assertEqual(response.data, [])
        self.assertFalse(SampleRequest.objects.exists())

    def test_genuine_request_is_fulfilled(self):
        request = SampleRequest.objects.create(
            staff=self.staff, doctor=self.doctor, product=self.product,
            request_type='doctor_asked', quantity_requested=2)
        self.create_visit()
        request.refresh_from_db()
        self.assertEqual((request.status, request.quantity_given), ('fulfilled', 2))
        self.assertEqual(SampleRequest.objects.count(), 1)

    def shared_request(self, status='pending'):
        from core.models import StaffHandover
        owner = User.objects.create(username='handover-owner', role='owner')
        source = User.objects.create(username='source-A')
        recipient = User.objects.create(username='recipient-C')
        self.doctor.created_by = source
        self.doctor.save(update_fields=['created_by'])
        for staff in (self.staff, recipient):
            StaffHandover.objects.create(source=source, recipient=staff, granted_by=owner)
        return SampleRequest.objects.create(
            staff=recipient, doctor=self.doctor, product=self.product,
            request_type='doctor_asked', quantity_requested=5,
            status=status, quantity_given=5 if status == 'fulfilled' else 0)

    def test_b_delivery_does_not_fulfill_c_request_after_handover(self):
        request = self.shared_request()
        self.create_visit()
        request.refresh_from_db()
        self.assertEqual((request.status, request.quantity_given), ('pending', 0))
        self.assertEqual(SampleGivenItem.objects.get().staff_id, self.staff.pk)

    def test_editing_b_delivery_does_not_reset_c_fulfilled_request(self):
        request = self.shared_request(status='fulfilled')
        visit = self.create_visit()
        response = self.client.patch(f"/api/visits/{visit['id']}/", {
            'sample_given_items': json.dumps([{'product': self.product.pk, 'quantity': 3}]),
        }, format='multipart')
        self.assertEqual(response.status_code, 200, response.data)
        request.refresh_from_db()
        self.assertEqual((request.status, request.quantity_given), ('fulfilled', 5))

    def test_b_cannot_fulfill_c_request_by_id_on_create_or_edit(self):
        request = self.shared_request()
        response = self.client.post('/api/visits/', {
            'doctor': self.doctor.pk, 'punch_session': self.session.pk,
            'visit_time': self.now.isoformat(),
            'fulfill_request_ids': json.dumps([request.pk]),
        }, format='multipart')
        self.assertEqual(response.status_code, 201, response.data)
        request.refresh_from_db()
        self.assertEqual((request.status, request.quantity_given), ('pending', 0))
        response = self.client.patch(f"/api/visits/{response.data['id']}/", {
            'fulfill_request_ids': json.dumps([request.pk]),
        }, format='multipart')
        self.assertEqual(response.status_code, 200, response.data)
        request.refresh_from_db()
        self.assertEqual((request.status, request.quantity_given), ('pending', 0))
        self.inventory.refresh_from_db()
        self.assertEqual(self.inventory.quantity, 10)

