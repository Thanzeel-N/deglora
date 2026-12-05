import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:fieldwork_app/core/network/api_client.dart';
import 'package:fieldwork_app/services/field_history_service.dart';
import 'package:fieldwork_app/utils/reports_pdf.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('prescribing export fetches all filtered pages and builds a paginated PDF', () async {
    final requests = <RequestOptions>[];
    ApiClient.instance.interceptors.clear();
    ApiClient.instance.interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
      requests.add(o);
      final page = o.queryParameters['page'];
      h.resolve(Response(requestOptions: o, data: {
        'count': 105, 'next': page == 1 ? '?page=2' : null,
        'results': List.generate(page == 1 ? 100 : 5, (i) => {
          'doctor_name': 'Doctor ${(page - 1) * 100 + i + 1}',
          'hospital_name': 'City Hospital and Specialist Clinic', 'product_name': 'Product A',
          'reported_on': '2026-10-24', 'is_active': i.isEven, 'staff_name': 'Field Staff',
        })}));
    }));
    final rows = await FieldHistoryService().all('/doctor-prescribing/', params: {'doctor': 7, 'product': 9});
    expect(rows.length, 105);
    expect(rows.last['doctor_name'], 'Doctor 105');
    expect(requests.map((r) => r.queryParameters).toList(), [
      {'doctor': 7, 'product': 9, 'page': 1}, {'doctor': 7, 'product': 9, 'page': 2}]);
    final bytes = await buildPrescribingReport(rows: rows, doctorLabel: 'Selected doctor',
      productLabel: 'Product A', font: pw.Font.helvetica(), boldFont: pw.Font.helveticaBold());
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    final file = File('build/test_artifacts/prescribing_report.pdf');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes);
  });

  test('failed later page cannot produce a partial export', () async {
    ApiClient.instance.interceptors.clear();
    ApiClient.instance.interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
      if (o.queryParameters['page'] == 2) {
        h.reject(DioException(requestOptions: o, type: DioExceptionType.connectionError));
      } else {
        h.resolve(Response(requestOptions: o, data: {'results': [{'id': 1}], 'next': '?page=2', 'count': 2}));
      }
    }));
    await expectLater(FieldHistoryService().all('/doctor-prescribing/'), throwsA(isA<DioException>()));
  });
}
