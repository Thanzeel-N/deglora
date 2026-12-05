import 'package:flutter_test/flutter_test.dart';
import 'package:fieldwork_app/utils/request_ordering.dart';
import 'package:fieldwork_app/utils/visit_report_location.dart';

void main() {
  test('all pending stages precede newer completed requests', () {
    final rows = [
      {'id': 5, 'status': 'approved', 'created_at': '2026-12-02'},
      {'id': 1, 'status': 'pending', 'created_at': '2026-11-01'},
      {'id': 2, 'status': 'pending_supervisor', 'created_at': '2026-11-02'},
      {'id': 3, 'status': 'supervisor_approved', 'created_at': '2026-11-03'},
    ]..sort((a, b) => compareRequests(a, b));
    expect(rows.map((r) => r['id']), [3, 2, 1, 5]);
    rows.sort((a, b) => compareRequests(a, b, pendingFirst: false));
    expect(rows.first['id'], 5);
  });

  test('same-day expenses use creation time then ID, missing dates sort last',
      () {
    final rows = [
      {'id': 1, 'date': '2026-12-01', 'created_at': '2026-12-01T09:00:00Z'},
      {'id': 3, 'date': '2026-12-01', 'created_at': '2026-12-01T10:00:00Z'},
      {'id': 2, 'date': '2026-12-01', 'created_at': '2026-12-01T10:00:00Z'},
      {'id': 4, 'date': 'invalid'},
    ]..sort((a, b) => compareRequests(a, b, dateKey: 'date'));
    expect(rows.map((r) => r['id']), [3, 2, 1, 4]);
  });

  test('coordinate-only report rows resolve to readable locations', () async {
    expect(
        await visitReportLocation({'location': '11.25, 75.77'},
            lookup: (lat, lng) async {
          expect(lat, 11.25);
          expect(lng, 75.77);
          return 'Clinic Road, Kozhikode';
        }),
        'Clinic Road, Kozhikode');
  });

  test('stored addresses bypass lookup and zero coordinates remain valid',
      () async {
    expect(
        await visitReportLocation({'location': 'Clinic Road'},
            lookup: (_, __) async => throw StateError('must not call')),
        'Clinic Road');
    expect(
        await visitReportLocation({'latitude': 0, 'longitude': 0},
            lookup: (_, __) async => 'Gulf of Guinea'),
        'Gulf of Guinea');
  });

  test('failed lookups and missing GPS have truthful text fallbacks', () async {
    expect(
        await visitReportLocation({'location': '11.25,75.77'},
            lookup: (_, __) async => '📍 11.2500,75.7700'),
        'Address unavailable');
    expect(
        await visitReportLocation({'location': '11.25,75.77'},
            lookup: (_, __) async => throw Exception('offline')),
        'Address unavailable');
    expect(
        await visitReportLocation({'location': '-'}), 'Location not recorded');
  });
}
