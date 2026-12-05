import time
from datetime import datetime, timedelta, timezone
from io import BytesIO
from types import SimpleNamespace
from unittest.mock import patch
from PIL import Image
from django.core.files.base import ContentFile
from django.test import SimpleTestCase
from django.core.cache import cache
from core.utils import convert_image_field_to_webp
from core.views import (
    _sample_coordinates,
    _get_batch_road_distances,
    _get_road_distances_for_route_osrm,
    _osrm_route_path,
    _outage_osrm_distance,
    _calculate_day_stats,
    _haversine_km,
    MAX_OSRM_POINTS,
    OSRM_DISTANCE_BREAKER_KEY,
    OSRM_ROUTE_BREAKER_KEY,
    OSRM_OUTAGE_ROUTE_BREAKER_KEY,
    OSRM_OUTAGE_TIMEOUT,
)
import requests as http_requests

class TravelDistanceTestCase(SimpleTestCase):
    def stats(self, distances_metres, interval=15, road_factor=1.0):
        start = datetime(2026, 1, 1, tzinfo=timezone.utc)
        metres_per_degree = _haversine_km(0, 0, 0, 1) * 1000
        logs = [SimpleNamespace(
            latitude=0, longitude=distance / metres_per_degree,
            timestamp=start + timedelta(seconds=i * interval),
        ) for i, distance in enumerate(distances_metres)]
        session = SimpleNamespace(punch_in_time=start, punch_out_time=logs[-1].timestamp)
        queryset = SimpleNamespace(order_by=lambda field: logs)
        with patch('core.views._get_batch_road_distances', side_effect=lambda coords: [
            _haversine_km(*a, *b) * road_factor for a, b in zip(coords, coords[1:])
        ]):
            return _calculate_day_stats(session, queryset)

    def test_120km_trip_retains_18km_of_short_movements(self):
        # 102km at 48km/h plus 18km at 14.4km/h. Previously returned 102km.
        points = [i * 200 for i in range(511)]
        points.extend(102000 + i * 60 for i in range(1, 301))
        stats = self.stats(points)
        self.assertAlmostEqual(stats['total_km'], 120, places=2)
        self.assertAlmostEqual(stats['vehicle_km'], 120, places=2)
        self.assertEqual(stats['outage_km'], 0)

    def test_stationary_jitter_does_not_accumulate_distance(self):
        stats = self.stats([0] + [30, -30, 20, -20, 0] * 100)
        self.assertEqual(stats['total_km'], 0)

    def test_slow_walking_is_not_misclassified_as_outage(self):
        stats = self.stats([i * 4 for i in range(101)], interval=20)
        self.assertAlmostEqual(stats['total_km'], 0.4, delta=0.08)
        self.assertEqual(stats['walking_km'], stats['total_km'])
        self.assertEqual(stats['outage_km'], 0)

    def test_snapped_road_cannot_shorten_recorded_displacement(self):
        stats = self.stats([0, 200, 400], road_factor=0.8)
        self.assertEqual(stats['total_km'], 0.4)

    def test_waiting_intervals_are_not_counted_repeatedly(self):
        stats = self.stats([0, 10, 0, 10], interval=120)
        self.assertEqual(stats['total_waiting_minutes'], 6)

