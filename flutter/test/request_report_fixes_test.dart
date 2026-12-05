import 'package:flutter_test/flutter_test.dart';
import 'package:fieldwork_app/utils/request_ordering.dart';
import 'package:fieldwork_app/utils/visit_report_location.dart';

void main() {
  test('all pending stages precede completed requests, newest first', () {
    final rows = [
      {'id': 9, 'status': 'approved', 'created_at': '2026-12-02'},
      {'id': 1, 'status': 'pending', 'created_at': '2026-11-01'},
      {'id': 3, 'status': 'supervisor_approved', 'created_at': '2026-12-01'},
      {'id': 4, 'status': 'pending_supervisor', 'created_at': '2026-12-01'},
    ]..sort(compareRequests);
    expect(rows.map((r) => r['id']), [4, 3, 1, 9]);
    rows.sort((a, b) => compareRequests(a, b, pendingFirst: false));
    expect(rows.map((r) => r['id']), [9, 4, 3, 1]);
  });
  test('same-day expenses use submission time then ID', () {
    expect(compareRequests(
      {'id': 2, 'status': 'pending', 'date': '2026-12-01'},
      {'id': 1, 'status': 'pending', 'date': '2026-12-01'},
      dateKey: 'date'), lessThan(0));
  });
  test('legacy coordinate text resolves to a place', () async {
    expect(await visitReportLocation({'location': '11.25, 75.78'},
      lookup: (lat, lng) async {
        expect(lat, 11.25);
        expect(lng, 75.78);
        return 'Kozhikode, Kerala';
      }), 'Kozhikode, Kerala');
  });
  test('failed lookup never substitutes the registered clinic for the visit place', () async {
    expect(await visitReportLocation({
      'latitude': 0, 'longitude': 75, 'hospital_address': 'Clinic Road, Kerala',
    }, lookup: (_, __) async => '📍 0.0000,75.0000'),
      'Address unavailable');
    expect(await visitReportLocation({'location': '-'}), 'Location not recorded');
  });
}
