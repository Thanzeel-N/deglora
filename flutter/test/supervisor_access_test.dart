import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fieldwork_app/core/network/api_client.dart';
import 'package:fieldwork_app/models/user_model.dart';
import 'package:fieldwork_app/providers/auth_provider.dart';
import 'package:fieldwork_app/screens/supervisor/supervisor_dashboard_screen.dart';
import 'package:fieldwork_app/screens/supervisor/supervisor_permissions_screen.dart';
import 'package:fieldwork_app/widgets/app_drawer.dart';
import 'package:fieldwork_app/widgets/web_sidebar.dart';

class _TestAuth extends AuthNotifier {
  final UserModel _user;
  _TestAuth(this._user);
  @override
  AuthState build() => AuthState(
        user: _user,
        isLoading: false,
        isAuthenticated: true,
      );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues(
        {'user_data': jsonEncode({'id': 2, 'role': 'owner'})});
    ApiClient.instance.interceptors.clear();
  });

  tearDown(() => ApiClient.instance.interceptors.clear());

  testWidgets(
      'Owner sees Permissions icon only for supervisors and saves changes',
      (tester) async {
    Map<String, dynamic>? savedPatch;
    ApiClient.instance.interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
      if (o.path == '/supervisor-dashboard/') {
        h.resolve(Response(requestOptions: o, statusCode: 200, data: {
          'staff_count': 2,
          'total_visits_today': 4,
          'active_now': 1,
          'pending_expenses': 0,
          'staff': [],
        }));
      } else if (o.path == '/staff/') {
        h.resolve(Response(requestOptions: o, statusCode: 200, data: {
          'results': [
            {
              'id': 3,
              'username': 'demo_supervisor',
              'first_name': 'Riya',
              'last_name': 'Shah',
              'role': 'supervisor',
              'is_supervisor': true,
              'is_active': true,
              'sup_can_view_salary': true,
              'sup_can_view_bank_account': false,
              'sup_can_view_attendance': true,
              'sup_can_view_expenses': true,
              'sup_can_edit_profile': false,
              'sup_can_view_samples': true,
              'sup_can_approve_samples': false,
            },
            {
              'id': 4,
              'username': 'demo_rep',
              'first_name': 'Arjun',
              'last_name': 'Mehta',
              'role': 'staff',
              'is_supervisor': false,
              'is_active': true,
            },
          ],
        }));
      } else if (o.path == '/staff/3/') {
        h.resolve(Response(requestOptions: o, statusCode: 200, data: {
          'id': 3,
          'first_name': 'Riya',
          'last_name': 'Shah',
          'sup_can_view_salary': true,
          'sup_can_view_bank_account': false,
          'sup_can_view_attendance': true,
          'sup_can_view_expenses': true,
          'sup_can_edit_profile': false,
          'sup_can_view_samples': true,
          'sup_can_approve_samples': false,
        }));
      } else if (o.path == '/staff/3/update/') {
        savedPatch = Map<String, dynamic>.from(o.data as Map);
        h.resolve(Response(requestOptions: o, statusCode: 200, data: savedPatch));
      } else {
        h.resolve(Response(requestOptions: o, statusCode: 200, data: const {}));
      }
    }));

    final router = GoRouter(
      initialLocation: '/supervisor',
      routes: [
        GoRoute(
          path: '/supervisor',
          builder: (_, __) => const SupervisorDashboardScreen(),
        ),
        GoRoute(
          path: '/supervisor-permissions',
          builder: (_, s) => SupervisorPermissionsScreen(
            staffId: int.parse(s.uri.queryParameters['staffId'] ?? '0'),
            staffName: s.uri.queryParameters['staffName'] ?? 'Supervisor',
          ),
        ),
      ],
    );

    const owner = UserModel(id: 2, username: 'demo_owner', role: 'owner');
    await tester.pumpWidget(ProviderScope(
      overrides: [authProvider.overrideWith(() => _TestAuth(owner))],
      child: MaterialApp.router(routerConfig: router),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Riya Shah'), findsOneWidget);
    expect(find.text('Arjun Mehta'), findsOneWidget);
    // Only the supervisor shows the settings/Permissions gear icon.
    expect(find.byTooltip('Permissions'), findsOneWidget);
    expect(find.byTooltip('Edit Staff'), findsNWidgets(2));

    await tester.tap(find.byTooltip('Permissions'));
    await tester.pumpAndSettle();

    expect(find.text('Riya Shah — Permissions'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Save Permissions'), 200);
    await tester.tap(find.text('Save Permissions'));
    await tester.pumpAndSettle();

    expect(savedPatch?['sup_can_approve_samples'], isFalse);
    expect(savedPatch?['sup_can_view_samples'], isTrue);
  });

  testWidgets('Navigation omits separate Supervisor Access screen entry',
      (tester) async {
    const owner = UserModel(id: 2, username: 'demo_owner', role: 'owner');
    final scaffoldKey = GlobalKey<ScaffoldState>();
    final router = GoRouter(
      initialLocation: '/supervisor',
      routes: [
        GoRoute(
          path: '/supervisor',
          builder: (_, __) => Scaffold(
            key: scaffoldKey,
            drawer: const AppDrawer(),
            body: const WebSidebar(currentPath: '/supervisor'),
          ),
        ),
        GoRoute(
          path: '/supervisor-access',
          redirect: (_, __) => '/supervisor',
        ),
      ],
    );

    await tester.pumpWidget(ProviderScope(
      overrides: [authProvider.overrideWith(() => _TestAuth(owner))],
      child: MaterialApp.router(routerConfig: router),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Supervisor Access'), findsNothing);
    scaffoldKey.currentState!.openDrawer();
    await tester.pumpAndSettle();
    expect(find.text('Supervisor Access'), findsNothing);

    router.go('/supervisor-access');
    await tester.pumpAndSettle();
    expect(router.routeInformationProvider.value.uri.path, '/supervisor');
  });

  testWidgets('SupervisorPermissionsScreen handles invalid staffId cleanly',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: SupervisorPermissionsScreen(staffId: 0, staffName: 'Supervisor'),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Select a supervisor first to manage permissions.'),
        findsOneWidget);
  });
}
