from django.core.management.base import BaseCommand
from core.shift_closing import close_stale_shifts


class Command(BaseCommand):
    help = 'Close overdue open shifts at midnight in the configured business timezone.'

    def handle(self, *args, **options):
        self.stdout.write(f'Closed {close_stale_shifts()} overdue shift(s).')
