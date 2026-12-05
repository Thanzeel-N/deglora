"""Explicitly attribute legacy joint visits to today's assigned supervisor."""
from django.core.management.base import BaseCommand, CommandError
from django.db import connection, transaction
from django.db.models import Max

from core.models import DoctorVisit, User
from core.visit_participation import legacy_abm_selected


class Command(BaseCommand):
    help = ('Link unassigned ABM/Manager visit reports to the reporting staff member\'s '
            'current active supervisor. Preview by default; use --apply to save.')

    def add_arguments(self, parser):
        mode = parser.add_mutually_exclusive_group()
        mode.add_argument('--apply', action='store_true', help='Save the links.')
        mode.add_argument('--dry-run', action='store_true', help='Preview only (the default).')
        parser.add_argument('--staff-id', type=int, help='Limit to one reporting staff member.')

    def handle(self, *args, **options):
        with connection.cursor() as cursor:
            columns = connection.introspection.get_table_description(cursor, DoctorVisit._meta.db_table)
        if 'abm_supervisor_id' not in {column.name for column in columns}:
            raise CommandError('Run python manage.py migrate before backfill_abm_visits (migration 0039 is required).')

        apply = options['apply']
        staff_id = options.get('staff_id')
        if staff_id is not None and not User.objects.filter(pk=staff_id).exists():
            raise CommandError('Staff ID does not exist.')
        # Do not sweep newly arriving reports into a running historical update.
        last_id = DoctorVisit.objects.aggregate(last_id=Max('pk'))['last_id'] or 0
        unlinked = DoctorVisit.objects.filter(abm_supervisor__isnull=True, pk__lte=last_id)
        if staff_id is not None:
            unlinked = unlinked.filter(staff_id=staff_id)
        staff_ids = list(unlinked.order_by().values_list('staff_id', flat=True).distinct())
        linked = skipped = unrelated = 0
        self.stdout.write('APPLY: saving links.' if apply else 'DRY RUN: no changes will be saved.')
        for reporter_id in sorted(staff_ids):
            # Visit submission also locks this staff row. Reassignment cannot
            # change the chosen supervisor halfway through this staff's batch.
            with transaction.atomic():
                reporter = User.objects.select_for_update().get(pk=reporter_id)
                supervisor_id = User.objects.filter(pk=reporter.supervisor_id,
                    is_active=True, is_supervisor=True).exclude(pk=reporter.pk).values_list('pk', flat=True).first()
                cursor_id = count = skipped_staff = 0
                while True:
                    visits = unlinked.filter(staff_id=reporter_id, pk__gt=cursor_id).order_by('pk')
                    if apply:
                        visits = visits.select_for_update()
                    batch = list(visits.values_list('pk', 'meeting_done_with')[:500])
                    if not batch:
                        break
                    selected = [pk for pk, roles in batch if legacy_abm_selected(roles)]
                    unrelated += len(batch) - len(selected)
                    cursor_id = batch[-1][0]
                    if supervisor_id is None:
                        skipped_staff += len(selected)
                    elif apply:
                        count += DoctorVisit.objects.filter(pk__in=selected, abm_supervisor__isnull=True).update(
                            abm_supervisor_id=supervisor_id)
                    else:
                        count += len(selected)
                linked += count
                skipped += skipped_staff
                if count:
                    self.stdout.write(f'Staff {reporter_id} -> supervisor {supervisor_id}: {count} visits')
                if skipped_staff:
                    self.stdout.write(f'Staff {reporter_id}: skipped {skipped_staff} visits (no valid active supervisor)')
        verb = 'Linked' if apply else 'Would link'
        self.stdout.write(self.style.SUCCESS(
            f'{verb}: {linked}. Skipped without supervisor: {skipped}. '
            f'Unlinked reports without ABM/Manager selection: {unrelated}.'))
        self.stdout.write('Existing links and original visit dates were preserved. Dues are calculated from those dates.')
