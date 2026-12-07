from datetime import date, time, timedelta
import io
import json
import logging
from unittest.mock import patch

from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import RequestFactory, TestCase, override_settings
from django.utils import timezone
from rest_framework.test import APIClient

from .models import (
    Attendance,
    Doctor,
    ExpenseCategory,
    ExpenseClaim,
    ExpenseItem,
    Hospital,
    Product,
    SampleGivenItem,
    SampleRequest,
    ScheduledVisit,
    StaffSampleInventory,
    User,
)
from .observability import (
    JsonLogFormatter,
    RequestIDMiddleware,
    json_bad_request,
    json_not_found,
    json_permission_denied,
    json_server_error,
)


class ProductionSecurityReadinessTests(TestCase):
    def setUp(self):
        self.owner = User.objects.create_user(
            username='sec_owner', password='StrongPass123!', role='owner', first_name='Owner'
        )
        self.sup_a = User.objects.create_user(
            username='sec_sup_a', password='StrongPass123!', role='staff', is_supervisor=True, first_name='SupA'
        )
        self.rep_a = User.objects.create_user(
            username='sec_rep_a', password='StrongPass123!', role='staff', supervisor=self.sup_a, first_name='RepA'
        )
        self.sup_b = User.objects.create_user(
            username='sec_sup_b', password='StrongPass123!', role='staff', is_supervisor=True, first_name='SupB'
        )
        self.rep_b = User.objects.create_user(
            username='sec_rep_b', password='StrongPass123!', role='staff', supervisor=self.sup_b, first_name='RepB'
        )
        self.client = APIClient()

    def test_health_check_ok_and_hides_internal_errors(self):
        resp = self.client.get('/api/health/')
        self.assertEqual(resp.status_code, 200)
        self.assertEqual(resp.data, {'status': 'ok'})

        with patch('core.views.connection.cursor', side_effect=RuntimeError('mysql-secret-host-3306')):
            fail_resp = self.client.get('/api/health/')
        self.assertEqual(fail_resp.status_code, 503)
        self.assertEqual(fail_resp.data, {'status': 'error'})
        self.assertNotIn('mysql-secret-host', str(fail_resp.content))

    def test_supervisor_cannot_approve_own_or_other_team_attendance(self):
        att_own = Attendance.objects.create(staff=self.sup_a, date=date(2026, 12, 1), status='pending')
        att_b = Attendance.objects.create(staff=self.rep_b, date=date(2026, 12, 1), status='pending')
        att_a = Attendance.objects.create(staff=self.rep_a, date=date(2026, 12, 1), status='pending')

        self.client.force_authenticate(self.sup_a)
        self.assertEqual(
            self.client.post(f'/api/attendance/{att_own.id}/action/', {'action': 'approved'}).status_code, 403
        )
        self.assertEqual(
            self.client.post(f'/api/attendance/{att_b.id}/action/', {'action': 'approved'}).status_code, 403
        )
        self.assertEqual(
            self.client.post(f'/api/attendance/{att_a.id}/action/', {'action': 'approved'}).status_code, 200
        )

    def test_supervisor_cannot_read_or_export_cross_team_samples_expenses_or_doctors(self):
        hospital_b = Hospital.objects.create(name='B Clinic', created_by=self.rep_b)
        doctor_b = Doctor.objects.create(name='Dr B', hospital=hospital_b, created_by=self.rep_b)
        product = Product.objects.create(name='Serum', mrp=150)

        sr_b = SampleRequest.objects.create(
            staff=self.rep_b, doctor=doctor_b, product=product, quantity_requested=5
        )
        StaffSampleInventory.objects.create(staff=self.rep_b, product=product, quantity=4, total_given=1)
        SampleGivenItem.objects.create(staff=self.rep_b, doctor=doctor_b, product=product, quantity=1)
        cat = ExpenseCategory.objects.create(name='Travel', calculation_type='receipt')
        claim_b = ExpenseClaim.objects.create(staff=self.rep_b, date=date(2026, 12, 2), total_amount=250)
        ExpenseItem.objects.create(claim=claim_b, category=cat, calculated_amount=250)

        self.client.force_authenticate(self.sup_a)

        # Sample detail & inventory GET/POST blocked across teams
        self.assertEqual(self.client.get(f'/api/sample-requests/{sr_b.id}/').status_code, 404)
        inv_list = self.client.get(f'/api/sample-inventory/?staff_id={self.rep_b.id}')
        self.assertEqual(inv_list.status_code, 200)
        self.assertEqual(inv_list.data, [])
        self.assertEqual(
            self.client.post('/api/sample-inventory/', {'staff': self.rep_b.id, 'product': product.id, 'quantity': 1}).status_code,
            403,
        )

        # Report query parameter bypass prevented for cross-team staff_id(s)
        exp_rep = self.client.get(f'/api/reports/expenses/?staff_ids={self.rep_b.id}')
        self.assertEqual(exp_rep.status_code, 200)
        self.assertEqual(exp_rep.data['rows'], [])
        self.assertEqual(
            self.client.get(f'/api/reports/expenses/zip/?staff_ids={self.rep_b.id}').status_code, 404
        )
        sg_rep = self.client.get(f'/api/reports/samples-given/?staff_ids={self.rep_b.id}')
        self.assertEqual(sg_rep.status_code, 200)
        self.assertEqual(sg_rep.data['rows'], [])
        dl_rep = self.client.get(f'/api/reports/doctor-list/?staff_ids={self.rep_b.id}')
        self.assertEqual(dl_rep.status_code, 200)
        self.assertEqual(dl_rep.data['rows'], [])

        # Sample PDF scopes supervisor strictly to own team (empty CSV/PDF without rep_b)
        pdf_resp = self.client.get('/api/sample-report/pdf/')
        self.assertEqual(pdf_resp.status_code, 200)
        self.assertNotIn(b'RepB', pdf_resp.content)

        # ScheduledVisit cannot assign across teams
        sched_resp = self.client.post('/api/scheduled-visits/', {
            'staff': self.rep_b.id,
            'doctor': doctor_b.id,
            'scheduled_date': '2026-12-10',
        })
        self.assertEqual(sched_resp.status_code, 403)

    def test_error_handlers_and_upload_errors_do_not_leak_internals(self):
        self.client.force_authenticate(self.owner)
        bad_xlsx = SimpleUploadedFile('broken.xlsx', b'not-an-xlsx-zip', content_type='application/octet-stream')
        resp = self.client.post('/api/doctors/upload/', {'file': bad_xlsx})
        self.assertEqual(resp.status_code, 400)
        self.assertEqual(
            resp.data['detail'],
            'Could not read uploaded CSV or XLSX file. Check the file format and try again.',
        )

        rf = RequestFactory()
        req = rf.get('/missing/')
        self.assertEqual(json.loads(json_bad_request(req).content), {'detail': 'Bad request.'})
        self.assertEqual(json.loads(json_permission_denied(req).content), {'detail': 'Permission denied.'})
        self.assertEqual(json.loads(json_not_found(req).content), {'detail': 'Not found.'})
        self.assertEqual(json.loads(json_server_error(req).content), {'detail': 'Internal server error.'})

    def test_structured_json_formatter_and_request_id_middleware(self):
        rf = RequestFactory()
        req = rf.get('/api/health/', HTTP_X_REQUEST_ID='req-abc-123')
        captured = {}

        def view(_request):
            record = logging.LogRecord(
                name='core.test', level=logging.INFO, pathname=__file__, lineno=1,
                msg='health probed', args=(), exc_info=None,
            )
            captured['json'] = JsonLogFormatter().format(record)
            return json_not_found(_request)

        resp = RequestIDMiddleware(view)(req)
        self.assertEqual(resp['X-Request-ID'], 'req-abc-123')
        parsed = json.loads(captured['json'])
        self.assertEqual(parsed['request_id'], 'req-abc-123')
        self.assertEqual(parsed['level'], 'INFO')
        self.assertEqual(parsed['message'], 'health probed')

    def test_login_rate_throttle_and_cors_prod_separation(self):
        with override_settings():
            from rest_framework.throttling import AnonRateThrottle
            from .views import LoginRateThrottle

            with patch.object(LoginRateThrottle, 'get_rate', return_value='2/minute'):
                for _ in range(2):
                    r = self.client.post('/api/login/', {'username': 'nobody', 'password': 'wrong'})
                    self.assertEqual(r.status_code, 400)
                blocked = self.client.post('/api/login/', {'username': 'nobody', 'password': 'wrong'})
                self.assertEqual(blocked.status_code, 429)

        # Verify actual production settings module omits localhost CORS origins when DEBUG=False
        import importlib
        import os
        with patch.dict(
            os.environ,
            {
                'DEBUG': 'False',
                'SECRET_KEY': 'x' * 55,
                'ALLOWED_HOSTS': 'deglora.thanzeel.site',
                'CORS_ORIGINS': 'https://deglora.thanzeel.site',
                'CSRF_TRUSTED_ORIGINS': 'https://deglora.thanzeel.site',
                'DB_ENGINE': 'django.db.backends.mysql',
            },
        ):
            import appserver.settings as prod_settings
            importlib.reload(prod_settings)
            self.assertFalse(prod_settings.CORS_ALLOW_ALL_ORIGINS)
            self.assertEqual(prod_settings.CORS_ALLOWED_ORIGINS, ['https://deglora.thanzeel.site'])
            self.assertEqual(prod_settings.ALLOWED_HOSTS, ['deglora.thanzeel.site'])
            self.assertEqual(prod_settings.CSRF_TRUSTED_ORIGINS, ['https://deglora.thanzeel.site'])
            self.assertEqual(prod_settings.LOGGING['handlers']['console']['formatter'], 'json')

    def test_owner_can_update_all_supervisor_permission_flags(self):
        self.client.force_authenticate(self.owner)
        resp = self.client.patch(
            f'/api/staff/{self.sup_a.id}/update/',
            {
                'sup_can_view_salary': True,
                'sup_can_view_bank_account': True,
                'sup_can_view_attendance': False,
                'sup_can_view_expenses': False,
                'sup_can_edit_profile': True,
                'sup_can_view_samples': True,
                'sup_can_approve_samples': False,
            },
            format='json',
        )
        self.assertEqual(resp.status_code, 200)
        self.sup_a.refresh_from_db()
        self.assertTrue(self.sup_a.sup_can_view_salary)
        self.assertTrue(self.sup_a.sup_can_view_bank_account)
        self.assertFalse(self.sup_a.sup_can_view_attendance)
        self.assertFalse(self.sup_a.sup_can_view_expenses)
        self.assertTrue(self.sup_a.sup_can_edit_profile)
        self.assertTrue(self.sup_a.sup_can_view_samples)
        self.assertFalse(self.sup_a.sup_can_approve_samples)
