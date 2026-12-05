from datetime import date

from django.test import TestCase
from rest_framework.test import APIRequestFactory, force_authenticate

from core.models import ExpenseClaim, ProductNotification, User
from core.views import ProductNotificationViewSet, expense_claim_list


class ExpenseClaimOrderingTests(TestCase):
    @classmethod
    def setUpTestData(cls):
        cls.owner = User.objects.create(username='expense-owner', role='owner')
        cls.staff = User.objects.create(username='expense-staff')

        cls.approved_newer = ExpenseClaim.objects.create(
            staff=cls.staff,
            date=date(2026, 10, 20),
            status='approved',
        )
        cls.pending_older = ExpenseClaim.objects.create(
            staff=cls.staff,
            date=date(2026, 10, 1),
            status='pending',
        )

    def test_pending_claims_are_listed_before_newer_completed_claims(self):
        request = APIRequestFactory().get('/expense-claims/')
        force_authenticate(request, user=self.owner)

        response = expense_claim_list(request)

        self.assertEqual(response.status_code, 200)
        self.assertEqual(
            [claim['id'] for claim in response.data],
            [self.pending_older.pk, self.approved_newer.pk],
        )


class ProductNotificationQueryTests(TestCase):
    @classmethod
    def setUpTestData(cls):
        cls.user = User.objects.create(username='notification-user')
        cls.other = User.objects.create(username='notification-other')
        cls.global_notification = ProductNotification.objects.create(
            product_name='Global',
            notification_type='added',
            message='Visible to everyone',
        )
        cls.user_notification = ProductNotification.objects.create(
            product_name='Mine',
            notification_type='added',
            message='Visible to this user',
            recipient=cls.user,
        )
        ProductNotification.objects.create(
            product_name='Other',
            notification_type='added',
            message='Not visible to this user',
            recipient=cls.other,
        )

    def test_queryset_includes_global_and_user_notifications(self):
        request = APIRequestFactory().get('/product-notifications/')
        force_authenticate(request, user=self.user)
        view = ProductNotificationViewSet()
        # Direct get_queryset calls bypass DRF authentication/dispatch.
        request.user = self.user
        view.request = request

        notification_ids = set(view.get_queryset().values_list('id', flat=True))

        self.assertEqual(
            notification_ids,
            {self.global_notification.pk, self.user_notification.pk},
        )
