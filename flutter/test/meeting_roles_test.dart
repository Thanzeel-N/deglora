import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fieldwork_app/core/network/api_client.dart';
import 'package:fieldwork_app/screens/visit/visit_edit_screen.dart';

void main() {
  testWidgets('visit offers only RM and ABM and saves the selected roles',
      (tester) async {
    FormData? submitted;
    ApiClient.instance.interceptors.clear();
    addTearDown(() => ApiClient.instance.interceptors.clear());
    ApiClient.instance.interceptors
        .add(InterceptorsWrapper(onRequest: (options, handler) {
      if (options.method == 'PATCH') submitted = options.data as FormData;
      handler.resolve(Response(
          requestOptions: options,
          data: options.path == '/doctors/5/'
              ? {'id': 5, 'name': 'Doctor'}
              : []));
    }));
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
      builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) =>
                    const VisitEditScreen(visit: {'id': 7, 'doctor': 5}),
              )),
          child: const Text('Edit')),
    ))));
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    expect(find.text('RM'), findsOneWidget);
    expect(find.text('ABM'), findsOneWidget);
    for (final label in [
      'Supervisor',
      'Owner',
      'Manager',
      'Doctor',
      'Pharmacist',
      'Other'
    ]) {
      expect(find.text(label), findsNothing);
    }
    await tester.tap(find.text('RM'));
    await tester.tap(find.text('ABM'));
    await tester.pump();
    await tester.tap(find.text('RM'));
    await tester.pump();
    await tester.tap(find.byIcon(Icons.check));
    await tester.pumpAndSettle();
    expect(
        jsonDecode(submitted!.fields
            .firstWhere((field) => field.key == 'meeting_done_with')
            .value),
        ['ABM']);
    expect(tester.takeException(), isNull);
  });
}
