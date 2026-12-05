import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fieldwork_app/core/network/api_client.dart';
import 'package:fieldwork_app/models/user_model.dart';
import 'package:fieldwork_app/providers/auth_provider.dart';
import 'package:fieldwork_app/providers/connectivity_provider.dart';
import 'package:fieldwork_app/providers/punch_provider.dart';
import 'package:fieldwork_app/screens/doctor/doctor_detail_screen.dart';

class _StaffAuth extends AuthNotifier {
  @override
  AuthState build() => const AuthState(
      isLoading: false, isAuthenticated: true,
      user: UserModel(id: 2, username: 'staff'));
}

class _Punch extends PunchNotifier {
  @override
  PunchState build() => const PunchState(isInitialized: true);
}

void main() {
  late List<Map<String, dynamic>> preferred;
  late List<RequestOptions> requests;
  late bool failCatalog, failRemove, canEditProfile;
  late bool? canEditProducts;
  late Set<int> failAdd;
  late Completer<void>? saveGate;
  late List<Map<String, dynamic>> catalog;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    preferred = [{'id': 1, 'name': 'Existing product'}];
    catalog = [
      {'id': 1, 'name': 'Existing product'},
      {'id': 2, 'name': 'New product'},
      {'id': 3, 'name': 'Last page product'},
    ];
    requests = [];
    failCatalog = false;
    failRemove = false;
    canEditProfile = false;
    canEditProducts = true;
    failAdd = {};
    saveGate = null;
    ApiClient.instance.interceptors.clear();
    ApiClient.instance.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) async {
      requests.add(options);
      void reject() => handler.reject(DioException(requestOptions: options));
      dynamic data;
      if (options.path == '/doctors/5/preferred_products/') {
        if (options.method == 'POST') {
          await saveGate?.future;
          final id = options.data['product_id'] as int;
          if (failAdd.contains(id)) { reject(); return; }
          preferred.add(catalog.firstWhere((p) => p['id'] == id));
        } else {
          if (failRemove) { reject(); return; }
          preferred.removeWhere((p) => p['id'] == options.data['product_id']);
        }
        data = {};
      } else if (options.path == '/doctors/5/') {
        data = {
          'id': 5, 'name': 'Doctor', 'can_edit': canEditProfile,
          if (canEditProducts != null) 'can_edit_products': canEditProducts,
          'is_active': true, 'preferred_products': List.of(preferred),
        };
      } else if (options.path == '/products/') {
        if (failCatalog) { reject(); return; }
        final page = options.queryParameters['page'] as int;
        data = {
          'next': page == 1 && catalog.isNotEmpty ? '/products/?page=2' : null,
          'results': page == 1 ? catalog.take(2).toList() : catalog.skip(2).toList(),
        };
      } else {
        fail('Unexpected request: ${options.method} ${options.path}');
      }
      handler.resolve(Response(requestOptions: options, data: data));
    }));
  });

  tearDown(() => ApiClient.instance.interceptors.clear());

  Future<void> showDoctor(WidgetTester tester) async {
    await tester.pumpWidget(ProviderScope(overrides: [
      authProvider.overrideWith(_StaffAuth.new),
      punchProvider.overrideWith(_Punch.new),
      isOnlineProvider.overrideWithValue(true),
    ], child: const MaterialApp(home: DoctorDetailScreen(id: 5))));
    await tester.pumpAndSettle();
  }

  for (final shared in [false, true]) {
    testWidgets('staff adds and removes products on ${shared ? 'shared' : 'own'} doctor', (tester) async {
      canEditProfile = !shared;
      await showDoctor(tester);
      if (shared) expect(find.byIcon(Icons.edit_outlined), findsNothing);
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(CheckboxListTile, 'Existing product'), findsNothing);
      await tester.tap(find.text('Last page product'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add 1 product'));
      await tester.pumpAndSettle();
      expect(find.text('Last page product'), findsOneWidget);
      expect(preferred.map((p) => p['id']), contains(3));
      await tester.tap(find.byTooltip('Remove product').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(find.text('Last page product'), findsNothing);
      expect(preferred.map((p) => p['id']), isNot(contains(3)));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('legacy API permits product edits and explicit denial hides controls', (tester) async {
    canEditProducts = null;
    await showDoctor(tester);
    expect(find.text('Add'), findsOneWidget);
    expect(find.byTooltip('Remove product'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    canEditProducts = false;
    await showDoctor(tester);
    expect(find.text('Add'), findsNothing);
    expect(find.byTooltip('Remove product'), findsNothing);
  });

  testWidgets('catalog failure can retry and empty catalog stops loading', (tester) async {
    failCatalog = true;
    await showDoctor(tester);
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(find.text('Could not load products. Please try again.'), findsOneWidget);
    failCatalog = false;
    catalog = [];
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('No products available'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('partial save retains failures and prevents duplicate submission', (tester) async {
    failAdd = {3};
    saveGate = Completer<void>();
    await showDoctor(tester);
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New product'));
    await tester.tap(find.text('Last page product'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add 2 products'));
    await tester.pump();
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
    saveGate!.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('could not be added'), findsOneWidget);
    expect(tester.widget<CheckboxListTile>(find.widgetWithText(CheckboxListTile, 'Last page product')).value, isTrue);
    expect(find.widgetWithText(CheckboxListTile, 'New product'), findsNothing);
    failAdd.clear();
    await tester.tap(find.text('Add 1 product'));
    await tester.pumpAndSettle();
    expect(preferred.map((p) => p['id']), [1, 2, 3]);
    expect(requests.where((r) => r.method == 'POST' && r.data['product_id'] == 2).length, 1);
    expect(find.byType(BottomSheet), findsNothing);
  });

  testWidgets('failed removal keeps the product and shows an error', (tester) async {
    failRemove = true;
    await showDoctor(tester);
    await tester.tap(find.byTooltip('Remove product'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(find.text('Existing product'), findsOneWidget);
    expect(find.text('Failed to remove product'), findsOneWidget);
    expect(preferred, hasLength(1));
  });

  for (final size in [const Size(375, 812), const Size(812, 375)]) {
    testWidgets('product picker fits ${size.width}px with the keyboard open', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      await showDoctor(tester);
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();
      tester.view.viewInsets = FakeViewPadding(bottom: size.height > 500 ? 260 : 100);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'New product');
      await tester.pumpAndSettle();
      expect(find.widgetWithText(CheckboxListTile, 'New product'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
