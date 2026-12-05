"""Read-only verification run with the same environment as the VPS web process."""
from django.core.management.base import BaseCommand, CommandError
from django.db import connection
from django.db.migrations.recorder import MigrationRecorder
from django.urls import resolve, Resolver404


class Command(BaseCommand):
    help = 'Check prescribing/handover routes and field-work migrations without changing data.'

    def handle(self, *args, **options):
        failures = []
        for path in ('/api/doctor-prescribing/', '/api/staff-handovers/'):
            try:
                match = resolve(path)
                if getattr(match.func, 'actions', {}).get('post') != 'create':
                    failures.append(f'{path}: POST create route missing')
                else:
                    self.stdout.write(f'OK route: {path}')
            except Resolver404:
                failures.append(f'{path}: route missing')
        applied = MigrationRecorder(connection).applied_migrations()
        for name in (
            '0001_initial',
            '0002_optional_doctor_hospital',
            '0003_doctor_status_and_visit_location',
            '0004_production_indexes',
        ):
            if ('core', name) not in applied:
                failures.append(f'Pending migration: core.{name}')
            else:
                self.stdout.write(f'OK migration: core.{name}')
        tables = set(connection.introspection.table_names())
        for table in ('core_doctorprescribing', 'core_staffhandover'):
            if table not in tables:
                failures.append(f'Missing table: {table}')
        if failures:
            raise CommandError('\n'.join(failures))
        self.stdout.write(self.style.SUCCESS('Field-work backend checks passed. Verify the running HTTP service after restarting it.'))
