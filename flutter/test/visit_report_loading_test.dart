import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fieldwork_app/core/network/api_client.dart';
import 'package:fieldwork_app/models/user_model.dart';
import 'package:fieldwork_app/providers/auth_provider.dart';
import 'package:fieldwork_app/screens/visit/staff_visit_report_screen.dart';
import 'package:fieldwork_app/services/fieldwork_store.dart';
import 'package:fieldwork_app/services/work_storage_contract.dart';

class _Auth extends AuthNotifier {
  @override
  AuthState build() => const AuthState(isLoading: false, isAuthenticated: true,
      user: UserModel(id: 1, username: 'staff'));
}

class _BrokenDraftStorage implements WorkStorage {
  final bool hangs;
  _BrokenDraftStorage(this.hangs);
  @override
  Future<List<Map<String, dynamic>>> list(int owner, String kind) async {
    if (hangs) return Completer<List<Map<String, dynamic>>>().future;
    throw StateError('Database unavailable');
  }
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({'user_data': jsonEncode({'id': 1})});
    ApiClient.instance.interceptors.clear();
  });
  tearDown(() => ApiClient.instance.interceptors.clear());

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(ProviderScope(overrides: [authProvider.overrideWith(_Auth.new)],
        child: const MaterialApp(home: StaffVisitReportScreen(staffId: 1))));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  for (final hangs in [false, true]) {
    testWidgets('online visits load when draft storage ${hangs ? 'hangs' : 'throws'}', (tester) async {
      FieldworkStore.storage = _BrokenDraftStorage(hangs);
      ApiClient.instance.interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
        h.resolve(Response(requestOptions: o, statusCode: 200, data: o.path == '/visits/'
            ? {'results': [{'id': 7, 'staff': 1, 'doctor': 2, 'doctor_name': 'Visible Doctor',
                'visit_time': DateTime.now().toIso8601String(), 'notes': 'Loaded online'}], 'next': null}
            : {'staff_breakdown': []}));
      }));
      await open(tester);
      expect(find.text('Visible Doctor'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.textContaining('Could not read saved drafts'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final roles in [<String>[], ['ABM'], ['RM', 'ABM']]) {
    testWidgets('report shows only selected meeting roles: $roles', (tester) async {
      FieldworkStore.storage = _BrokenDraftStorage(false);
      ApiClient.instance.interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
        h.resolve(Response(requestOptions: o, statusCode: 200, data: o.path == '/visits/'
            ? {'results': [{'id': 7, 'staff': 1, 'doctor': 2, 'doctor_name': 'Doctor',
                'visit_time': DateTime.now().toIso8601String(),
                'meeting_done_with': roles}], 'next': null}
            : {'staff_breakdown': []}));
      }));
      await open(tester);
      expect(find.textContaining('Meeting Done With:'),
          roles.isEmpty ? findsNothing : findsOneWidget);
      if (roles.isNotEmpty) {
        expect(find.text('Meeting Done With: ${roles.join(', ')}'), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('personal report retains joint visits entered by another staff member', (tester) async {
    FieldworkStore.storage = _BrokenDraftStorage(false);
    ApiClient.instance.interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
      if (o.path == '/visits/') expect(o.queryParameters['staff_id'], 1);
      h.resolve(Response(requestOptions: o, statusCode: 200, data: o.path == '/visits/'
          ? {'results': [{'id': 7, 'staff': 2, 'staff_name': 'Reporter',
              'doctor': 2, 'doctor_name': 'Joint Doctor',
              'visit_time': DateTime.now().toIso8601String(),
              'meeting_done_with': ['ABM'], 'abm_supervisor': 1,
              'abm_supervisor_name': 'Manager'}], 'next': null}
          : {'staff_breakdown': []}));
    }));
    await open(tester);
    expect(find.text('Joint Doctor'), findsOneWidget);
    expect(find.text('Joint visit: Reporter with Manager (ABM)'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('stalled server leaves spinner and Retry loads visits', (tester) async {
    FieldworkStore.storage = _BrokenDraftStorage(false);
    var stalled = true;
    ApiClient.instance.interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
      if (stalled && o.path == '/visits/') return;
      h.resolve(Response(requestOptions: o, statusCode: 200, data: o.path == '/visits/'
          ? {'results': [], 'next': null} : {'staff_breakdown': []}));
    }));
    await open(tester);
    await tester.pump(const Duration(seconds: 16));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('No visits in this period'), findsNothing);
    stalled = false;
    await tester.tap(find.text('Retry'));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
