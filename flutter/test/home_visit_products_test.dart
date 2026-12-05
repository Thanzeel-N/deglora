import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fieldwork_app/core/network/api_client.dart';
import 'package:fieldwork_app/widgets/visit_log_modal.dart';

void main() {
  testWidgets(
      'Home visit can choose products from doctor and later catalogue pages',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({'user_data': '{"id":1}'});
    SharedPreferences.setMockInitialValues({});
    final pages = <int>[];
    ApiClient.instance.interceptors.clear();
    addTearDown(() => ApiClient.instance.interceptors.clear());
    ApiClient.instance.interceptors
        .add(InterceptorsWrapper(onRequest: (options, handler) {
      dynamic data;
      if (options.path == '/products/') {
        final page = options.queryParameters['page'] as int;
        pages.add(page);
        data = {
          'next': page == 1 ? '/products/?page=2' : null,
          'results': [
            {'id': page + 1, 'name': 'Catalogue product $page'}
          ]
        };
      } else if (options.path == '/doctors/') {
        data = {
          'results': [
            {'id': 5, 'name': 'Doctor', 'hospital_name': 'Clinic'}
          ]
        };
      } else if (options.path == '/doctors/5/') {
        data = {
          'id': 5,
          'name': 'Doctor',
          'preferred_products': [
            {'id': 1, 'name': 'Doctor product'}
          ]
        };
      } else {
        handler.reject(DioException(requestOptions: options));
        return;
      }
      handler.resolve(Response(requestOptions: options, data: data));
    }));
    await tester.pumpWidget(ProviderScope(
        child: MaterialApp(
            home: Builder(
                builder: (context) => Scaffold(
                      body: TextButton(
                          onPressed: () => showVisitLogModal(context),
                          child: const Text('Log from Home')),
                    )))));
    await tester.tap(find.text('Log from Home'));
    await tester.pumpAndSettle();
    expect(pages, [1, 2]);
    await tester.tap(find.text('Tap to select Doctor...'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dr. Doctor'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Select products'));
    await tester.tap(find.text('Select products'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Doctor product'));
    await tester.tap(find.text('All products'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Catalogue product 2'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply (2)'));
    await tester.pumpAndSettle();
    expect(find.byType(InputChip), findsNWidgets(2));
    expect(find.text('Main product promoted (optional)'), findsOneWidget);
  });
}
