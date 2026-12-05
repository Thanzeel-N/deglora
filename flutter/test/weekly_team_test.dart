import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fieldwork_app/core/network/api_client.dart';
import 'package:fieldwork_app/models/user_model.dart';
import 'package:fieldwork_app/providers/auth_provider.dart';
import 'package:fieldwork_app/screens/sample/sample_requests_screen.dart';
import 'package:fieldwork_app/screens/supervisor/supervisor_dashboard_screen.dart';

class StaffAuth extends AuthNotifier {
  @override
  AuthState build() => const AuthState(
      isLoading: false,
      isAuthenticated: true,
      user: UserModel(id: 2, username: 'staff'));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  var weeklyItems = <dynamic>[];
  var submitted = false;
  setUp(() {
    weeklyItems = [];
    submitted = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('dexterous.com/flutter/local_notifications'), (_) async => null);
    ApiClient.instance.interceptors.clear();
    ApiClient.instance.interceptors
        .add(InterceptorsWrapper(onRequest: (options, handler) {
      dynamic data = <dynamic>[];
      if (options.path == '/supervisor-dashboard/')
        data = {'staff_count': 14, 'staff': []};
      if (options.path == '/staff/') data = {'results': []};
      if (options.path.endsWith('/summary/')) data = <String, dynamic>{};
      if (options.path.endsWith('/weekly-draft/'))
        data = {
          'sample_request_day': 'Monday',
          'submitted_this_period': submitted,
          'items': weeklyItems,
        };
      if (options.path.endsWith('/batch-owner-request/')) {
        expect(options.data['items'][0]['quantity_requested'], 3);
        submitted = true;
        handler.reject(DioException(requestOptions: options,
            response: Response(requestOptions: options, statusCode: 409),
            type: DioExceptionType.badResponse));
        return;
      }
      handler.resolve(Response(requestOptions: options, data: data));
    }));
  });
  tearDown(() => ApiClient.instance.interceptors.clear());

  testWidgets('server overdue state keeps weekly review available',
      (tester) async {
    await tester.pumpWidget(ProviderScope(
        overrides: [authProvider.overrideWith(StaffAuth.new)],
        child: const MaterialApp(home: SampleRequestsScreen())));
    await tester.pumpAndSettle();
    expect(find.text('Review & Submit to Owner'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('review uses net demand and recovers already-submitted retry', (tester) async {
    tester.view.physicalSize = const Size(900, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    weeklyItems = [{'product_id': 1, 'product_name': 'Sample',
      'total_requested': 8, 'current_stock': 2, 'pending_quantity': 3,
      'quantity_requested': 3}];
    await tester.pumpWidget(ProviderScope(
        overrides: [authProvider.overrideWith(StaffAuth.new)],
        child: const MaterialApp(home: SampleRequestsScreen())));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Review & Submit to Owner'));
    await tester.pumpAndSettle();
    expect(find.text('Already requested: 3'), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField).last).controller!.text, '3');
    await tester.tap(find.text('Confirm & Send Request'));
    await tester.pumpAndSettle();
    expect(find.text('Review Weekly Requisition'), findsNothing);
    expect(find.text('Review & Submit to Owner'), findsNothing);
    expect(find.text('This week’s request was already submitted.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final scale in [1.0, 1.8]) {
    testWidgets('team cards fit 375px at text scale $scale', (tester) async {
      tester.view.physicalSize = const Size(375, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(ProviderScope(
          overrides: [authProvider.overrideWith(StaffAuth.new)],
          child: MaterialApp(
              builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!),
              home: const SupervisorDashboardScreen())));
      await tester.pumpAndSettle();
      expect(find.text('Total Staff'), findsOneWidget);
      expect(find.text('Visits Today'), findsOneWidget);
      if (scale == 1) {
        expect(tester.getTopLeft(find.text('Total Staff')).dy,
            tester.getTopLeft(find.text('Visits Today')).dy);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
