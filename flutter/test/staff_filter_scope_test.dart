import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fieldwork_app/core/network/api_client.dart';
import 'package:fieldwork_app/models/user_model.dart';
import 'package:fieldwork_app/providers/auth_provider.dart';
import 'package:fieldwork_app/screens/doctor/doctor_detail_screen.dart';
import 'package:fieldwork_app/screens/expense/expense_list_screen.dart';
import 'package:fieldwork_app/screens/sample/sample_requests_screen.dart';

class _Owner extends AuthNotifier {
  @override
  AuthState build() => const AuthState(
    isLoading: false,
    isAuthenticated: true,
    user: UserModel(id: 1, username: 'owner', role: 'owner'),
  );
}

void main() {
  final calls = <RequestOptions>[];
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    calls.clear();
    ApiClient.instance.interceptors.clear();
    ApiClient.instance.interceptors.add(
      InterceptorsWrapper(
        onRequest: (o, h) {
          calls.add(o);
          dynamic data = [];
          if (o.path == '/doctors/7/')
            data = {'id': 7, 'name': 'Shared Doctor', 'preferred_products': []};
          if (o.path == '/doctor-prescribing/')
            data = {'results': [], 'count': 0, 'next': null};
          if (o.path == '/expense-summary/')
            data = {'approved': 0, 'pending': 0, 'rejected': 0};
          h.resolve(Response(requestOptions: o, data: data, statusCode: 200));
        },
      ),
    );
  });
  tearDown(() => ApiClient.instance.interceptors.clear());

  Widget app(Widget child) => ProviderScope(
    overrides: [authProvider.overrideWith(_Owner.new)],
    child: MaterialApp(home: child),
  );

  testWidgets(
    'sample status filters stay hidden until opened and retain selection',
    (tester) async {
      await tester.pumpWidget(app(const SampleRequestsScreen()));
      await tester.pumpAndSettle();
      expect(find.byType(ChoiceChip), findsNothing);
      await tester.tap(find.byTooltip('Filters'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, 'Approved'));
      await tester.pumpAndSettle();
      expect(
        calls
            .where(
              (c) =>
                  c.path == '/sample-requests/' &&
                  c.queryParameters['request_type'] == 'owner_request',
            )
            .last
            .queryParameters['status'],
        'approved',
      );
      await tester.tap(find.byTooltip('Hide filters'));
      await tester.pumpAndSettle();
      expect(find.byType(ChoiceChip), findsNothing);
      expect(find.text('Approved / All staff'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('pending expense checkboxes are always available to owner', (
    tester,
  ) async {
    ApiClient.instance.interceptors.clear();
    ApiClient.instance.interceptors.add(
      InterceptorsWrapper(
        onRequest: (o, h) {
          final dynamic data = o.path == '/expense-claims/'
              ? [
                  {
                    'id': 1,
                    'status': 'pending',
                    'date': '2026-12-01',
                    'total_amount': '100',
                    'staff_name': 'Employee',
                    'items': [],
                  },
                  {
                    'id': 2,
                    'status': 'approved',
                    'date': '2026-12-01',
                    'total_amount': '50',
                    'staff_name': 'Employee',
                    'items': [],
                  },
                ]
              : {'approved': 50, 'pending': 100, 'rejected': 0};
          h.resolve(Response(requestOptions: o, data: data, statusCode: 200));
        },
      ),
    );
    await tester.pumpWidget(app(const ExpenseListScreen()));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Print Report'), findsNothing);
    expect(find.byTooltip('Select Claims'), findsNothing);
    expect(find.byTooltip('Filters'), findsOneWidget);
    // Select-all plus the pending claim; approved claims have no checkbox.
    expect(find.byType(Checkbox), findsNWidgets(2));
    await tester.tap(find.byType(Checkbox).last);
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('selected staff follows doctor visits samples and prescribing', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(app(const DoctorDetailScreen(id: 7, staffId: 2)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Visit Log'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sample'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Prescribing'));
    await tester.pumpAndSettle();
    for (final path in [
      '/doctors/7/',
      '/visits/',
      '/sample-requests/',
      '/sample-inventory/all-given-logs/',
      '/doctor-prescribing/',
    ]) {
      expect(calls.where((c) => c.path == path), isNotEmpty, reason: path);
      expect(
        calls
            .where((c) => c.path == path)
            .every((c) => c.queryParameters['staff_id'] == 2),
        isTrue,
        reason: path,
      );
    }
    expect(find.text('Add'), findsNothing);
    await tester.pumpWidget(app(const DoctorDetailScreen(id: 7, staffId: 3)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Visit Log'));
    await tester.pumpAndSettle();
    expect(
      calls.lastWhere((c) => c.path == '/visits/').queryParameters['staff_id'],
      3,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'expenses open all expenses in current month and retain monthly default after scope switch',
    (tester) async {
      await tester.pumpWidget(app(const ExpenseListScreen()));
      await tester.pumpAndSettle();
      void expectMonthly() {
        final params = calls
            .lastWhere((c) => c.path == '/expense-claims/')
            .queryParameters;
        expect(params['month'], DateTime.now().month);
        expect(params['year'], DateTime.now().year);
        expect(params.containsKey('status'), isFalse);
      }

      expectMonthly();
      expect(find.byType(Switch), findsNothing);
      await tester.tap(find.byTooltip('Filters'));
      await tester.pumpAndSettle();
      expect(find.byType(Switch), findsNothing);
      await tester.tap(find.text('All pending'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Apply Filters'));
      await tester.pumpAndSettle();
      expect(
        calls.lastWhere((c) => c.path == '/expense-claims/').queryParameters,
        {'status': 'pending'},
      );
      await tester.tap(find.byTooltip('Filters'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('All expenses'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Apply Filters'));
      await tester.pumpAndSettle();
      expectMonthly();
    },
  );
}