class TimelinePerformanceTestCase(SimpleTestCase):
    def setUp(self):
        cache.clear()
        # Generate 1,405 GPS coordinates simulating a real staff day route
        self.coords_1405 = [
            (12.9716 + (i * 0.0001), 77.5946 + (i * 0.0001))
            for i in range(1405)
        ]

    def test_sample_coordinates_preserves_start_end_and_limit(self):
        sampled, indices = _sample_coordinates(self.coords_1405, max_pts=100)
        self.assertLessEqual(len(sampled), 100)
        self.assertEqual(len(sampled), len(indices))
        # Preserve first point
        self.assertEqual(sampled[0], self.coords_1405[0])
        self.assertEqual(indices[0], 0)
        # Preserve last point
        self.assertEqual(sampled[-1], self.coords_1405[-1])
        self.assertEqual(indices[-1], 1404)

    def test_batch_road_distances_returns_correct_length(self):
        # Even with sampling, output list length must match raw leg count (1,404)
        distances = _get_batch_road_distances(self.coords_1405)
        self.assertEqual(len(distances), len(self.coords_1405) - 1)
        self.assertTrue(all(d >= 0 for d in distances))

    def test_osrm_failure_triggers_circuit_breaker_and_fast_fallback(self):
        # FIX: use requests.exceptions.ConnectionError to properly trigger
        # the circuit breaker — generic Exception doesn't trip it.
        with patch('core.views.http_requests.get', side_effect=http_requests.exceptions.ConnectionError('Read timed out')):
            start_time = time.time()
            distances = _get_batch_road_distances(self.coords_1405)
            elapsed = time.time() - start_time

            # Verify leg distance list length
            self.assertEqual(len(distances), len(self.coords_1405) - 1)
            # Verify circuit breaker was set
            self.assertTrue(cache.get(OSRM_DISTANCE_BREAKER_KEY))
            # Verify entire route calculated in < 1.0 seconds (preventing Gunicorn 30s timeout)
            self.assertLess(elapsed, 1.0)

    def test_circuit_breaker_bypasses_osrm_instantly(self):
        cache.set(OSRM_DISTANCE_BREAKER_KEY, True, 60)
        start_time = time.time()
        distances = _get_batch_road_distances(self.coords_1405)
        elapsed = time.time() - start_time

        self.assertEqual(len(distances), len(self.coords_1405) - 1)
        # Verify instant execution when circuit breaker is active (< 50ms)
        self.assertLess(elapsed, 0.05)

    def test_outage_distance_uses_osrm_route_distance(self):
        response_payload = {
            'code': 'Ok',
            'routes': [{
                'distance': 12345,
                'geometry': '_p~iF~ps|U_ulLnnqC_mqNvxq`@',
            }],
        }
        mock_response = SimpleNamespace(json=lambda: response_payload)
        prev = SimpleNamespace(latitude=38.5, longitude=-120.2)
        curr = SimpleNamespace(latitude=43.252, longitude=-126.453)

        with patch('core.views.http_requests.get', return_value=mock_response) as mocked_get:
            dist = _outage_osrm_distance(prev, curr, haversine_dist=10.0)

        self.assertEqual(dist, 12.345)
        self.assertEqual(mocked_get.call_args.kwargs['timeout'], OSRM_OUTAGE_TIMEOUT)

    def test_outage_route_path_uses_shared_osrm_result(self):
        response_payload = {
            'code': 'Ok',
            'routes': [{
                'distance': 12345,
                'geometry': '_p~iF~ps|U_ulLnnqC_mqNvxq`@',
            }],
        }
        mock_response = SimpleNamespace(json=lambda: response_payload)

        with patch('core.views.http_requests.get', return_value=mock_response):
            route = _osrm_route_path([(38.5, -120.2), (43.252, -126.453)], timeout=OSRM_OUTAGE_TIMEOUT)

        self.assertEqual(route, [[38.5, -120.2], [40.7, -120.95], [43.252, -126.453]])

    def test_outage_distance_ignores_normal_route_breaker(self):
        cache.set(OSRM_ROUTE_BREAKER_KEY, True, 60)
        response_payload = {
            'code': 'Ok',
            'routes': [{
                'distance': 12345,
                'geometry': '_p~iF~ps|U_ulLnnqC_mqNvxq`@',
            }],
        }
        mock_response = SimpleNamespace(json=lambda: response_payload)
        prev = SimpleNamespace(latitude=38.5, longitude=-120.2)
        curr = SimpleNamespace(latitude=43.252, longitude=-126.453)

        with patch('core.views.http_requests.get', return_value=mock_response):
            dist = _outage_osrm_distance(prev, curr, haversine_dist=10.0)

        self.assertEqual(dist, 12.345)
        self.assertIsNone(cache.get(OSRM_OUTAGE_ROUTE_BREAKER_KEY))


class WebPConversionTestCase(SimpleTestCase):
    def test_convert_png_to_webp(self):
        # Create an in-memory PNG image with RGBA transparency
        img = Image.new('RGBA', (100, 100), color=(255, 0, 0, 128))
        buf = BytesIO()
        img.save(buf, format='PNG')
        buf.seek(0)

        file_obj = ContentFile(buf.read(), name='test_va.png')
        new_name, new_file = convert_image_field_to_webp(file_obj)

        self.assertEqual(new_name, 'test_va.webp')
        self.assertIsNotNone(new_file)

        # Verify converted WebP format and dimensions
        converted_img = Image.open(new_file)
        self.assertEqual(converted_img.format, 'WEBP')
        self.assertEqual(converted_img.size, (100, 100))
