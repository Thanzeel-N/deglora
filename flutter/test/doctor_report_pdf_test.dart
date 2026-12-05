import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fieldwork_app/utils/reports_pdf.dart';
import 'package:fieldwork_app/utils/visit_report_location.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('report GPS formatting never calls a geocoder', () async {
    expect(
        await visitReportLocation({'location': '11.25,75.77'},
            resolveAddress: false,
            lookup: (_, __) => throw StateError('network lookup forbidden')),
        'Visit address pending');
    expect(
        await visitReportLocation({'latitude': 0, 'longitude': 0},
            resolveAddress: false),
        'Visit address pending');
    expect(
        await visitReportLocation({'location_name': 'Clinic Road, Kozhikode',
          'location': '11.25,75.77'}, resolveAddress: false),
        'Clinic Road, Kozhikode');
    expect(
        await visitReportLocation({'location': 'Clinic Road'},
            resolveAddress: false),
        'Clinic Road');
  });

  test('large audit PDF builds offline with all pages', () async {
    final rows = List.generate(
        1000,
        (i) => <String, dynamic>{
              'doctor_name': 'Doctor ${i + 1}',
              'hospital_name': 'Community Clinic',
              'staff_name': 'Field Staff',
              'visit_time': '03 Dec 2026, 10:30 AM',
              'location': '11.25,75.77',
              'location_name': 'Clinic Road, Kozhikode, Kerala',
              'sample_details': 'Sample A (x2), Sample B (x1)',
            });
    final watch = Stopwatch()..start();
    final bytes = await buildDoctorVisitsReport(
        staffLabel: 'All Staff',
        periodLabel: '01 Dec 2026 - 03 Dec 2026',
        totalVisits: rows.length,
        rows: rows);
    watch.stop();
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    expect(watch.elapsed, lessThan(const Duration(seconds: 15)));
    // Kept in test output to compare performance across future changes.
    debugPrint(
        '1000-row PDF: ${watch.elapsedMilliseconds} ms, ${bytes.length} bytes');
  });

  test('empty report exports', () async {
    final bytes = await buildDoctorVisitsReport(
        staffLabel: 'No staff', periodLabel: 'Today', totalVisits: 0, rows: []);
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
  });
}
