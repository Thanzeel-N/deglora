import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fieldwork_app/core/network/api_client.dart';
import 'package:fieldwork_app/core/theme/app_theme.dart';
import 'package:fieldwork_app/models/user_model.dart';
import 'package:fieldwork_app/providers/auth_provider.dart';
import 'package:fieldwork_app/screens/doctor/prescribing_screen.dart';
import 'package:fieldwork_app/screens/more/staff_handover_screen.dart';

class _StaffAuth extends AuthNotifier {
  @override
  AuthState build() => const AuthState(
      isLoading: false,
      isAuthenticated: true,
      user: UserModel(id: 2, username: 'new'));
}

class _OwnerAuth extends AuthNotifier {
  @override
  AuthState build() => const AuthState(
      isLoading: false,
      isAuthenticated: true,
      user: UserModel(id: 1, username: 'owner', role: 'owner'));
}

void main() {
  for (final size in [const Size(360, 800), const Size(1200, 900)]) {
    testWidgets(
        'prescribing report fits ${size.width}px with filters and print',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
          MaterialApp(theme: AppTheme.light, home: const PrescribingScreen()));
      await tester.pumpAndSettle();
      expect(find.text('All doctors'), findsNothing);
      await tester.tap(find.byTooltip('Filters'));
      await tester.pumpAndSettle();
      expect(find.text('All doctors'), findsOneWidget);
      expect(find.text('All products'), findsOneWidget);
      expect(find.text('Print / Save PDF'), findsOneWidget);
      final doctor = tester.getRect(find.text('All doctors'));
      final product = tester.getRect(find.text('All products'));
      if (size.width < 600) {
        expect(product.top, greaterThan(doctor.bottom));
      } else {
        expect(product.left, greaterThan(doctor.right));
      }
      expect(tester.takeException(), isNull);
    });
  }
  late List<RequestOptions> requests;
  late bool denyHistory;
  setUp(() {
    requests = [];
    denyHistory = false;
    ApiClient.instance.interceptors.clear();
    ApiClient.instance.interceptors
        .add(InterceptorsWrapper(onRequest: (options, handler) {
      requests.add(options);
      dynamic data;
      if (options.path.endsWith('/history/')) {
        if (denyHistory) {
          handler.reject(DioException(
              requestOptions: options,
              response: Response(requestOptions: options, statusCode: 404)));
          return;
        }
        data = {
          'count': 1,
          'next': null,
          'results': [
            {
              'id': 1,
              'name': 'Inherited doctor',
              'hospital': 'Hospital',
              'specialization': 'General',
              'is_active': true,
              'preferred_products': ['Product']
            }
          ]
        };
      } else if (options.path == '/staff-handovers/staff_options/') {
        data = [
          {'id': 2, 'name': 'New staff', 'is_active': true},
          {'id': 3, 'name': 'Former staff', 'is_active': false},
        ];
      } else if (options.path == '/staff-handovers/') {
        data = {
          'count': 1,
          'next': null,
          'results': [
            {
              'id': 7,
              'source_name': 'Previous',
              'recipient_name': 'New',
              'granted_by_name': 'Owner',
              'revoked_at': null
            }
          ]
        };
      } else if (options.path == '/products/') {
        data = {
          'count': 1,
          'next': null,
          'results': [
            {'id': 9, 'name': 'Chosen product'}
          ]
        };
      } else if (options.path == '/doctors/') {
        data = {
          'count': 1,
          'next': null,
          'results': [
            {'id': 5, 'name': 'Chosen doctor', 'hospital_name': 'Hospital'}
          ]
        };
      } else {
        data = {
          'count': 1,
          'next': null,
          'results': [
            {
              'id': 3,
              'doctor_name': 'Doctor',
              'hospital_name': 'Hospital',
              'product_name': 'Product',
              'reported_on': '2026-10-01',
              'is_active': true,
              'staff_name': 'Staff',
              'notes': ''
            }
          ]
        };
      }
      handler.resolve(Response(requestOptions: options, data: data));
    }));
  });

  testWidgets('staff setup fixes recipient and grants former staff history',
      (tester) async {
    await tester.pumpWidget(ProviderScope(
        overrides: [authProvider.overrideWith(_OwnerAuth.new)],
        child: const MaterialApp(home: StaffHandoverScreen(recipientId: 2))));
    await tester.pumpAndSettle();
    expect(requests.first.queryParameters['recipient'], 2);
    await tester.tap(find.text('Grant access'));
    await tester.pumpAndSettle();
    final dropdowns = tester
        .widgetList<DropdownButtonFormField<int>>(
            find.byType(DropdownButtonFormField<int>))
        .toList();
    expect(dropdowns.last.onChanged, isNull);
    await tester.tap(find.byType(DropdownButtonFormField<int>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Former staff (inactive)').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Grant access'));
    await tester.pumpAndSettle();
    expect(requests.singleWhere((r) => r.method == 'POST').data,
        {'source': 3, 'recipient': 2});
  });

  testWidgets('inactive recipient cannot open a grant form', (tester) async {
    await tester.pumpWidget(ProviderScope(
        overrides: [authProvider.overrideWith(_OwnerAuth.new)],
        child: const MaterialApp(home: StaffHandoverScreen(recipientId: 3))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Grant access'));
    await tester.pumpAndSettle();
    expect(find.textContaining('must be active'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(requests.where((r) => r.method == 'POST'), isEmpty);
  });

  testWidgets(
      'prescribing report combines doctor and product filters and clears them',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(home: PrescribingScreen()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Filters'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('All doctors'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Chosen doctor'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('All products'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Chosen product'));
    await tester.pumpAndSettle();
    final filtered =
        requests.lastWhere((r) => r.path == '/doctor-prescribing/');
    expect(filtered.queryParameters, {'page': 1, 'doctor': 5, 'product': 9});
    await tester.tap(find.text('Clear filters'));
    await tester.pumpAndSettle();
    expect(requests.last.queryParameters, {'page': 1});
  });

  testWidgets('doctor prescribing page uses doctor scope and exposes add',
      (tester) async {
    await tester
        .pumpWidget(const MaterialApp(home: PrescribingScreen(doctorId: 5)));
    await tester.pumpAndSettle();
    expect(requests.single.queryParameters['doctor'], 5);
    expect(find.text('Add prescribing'), findsOneWidget);
    expect(find.text('All doctors'), findsNothing);
  });

  testWidgets(
      'recipient has no grant or revoke controls and opens read-only history',
      (tester) async {
    await tester.pumpWidget(ProviderScope(
        overrides: [authProvider.overrideWith(_StaffAuth.new)],
        child: const MaterialApp(home: StaffHandoverScreen())));
    await tester.pumpAndSettle();
    expect(find.text('Grant access'), findsNothing);
    expect(find.byTooltip('Revoke access'), findsNothing);
    await tester.tap(find.text('Previous → New'));
    await tester.pumpAndSettle();
    expect(find.text('Inherited doctor'), findsOneWidget);
    expect(find.text('Previous · Read-only'), findsOneWidget);
    expect(find.byIcon(Icons.edit_outlined), findsNothing);
  });

  testWidgets('denied history refresh clears previously visible records',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
        home: SharedFieldHistoryScreen(grantId: 7, sourceName: 'Previous')));
    await tester.pumpAndSettle();
    expect(find.text('Inherited doctor'), findsOneWidget);
    denyHistory = true;
    final refresh =
        tester.widget<RefreshIndicator>(find.byType(RefreshIndicator));
    unawaited(refresh.onRefresh());
    await tester.pumpAndSettle();
    expect(find.text('Inherited doctor'), findsNothing);
    expect(find.textContaining('History unavailable'), findsOneWidget);
  });
}
