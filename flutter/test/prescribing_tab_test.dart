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
import 'package:fieldwork_app/screens/doctor/prescribing_screen.dart';

class _Auth extends AuthNotifier {
  @override
  AuthState build() => const AuthState(
      isLoading: false,
      isAuthenticated: true,
      user: UserModel(id: 2, username: 'staff'));
}

class _Punch extends PunchNotifier {
  @override
  PunchState build() => const PunchState(isInitialized: true);
}

void main() {
  late List<Map<String, dynamic>> rows;
  late List<RequestOptions> requests;
  late bool failRemove;
  late bool failSave;
  late bool sharedDoctor;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    rows = [];
    requests = [];
    failRemove = false;
    failSave = false;
    sharedDoctor = false;
    ApiClient.instance.interceptors.clear();
    ApiClient.instance.interceptors
        .add(InterceptorsWrapper(onRequest: (options, handler) {
      requests.add(options);
      dynamic data;
      if (options.method == 'DELETE') {
        if (failRemove) {
          handler.reject(DioException(
              requestOptions: options,
              response: Response(
                  requestOptions: options,
                  statusCode: 403,
                  data: {'detail': 'Read-only'})));
          return;
        }
        rows = [];
        data = null;
      } else if (options.path == '/doctor-prescribing/') {
        if (options.method == 'POST') {
          if (failSave) {
            handler.reject(DioException(
                requestOptions: options,
                response: Response(
                    requestOptions: options,
                    statusCode: 404,
                    data: '<!DOCTYPE html><title>Page not found</title>')));
            return;
          }
          rows.add({
            'id': 3,
            'doctor': 5,
            'doctor_name': 'Doctor',
            'product_name': 'Selected product',
            'hospital_name': 'Hospital',
            'staff_name': 'Staff',
            'can_edit': true,
            ...options.data
          });
        }
        data = {'count': rows.length, 'next': null, 'results': rows};
      } else if (options.path == '/doctors/5/') {
        data = {
          'id': 5,
          'can_edit': !sharedDoctor,
          'name': 'Doctor',
          'specialization': 'General',
          'is_active': true,
          'preferred_products': []
        };
      } else {
        data = {
          'count': 1,
          'next': null,
          'results': [
            {'id': 9, 'name': 'Selected product'}
          ]
        };
      }
      handler.resolve(Response(requestOptions: options, data: data));
    }));
  });

  Future<void> showEmbedded(WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: PrescribingScreen(doctorId: 5, embedded: true))));
    await tester.pumpAndSettle();
  }

  testWidgets('failed HTML save keeps notes and can be retried',
      (tester) async {
    failSave = true;
    await showEmbedded(tester);
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Selected product'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Keep these notes');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Keep these notes'), findsOneWidget);
    expect(find.textContaining('update the backend'), findsOneWidget);
    expect(find.textContaining('<!DOCTYPE'), findsNothing);
    failSave = false;
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(rows.single['notes'], 'Keep these notes');
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('inherited doctor allows products while keeping profile read-only',
      (tester) async {
    sharedDoctor = true;
    await tester.pumpWidget(ProviderScope(overrides: [
      authProvider.overrideWith(_Auth.new),
      punchProvider.overrideWith(_Punch.new),
      isOnlineProvider.overrideWithValue(true),
    ], child: const MaterialApp(home: DoctorDetailScreen(id: 5))));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.edit_outlined), findsNothing);
    expect(find.byTooltip('Deactivate Doctor'), findsNothing);
    expect(find.text('Add'), findsOneWidget);
    await tester.tap(find.text('Prescribing'));
    await tester.pumpAndSettle();
    expect(find.text('Add'), findsOneWidget);
  });

  testWidgets(
      'doctor page shows all four tabs on a narrow phone and embeds prescribing',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(ProviderScope(overrides: [
      authProvider.overrideWith(_Auth.new),
      punchProvider.overrideWith(_Punch.new),
      isOnlineProvider.overrideWithValue(true),
    ], child: const MaterialApp(home: DoctorDetailScreen(id: 5))));
    await tester.pumpAndSettle();
    for (final name in ['Products', 'Visit Log', 'Sample', 'Prescribing']) {
      expect(find.text(name), findsOneWidget);
    }
    await tester.tap(find.text('Prescribing'));
    await tester.pumpAndSettle();
    expect(find.text('Prescribed products'), findsOneWidget);
    expect(find.text('Add'), findsOneWidget);
    expect(find.text('All products'), findsNothing);
    expect(find.byType(AppBar), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'embedded tab adds a product and removes it only after confirmation',
      (tester) async {
    await showEmbedded(tester);
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Selected product'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(rows.single['doctor'], 5);
    expect(rows.single['product'], 9);
    expect(find.byTooltip('Remove prescribed product'), findsOneWidget);
    await tester.tap(find.byTooltip('Remove prescribed product'));
    await tester.pumpAndSettle();
    expect(requests.where((r) => r.method == 'DELETE'), isEmpty);
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Remove')));
    await tester.pumpAndSettle();
    expect(requests.where((r) => r.method == 'DELETE').single.path,
        '/doctor-prescribing/3/');
    expect(find.text('No prescribed products added'), findsOneWidget);
  });

  testWidgets('failed removal keeps the product visible', (tester) async {
    rows.add({
      'id': 3,
      'doctor_name': 'Doctor',
      'product_name': 'Product',
      'hospital_name': 'Hospital',
      'staff_name': 'Staff',
      'can_edit': true,
      'is_active': true,
      'reported_on': '2026-10-01',
      'notes': ''
    });
    failRemove = true;
    await showEmbedded(tester);
    await tester.tap(find.byTooltip('Remove prescribed product'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Remove')));
    await tester.pumpAndSettle();
    expect(find.text('Product'), findsOneWidget);
    expect(find.textContaining('Could not remove product'), findsOneWidget);
  });

  testWidgets('read-only prescribing rows have no edit or remove controls',
      (tester) async {
    rows.add({
      'id': 3,
      'doctor_name': 'Doctor',
      'product_name': 'Product',
      'hospital_name': 'Hospital',
      'staff_name': 'Manager',
      'can_edit': false,
      'is_active': true,
      'reported_on': '2026-10-01',
      'notes': ''
    });
    await showEmbedded(tester);
    expect(find.byTooltip('Remove prescribed product'), findsNothing);
    expect(find.byTooltip('Edit prescribing'), findsNothing);
  });
}
