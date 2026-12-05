import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fieldwork_app/core/network/api_client.dart';
import 'package:fieldwork_app/widgets/doctor_recency_badge.dart';
import 'package:fieldwork_app/widgets/previous_doctor_visits.dart';

void main() {
  tearDown(() => ApiClient.instance.interceptors.clear());
  for (final size in [const Size(375, 812), const Size(812, 375)]) {
    testWidgets('recency shows actual days and wraps at $size', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(2)),
        child: const SingleChildScrollView(
            child: SizedBox(
                width: 200,
                child: Column(children: [
                  DoctorRecencyBadge(days: 18, overdue: true),
                  DoctorRecencyBadge(days: 3, overdue: false),
                  DoctorRecencyBadge(days: 0, overdue: false),
                  DoctorRecencyBadge(days: null, overdue: true),
                ]))),
      ))));
      expect(find.text('Due · 18 days'), findsOneWidget);
      expect(find.text('Visited 3 days ago'), findsOneWidget);
      expect(find.text('Visited today'), findsOneWidget);
      expect(find.text('Not visited yet'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets(
      'previous visit shows details, opens selected ID and retries errors',
      (tester) async {
    var fail = true;
    int? opened;
    ApiClient.instance.interceptors.clear();
    ApiClient.instance.interceptors
        .add(InterceptorsWrapper(onRequest: (options, handler) {
      expect(options.path, '/visits/10/previous-visits/');
      if (fail) {
        handler.reject(DioException(requestOptions: options));
      } else {
        handler.resolve(Response(requestOptions: options, data: [
          {
            'id': 9,
            'visit_time': '2026-11-29T10:00:00+05:30',
            'notes': 'Discussed follow-up',
            'sample_asked': true,
            'products_shown_detail': [
              {'name': 'Product A'}
            ]
          },
        ]));
      }
    }));
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(
                child: PreviousDoctorVisits(
                    visitId: 10,
                    staffName: 'Staff B',
                    onOpen: (id) => opened = id)))));
    await tester.pumpAndSettle();
    expect(find.text('Could not load previous visits. Retry'), findsOneWidget);
    fail = false;
    await tester.tap(find.text('Could not load previous visits. Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Products: Product A'), findsNothing);
    expect(find.text('Discussed follow-up'), findsNothing);
    await tester.tap(find.text('29 Nov 2026'));
    expect(opened, 9);
    expect(tester.takeException(), isNull);
  });
}
