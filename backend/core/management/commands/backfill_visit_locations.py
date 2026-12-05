"""Resolve missing visit place names outside the PDF request path."""
import time
from urllib.parse import urlparse

import requests
from django.core.management.base import BaseCommand, CommandError
from django.conf import settings
from core.models import DoctorVisit
from core.visit_locations import place_label


class Command(BaseCommand):
    help = ('Fill missing visit place names with a configured Nominatim-compatible provider. '
            'Run one worker only; names are reused by exact coordinates. No PDF generation waits on this job.')

    def add_arguments(self, parser):
        parser.add_argument('--limit', type=int, default=100)
        parser.add_argument('--delay', type=float, default=15.1)
        parser.add_argument('--url', default=getattr(settings, 'VISIT_GEOCODER_URL', ''))
        parser.add_argument('--allow-public-service', action='store_true',
                            help='Explicitly accept https://operations.osmfoundation.org/policies/nominatim/ '
                                 'for a small, single-machine job; maximum four requests/minute.')

    def handle(self, *args, **options):
        url = options['url']
        if not url or urlparse(url).scheme != 'https':
            raise CommandError('Set VISIT_GEOCODER_URL to your HTTPS reverse-geocoding endpoint.')
        public = urlparse(url).hostname == 'nominatim.openstreetmap.org'
        if public and not options['allow_public_service']:
            raise CommandError('Public service requires --allow-public-service and compliance with its usage policy. '
                               'Use a dedicated provider for regular production jobs.')
        if options['limit'] < 1 or options['delay'] < 0:
            raise CommandError('limit must be positive and delay cannot be negative.')
        delay = max(options['delay'], 15.1 if public else 0)
        visits = list(DoctorVisit.objects.filter(location_name='', latitude__isnull=False,
                                                 longitude__isnull=False).order_by('pk')[:options['limit']])
        updated = 0
        memo = {}
        last_request = None
        for visit in visits:
            key = (visit.latitude, visit.longitude)
            if key not in memo:
                known = DoctorVisit.objects.filter(latitude=key[0], longitude=key[1]).exclude(
                    location_name='').values_list('location_name', flat=True).first()
                label = place_label(known)
                if not label:
                    if last_request is not None:
                        time.sleep(max(0, delay - (time.monotonic() - last_request)))
                    try:
                        response = requests.get(url, params={
                            'lat': str(key[0]), 'lon': str(key[1]), 'format': 'json',
                            'zoom': 18, 'addressdetails': 1,
                        }, headers={'User-Agent': 'PharmBuds-VisitAddressBackfill/1.0',
                                    'Accept-Language': 'en'}, timeout=(3, 8))
                        response.raise_for_status()
                        label = place_label(response.json().get('display_name'))
                    except (requests.RequestException, ValueError, AttributeError):
                        # Stop on provider failure instead of hammering it or saving an error as a place.
                        self.stderr.write('Address provider unavailable; unresolved visits remain pending. Retry later.')
                        break
                    finally:
                        last_request = time.monotonic()
                memo[key] = label
            if memo[key]:
                # Do not overwrite a concurrently supplied name or changed coordinates.
                updated += DoctorVisit.objects.filter(pk=visit.pk, latitude=key[0], longitude=key[1],
                                                       location_name='').update(location_name=memo[key])
        self.stdout.write(f'Saved place names for {updated} visits; {len(visits) - updated} remain pending in this batch.')
