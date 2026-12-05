import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fieldwork_app/core/network/api_client.dart';
import 'package:fieldwork_app/widgets/previous_doctor_visits.dart';
import 'package:fieldwork_app/widgets/prescribing_record.dart';

void main() {
  testWidgets('previous dates use three columns and open the selected visit', (tester) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    ApiClient.instance.interceptors.clear();
    addTearDown(() => ApiClient.instance.interceptors.clear());
    ApiClient.instance.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      handler.resolve(Response(requestOptions: options, data: [
        for (var i = 1; i <= 5; i++) {'id': i, 'visit_time': '2026-11-0${i}T12:00:00Z'},
      ]));
    }));
    int? opened;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Padding(
      padding: const EdgeInsets.all(16), child: PreviousDoctorVisits(
        visitId: 20, staffName: 'Staff B', onOpen: (id) => opened = id)))));
    await tester.pumpAndSettle();
    final buttons = find.byType(OutlinedButton);
    expect(buttons, findsNWidgets(5));
    expect(tester.getTopLeft(buttons.at(0)).dy, tester.getTopLeft(buttons.at(2)).dy);
    expect(tester.getTopLeft(buttons.at(3)).dy, greaterThan(tester.getBottomLeft(buttons.at(0)).dy));
    await tester.tap(buttons.at(3));
    expect(opened, 4);
    expect(tester.takeException(), isNull);
  });

  testWidgets('prescribing wraps large text and keeps edit/remove actions', (tester) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var edited = false;
    var removed = false;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: MediaQuery(
      data: const MediaQueryData(textScaler: TextScaler.linear(2)),
      child: SingleChildScrollView(child: PrescribingRecord(record: const {
        'product_name': 'A product with a long descriptive name', 'is_active': true,
        'staff_name': 'Staff member with a long name', 'reported_on': '2026-12-01',
        'notes': 'Continue the current product and discuss follow-up.',
      }, onEdit: () => edited = true, onRemove: () => removed = true)),
    ))));
    await tester.ensureVisible(find.text('Edit'));
    await tester.tap(find.text('Edit'));
    await tester.ensureVisible(find.text('Remove'));
    await tester.tap(find.text('Remove'));
    expect(edited, isTrue);
    expect(removed, isTrue);
    expect(tester.takeException(), isNull);
  });
}
