from django.test import TestCase
from django.utils import timezone
from rest_framework.test import APIClient

from core.models import Doctor, DoctorPreferredProduct, Hospital, Product, StaffHandover, User, StaffDoctorProduct


class DoctorProductAccessTests(TestCase):
    @classmethod
    def setUpTestData(cls):
        cls.owner = User.objects.create(username='owner', role='owner')
        cls.supervisor = User.objects.create(username='supervisor', is_supervisor=True)
        cls.staff = User.objects.create(username='staff', supervisor=cls.supervisor)
        cls.previous = User.objects.create(username='previous')
        cls.outsider = User.objects.create(username='outsider')
        cls.hospital = Hospital.objects.create(name='Hospital', created_by=cls.owner)
        cls.own = Doctor.objects.create(name='Own', hospital=cls.hospital, created_by=cls.staff)
        cls.shared = Doctor.objects.create(name='Shared', hospital=cls.hospital, created_by=cls.previous)
        cls.product = Product.objects.create(name='Product')
        cls.grant = StaffHandover.objects.create(
            source=cls.previous, recipient=cls.staff, granted_by=cls.owner,
        )

    def setUp(self):
        self.client = APIClient()

    def test_staff_owner_and_supervisor_can_add_remove_and_reload_products(self):
        for user in [self.staff, self.supervisor, self.owner]:
            self.client.force_authenticate(user)
            for doctor in [self.own, self.shared]:
                with self.subTest(user=user.username, doctor=doctor.name):
                    url = f'/api/doctors/{doctor.pk}/'
                    detail = self.client.get(url)
                    self.assertEqual(detail.status_code, 200)
                    self.assertTrue(detail.data['can_edit_products'])
                    self.assertEqual(detail.data['can_edit'], doctor == self.own or user == self.owner)
                    for _ in range(2):
                        response = self.client.post(url + 'preferred_products/',
                                                    {'product_id': self.product.pk}, format='json')
                        self.assertEqual(response.status_code, 200)
                    if user == self.staff and doctor == self.shared:
                        link = StaffDoctorProduct.objects.get(portfolio__doctor=doctor, portfolio__staff=user, product=self.product)
                    else:
                        link = DoctorPreferredProduct.objects.get(doctor=doctor, product=self.product)
                    self.assertEqual(link.added_by, user)
                    self.assertEqual([p['id'] for p in self.client.get(url).data['preferred_products']],
                                     [self.product.pk])
                    response = self.client.delete(url + 'preferred_products/',
                                                  {'product_id': self.product.pk}, format='json')
                    self.assertEqual(response.status_code, 200)
                    self.assertEqual(self.client.get(url).data['preferred_products'], [])

    def test_handover_does_not_allow_profile_or_catalog_edits(self):
        self.client.force_authenticate(self.staff)
        self.assertEqual(self.client.patch(f'/api/doctors/{self.shared.pk}/',
                                          {'name': 'Changed'}, format='json').status_code, 404)
        self.assertEqual(self.client.patch(f'/api/products/{self.product.pk}/',
                                          {'name': 'Changed'}, format='json').status_code, 403)

    def test_unrelated_or_revoked_staff_cannot_edit_even_with_staff_filter(self):
        DoctorPreferredProduct.objects.create(doctor=self.shared, product=self.product)
        self.grant.revoked_at = timezone.now()
        self.grant.save()
        for user in [self.staff, self.supervisor, self.outsider]:
            self.client.force_authenticate(user)
            for query in ['', f'?created_by={self.previous.pk}', f'?staff_id={self.previous.pk}']:
                for method in [self.client.post, self.client.delete]:
                    with self.subTest(user=user.username, query=query, method=method.__name__):
                        response = method(f'/api/doctors/{self.shared.pk}/preferred_products/{query}',
                                          {'product_id': self.product.pk}, format='json')
                        self.assertEqual(response.status_code, 404)
        self.assertTrue(DoctorPreferredProduct.objects.filter(doctor=self.shared, product=self.product).exists())
