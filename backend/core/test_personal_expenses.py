from datetime import date
from decimal import Decimal

from django.test import TestCase
from rest_framework.test import APIRequestFactory, force_authenticate

from core.models import ExpenseClaim, User
from core.views import expense_claim_list, expense_summary


class PersonalExpenseScopeTests(TestCase):
    @classmethod
    def setUpTestData(cls):
        cls.owner = User.objects.create(username='owner', role='owner')
        cls.supervisor = User.objects.create(username='supervisor', is_supervisor=True)
        cls.staff = User.objects.create(username='staff', supervisor=cls.supervisor)
        cls.personal = ExpenseClaim.objects.create(
            staff=cls.supervisor, date=date(2026, 10, 24), total_amount=10)
        cls.team_claim = ExpenseClaim.objects.create(
            staff=cls.staff, date=date(2026, 10, 24), total_amount=90)

    def request(self, view, user, params=None):
        request = APIRequestFactory().get('/', params or {})
        force_authenticate(request, user=user)
        return view(request)

    def test_supervisor_list_and_totals_are_personal(self):
        response = self.request(expense_claim_list, self.supervisor)
        self.assertEqual([r['id'] for r in response.data], [self.personal.id])
        summary = self.request(expense_summary, self.supervisor).data
        self.assertEqual(summary['total_claims'], 1)
        self.assertEqual(Decimal(summary['total']), Decimal('10'))

    def test_staff_filter_cannot_expand_supervisor_access(self):
        params = {'staff_id': self.staff.id}
        self.assertEqual(self.request(expense_claim_list, self.supervisor, params).data, [])
        self.assertEqual(self.request(expense_summary, self.supervisor, params).data['total_claims'], 0)

    def test_owner_can_still_view_staff_claims(self):
        response = self.request(expense_claim_list, self.owner, {'staff_id': self.staff.id})
        self.assertEqual([r['id'] for r in response.data], [self.team_claim.id])
