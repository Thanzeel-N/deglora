from io import StringIO
from unittest.mock import patch

from django.contrib.auth import get_user_model
from django.core.management import call_command
from django.core.management.base import CommandError
from django.db import connection
from django.db.migrations.loader import MigrationLoader
from django.test import TestCase


class FreshClientTests(TestCase):
    def test_schema_has_one_fresh_core_baseline_and_no_seed_accounts(self):
        loader = MigrationLoader(connection)
        self.assertEqual(loader.graph.leaf_nodes('core'), [('core', '0004_production_indexes')])
        self.assertFalse(get_user_model().objects.exists())
        from core.models import DoctorVisit, StaffHandover
        self.assertIn('abm_supervisor', [field.name for field in DoctorVisit._meta.fields])
        self.assertIn('unique_active_staff_handover', [constraint.name for constraint in StaffHandover._meta.constraints])

    def test_owner_bootstrap_sets_application_role_and_hashes_password(self):
        password = 'Only-for-the-isolated-bootstrap-test!42'
        with patch('core.management.commands.create_client_owner.getpass', side_effect=[password, password]):
            call_command('create_client_owner', username='owner', email='owner@example.invalid', stdout=StringIO())
        owner = get_user_model().objects.get(username='owner')
        self.assertEqual(owner.role, 'owner')
        self.assertTrue(owner.is_superuser)
        self.assertTrue(owner.check_password(password))
        self.assertNotEqual(owner.password, password)
        with self.assertRaises(CommandError):
            call_command('create_client_owner', username='owner', email='owner@example.invalid', stdout=StringIO())

    def test_mismatched_password_creates_no_account(self):
        with patch('core.management.commands.create_client_owner.getpass', side_effect=['one', 'two']):
            with self.assertRaises(CommandError):
                call_command('create_client_owner', username='owner', email='owner@example.invalid', stdout=StringIO())
        self.assertFalse(get_user_model().objects.exists())
