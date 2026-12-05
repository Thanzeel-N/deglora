from datetime import datetime, timedelta, timezone
from unittest import TestCase

from core.timeline_activity import activity_entries


class TimelineActivityTests(TestCase):
    start = datetime(2026, 10, 24, 3, tzinfo=timezone.utc)

    def point(self, minute, latitude=10, accuracy=10):
        return {'timestamp': self.start + timedelta(minutes=minute),
                'latitude': latitude, 'longitude': 76, 'accuracy': accuracy}

    def test_wait_duration_and_movement_are_separate(self):
        points = [self.point(i) for i in range(5)] + [self.point(5, 10.01), self.point(6, 10.02)]
        events = activity_entries(points, self.start, self.start + timedelta(minutes=6))
        self.assertEqual([e['type'] for e in events], ['stop', 'travel'])
        self.assertEqual(events[0]['duration_seconds'], 240)
        self.assertEqual(events[1]['duration_seconds'], 120)

    def test_same_location_across_missing_samples_is_gap_not_wait(self):
        events = activity_entries([self.point(0), self.point(20)],
                                  self.start, self.start + timedelta(minutes=20))
        self.assertEqual([e['type'] for e in events], ['tracking_gap'])
        self.assertEqual(events[0]['duration_seconds'], 1200)

    def test_poor_accuracy_does_not_establish_wait(self):
        events = activity_entries([self.point(i, accuracy=500) for i in range(11)],
                                  self.start, self.start + timedelta(minutes=10))
        self.assertEqual([e['type'] for e in events], ['tracking_gap'])
        self.assertIsNone(events[0]['latitude'])
        self.assertIsNone(events[0]['end_latitude'])

    def test_gap_endpoint_locations_and_session_boundaries(self):
        events = activity_entries([self.point(-5), self.point(6), self.point(7), self.point(30)],
                                  self.start, self.start + timedelta(minutes=15))
        gaps = [e for e in events if e['type'] == 'tracking_gap']
        self.assertEqual(len(gaps), 2)
        self.assertIsNone(gaps[0]['latitude'])
        self.assertEqual(gaps[0]['end_latitude'], 10)
        self.assertEqual(gaps[1]['latitude'], 10)
        self.assertIsNone(gaps[1]['end_latitude'])

    def test_shuffled_and_duplicate_points_do_not_duplicate_time(self):
        points = [self.point(3), self.point(1), self.point(0), self.point(2), self.point(2)]
        events = activity_entries(points, self.start, self.start + timedelta(minutes=3))
        self.assertEqual(len(events), 1)
        self.assertEqual(events[0]['type'], 'stop')
        self.assertEqual(events[0]['duration_seconds'], 180)
