from django.test import TestCase
from rest_framework.test import APIRequestFactory, force_authenticate

from core.models import Doctor, Hospital, Product, SampleRequest, User
from core.views import sample_request_summary


class SampleSummaryTests(TestCase):
    @classmethod
    def setUpTestData(cls):
        cls.owner = User.objects.create(username='owner', role='owner')
        cls.supervisor = User.objects.create(username='supervisor', is_supervisor=True)
        cls.staff = User.objects.create(username='staff', supervisor=cls.supervisor)
        cls.other = User.objects.create(username='other')
        hospital = Hospital.objects.create(name='Hospital', created_by=cls.staff)
        cls.doctor = Doctor.objects.create(name='Doctor', hospital=hospital, created_by=cls.staff)
        cls.product = Product.objects.create(name='Product')
        for user, quantity in [(cls.staff, 2), (cls.supervisor, 3), (cls.other, 7)]:
            SampleRequest.objects.create(
                staff=user, doctor=cls.doctor, product=cls.product,
                request_type='doctor_asked', quantity_requested=quantity,
            )
        SampleRequest.objects.create(
            staff=cls.staff, product=cls.product,
            request_type='owner_request', quantity_requested=100,
        )

    def summary(self, user, params=None):
        request = APIRequestFactory().get('/sample-requests/summary/', params or {})
        if user:
            force_authenticate(request, user=user)
        return sample_request_summary(request)

    def test_totals_and_doctor_breakdown_follow_role_visibility(self):
        for user, total in [(self.staff, 2), (self.supervisor, 5), (self.owner, 12)]:
            with self.subTest(user=user.username):
                response = self.summary(user)
                self.assertEqual(response.status_code, 200)
                self.assertEqual(len(response.data), 1)
                self.assertEqual(response.data[0]['total_requested'], total)
                breakdown = response.data[0]['doctor_breakdown']
                self.assertEqual(sum(row['quantity_requested'] for row in breakdown), total)
                self.assertEqual(len({row['staff_id'] for row in breakdown}), len(breakdown))

    def test_shared_doctor_requests_are_separate_for_each_staff(self):
        request = SampleRequest.objects.get(staff=self.staff, request_type='doctor_asked')
        request.status = 'fulfilled'
        request.quantity_given = 2
        request.save()
        rows = self.summary(self.owner).data[0]['doctor_breakdown']
        by_staff = {row['staff_id']: row for row in rows}
        self.assertEqual(by_staff[self.staff.pk]['quantity_given'], 2)
        self.assertEqual(by_staff[self.other.pk]['quantity_given'], 0)
        self.assertEqual(by_staff[self.other.pk]['quantity_requested'], 7)

    def test_staff_filter_cannot_expose_another_team(self):
        for user in [self.staff, self.supervisor]:
            self.assertEqual(self.summary(user, {'staff_id': self.other.pk}).data, [])
        self.assertEqual(
            self.summary(self.supervisor, {'staff_id': self.staff.pk}).data[0]['total_requested'], 2,
        )

    def test_authentication_required(self):
        self.assertIn(self.summary(None).status_code, [401, 403])
