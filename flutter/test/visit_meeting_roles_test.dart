import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fieldwork_app/core/network/api_client.dart';
import 'package:fieldwork_app/screens/visit/visit_detail_screen.dart';
import 'package:fieldwork_app/screens/visit/visit_edit_screen.dart';

void main() {
  setUp(() => ApiClient.instance.interceptors.clear());
  tearDown(() => ApiClient.instance.interceptors.clear());

  final cases = <dynamic, String?>{
    null: null,
    <String>[]: null,
    '[]': null,
    '': null,
    ['ABM']: 'ABM',
    '["ABM"]': 'ABM',
    ['RM']: 'RM',
    ['RM', 'ABM']: 'RM, ABM',
    ['Manager']: 'ABM',
    '["Manager"]': 'ABM',
    'Manager': 'ABM',
  };
  for (final entry in cases.entries) {
    testWidgets('visit details show only saved roles: ${entry.key}', (tester) async {
      ApiClient.instance.interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
        h.resolve(Response(requestOptions: o, statusCode: 200, data: {
          'id': 1, 'doctor': 2, 'doctor_name': 'Doctor',
          'meeting_done_with': entry.key,
        }));
      }));
      await tester.pumpWidget(const MaterialApp(home: VisitDetailScreen(id: 1)));
      await tester.pumpAndSettle();
      expect(find.text('Meeting Done With'),
          entry.value == null ? findsNothing : findsOneWidget);
      if (entry.value != null) expect(find.text(entry.value!), findsOneWidget);
      if (entry.value == 'ABM') expect(find.text('RM'), findsNothing);
    });
  }

  testWidgets('editing an encoded ABM selection allows clearing it', (tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    ApiClient.instance.interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
      h.resolve(Response(requestOptions: o, statusCode: 200,
          data: o.path == '/doctors/2/' ? {'id': 2, 'name': 'Doctor'} : []));
    }));
    await tester.pumpWidget(const MaterialApp(home: VisitEditScreen(visit: {
      'id': 1, 'doctor': 2, 'meeting_done_with': '["ABM"]',
    })));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check_box), findsOneWidget);
    await tester.ensureVisible(find.text('ABM'));
    await tester.tap(find.text('ABM'));
    await tester.pump();
    expect(find.byIcon(Icons.check_box), findsNothing);
  });

  testWidgets('joint visit names both participants and respects read-only history', (tester) async {
    ApiClient.instance.interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
      h.resolve(Response(requestOptions: o, statusCode: 200, data: {
        'id': 1, 'doctor': 2, 'doctor_name': 'Doctor', 'staff_name': 'Reporter',
        'meeting_done_with': ['ABM'], 'abm_supervisor': 3,
        'abm_supervisor_name': 'Manager', 'can_edit': false,
      }));
    }));
    await tester.pumpWidget(const MaterialApp(home: VisitDetailScreen(id: 1)));
    await tester.pumpAndSettle();
    expect(find.text('Joint visit: Reporter with Manager (ABM)'), findsOneWidget);
    expect(find.byIcon(Icons.edit), findsNothing);
  });
}
