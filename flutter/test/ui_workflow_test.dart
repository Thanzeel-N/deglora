import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fieldwork_app/core/network/api_client.dart';
import 'package:fieldwork_app/core/theme/app_theme.dart';
import 'package:fieldwork_app/models/user_model.dart';
import 'package:fieldwork_app/navigation/app_router.dart';
import 'package:fieldwork_app/providers/auth_provider.dart';
import 'package:fieldwork_app/screens/expense/expense_list_screen.dart';
import 'package:fieldwork_app/screens/attendance/attendance_screen.dart';
import 'package:fieldwork_app/screens/dashboard/dashboard_screen.dart';
import 'package:fieldwork_app/widgets/month_navigator.dart';
import 'package:fieldwork_app/widgets/quantity_input.dart';
import 'package:fieldwork_app/widgets/web_sidebar.dart';

class _OwnerAuth extends AuthNotifier {
  @override
  AuthState build() => AuthState(
        isLoading: false,
        isAuthenticated: true,
        user:
            UserModel.fromJson({'id': 1, 'username': 'owner', 'role': 'owner'}),
      );
}

class _StaffAuth extends AuthNotifier {
  @override
  AuthState build() => const AuthState(
        isLoading: false,
        isAuthenticated: true,
        user: UserModel(id: 2, username: 'staff'),
      );
}

Map<String, dynamic> _claim(int id, String date) => {
      'id': id,
      'date': date,
      'status': 'pending',
      'total_amount': '100.00',
      'staff_name': 'Staff $id',
      'items': [],
    };

void main() {
  late List<RequestOptions> requests;
  late List<Map<String, dynamic>> claims;
  late bool failList;
  late Future<void> Function(RequestOptions)? beforeAction;

  setUp(() {
    requests = [];
    claims = [_claim(1, '2025-01-01'), _claim(2, '2026-10-20')];
    failList = false;
    beforeAction = null;
    // Resolve all requests locally; no production network traffic in these tests.
    ApiClient.instance.interceptors.clear();
    ApiClient.instance.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          requests.add(options);
          if (options.path == '/expense-claims/') {
            if (failList) {
              handler.reject(DioException(requestOptions: options));
            } else {
              handler.resolve(
                Response(
                  requestOptions: options,
                  data:
                      claims.map((c) => Map<String, dynamic>.from(c)).toList(),
                ),
              );
            }
          } else if (options.path.endsWith('/action/')) {
            try {
              await beforeAction?.call(options);
              final id = int.parse(options.path.split('/')[2]);
              claims.removeWhere((c) => c['id'] == id);
              handler.resolve(Response(requestOptions: options, data: {}));
            } catch (_) {
              handler.reject(DioException(requestOptions: options));
            }
          } else {
            handler.resolve(
              Response(
                requestOptions: options,
                data: options.path == '/expense-summary/'
                    ? {'approved': '0', 'pending': '200', 'rejected': '0'}
                    : [],
              ),
            );
          }
        },
      ),
    );
  });

  Future<void> showExpenses(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [authProvider.overrideWith(_OwnerAuth.new)],
        child: MaterialApp(
          theme: AppTheme.light,
          home: const ExpenseListScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    if (find.byTooltip('Filters').evaluate().isNotEmpty) {
      await tester.tap(find.byTooltip('Filters'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('All pending'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Apply Filters'));
      await tester.pumpAndSettle();
    }
  }

  testWidgets(
    'claim tap opens item descriptions and claim notes without approving',
    (tester) async {
      claims = [
        {
          ..._claim(1, '2026-10-20'),
          'remarks': 'Clinic travel note',
          'items': [
            {
              'category_name': 'Travel',
              'description': 'Bus to clinic',
              'quantity': '2',
              'calculated_amount': '100.00',
            },
          ],
        },
      ];
      await showExpenses(tester);
      await tester.tap(find.text('Travel'));
      await tester.pumpAndSettle();
      expect(find.text('Claim #1'), findsOneWidget);
      expect(find.text('Clinic travel note'), findsOneWidget);
      expect(find.text('Bus to clinic'), findsOneWidget);
      expect(requests.where((r) => r.path.endsWith('/action/')), isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('pending queue spans months and history uses month filters', (
    tester,
  ) async {
    await showExpenses(tester);
    final pending = requests.lastWhere((r) => r.path == '/expense-claims/');
    expect(pending.queryParameters, {'status': 'pending'});
    expect(find.textContaining('2 pending across all months'), findsOneWidget);
    await tester.tap(find.byTooltip('Filters'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('All expenses'));
    await tester.pumpAndSettle();
    expect(find.byType(MonthNavigator), findsOneWidget);
    await tester.tap(find.text('All dates'));
    await tester.pumpAndSettle();
    expect(find.byType(MonthNavigator), findsNothing);
    await tester.tap(find.text('Apply Filters'));
    await tester.pumpAndSettle();
    expect(
      requests.lastWhere((r) => r.path == '/expense-claims/').queryParameters,
      isEmpty,
    );
    await tester.tap(find.byTooltip('Filters'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Month'));
    await tester.pumpAndSettle();
    expect(find.byType(MonthNavigator), findsOneWidget);
    await tester.tap(find.text('Apply Filters'));
    await tester.pumpAndSettle();
    final history = requests.lastWhere((r) => r.path == '/expense-claims/');
    expect(history.queryParameters['month'], DateTime.now().month);
    expect(history.queryParameters['year'], DateTime.now().year);
    expect(history.queryParameters.containsKey('status'), isFalse);
  });

  testWidgets('expense modal filters by date range, category, status, and staff',
      (tester) async {
    claims = [
      {
        ..._claim(1, '2026-12-03'),
        'staff': 10,
        'staff_name': 'Riya Shah',
        'status': 'pending',
        'items': [
          {'category': 5, 'category_name': 'Travel'}
        ],
      },
      {
        ..._claim(2, '2026-12-04'),
        'staff': 11,
        'staff_name': 'Arjun Mehta',
        'status': 'approved',
        'items': [
          {'category': 6, 'category_name': 'Lodging'}
        ],
      },
    ];
    await showExpenses(tester);
    await tester.tap(find.byTooltip('Filters'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('All expenses'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Date range'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Today'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.text('All categories'), 200,
        scrollable: find.byType(Scrollable).last);
    await tester.tap(find.text('All categories'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Travel').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('All staff'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Riya Shah').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Pending').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply Filters'));
    await tester.pumpAndSettle();

    final req = requests.lastWhere((r) => r.path == '/expense-claims/');
    expect(req.queryParameters['category_id'], 5);
    expect(req.queryParameters['staff_id'], 10);
    expect(req.queryParameters.containsKey('date'), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed first load shows retry instead of a false empty state', (
    tester,
  ) async {
    failList = true;
    await showExpenses(tester);
    expect(find.textContaining('Couldn’t load expenses'), findsOneWidget);
    expect(find.text('No pending expenses'), findsNothing);
    failList = false;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Staff 1'), findsOneWidget);
    expect(find.text('Staff 2'), findsOneWidget);
  });

  testWidgets('refresh failure preserves visible claims', (tester) async {
    await showExpenses(tester);
    failList = true;
    final refresh = tester.state<RefreshIndicatorState>(
      find.byType(RefreshIndicator),
    );
    unawaited(refresh.show());
    await tester.pumpAndSettle();
    expect(find.textContaining('Couldn’t load expenses'), findsOneWidget);
    expect(find.text('Staff 1'), findsOneWidget);
    expect(find.text('Staff 2'), findsOneWidget);
  });

  testWidgets('approval disables repeat requests until it completes', (
    tester,
  ) async {
    final gate = Completer<void>();
    beforeAction = (_) => gate.future;
    await showExpenses(tester);
    final approve = find.text('Approve').first;
    await tester.ensureVisible(approve);
    await tester.tap(approve);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Approving…'), findsOneWidget);
    await tester.tap(find.text('Approve').first);
    await tester.pump(const Duration(milliseconds: 100));
    expect(requests.where((r) => r.path.endsWith('/action/')).length, 1);
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('1 pending across all months'), findsOneWidget);
    expect(find.text('Approving…'), findsNothing);
  });

  testWidgets('bulk approval reports partial failures and retains selection', (
    tester,
  ) async {
    beforeAction = (options) async {
      if (options.path.contains('/1/')) throw StateError('Simulated failure');
    };
    await showExpenses(tester);
    await tester.tap(find.text('Select all visible pending'));
    await tester.pump();
    expect(find.textContaining('2 selected •'), findsOneWidget);
    await tester.tap(find.widgetWithText(ElevatedButton, 'Approve'));
    await tester.pumpAndSettle();
    expect(find.text('Approve 2 claims?'), findsOneWidget);
    expect(find.textContaining('Selected total:'), findsOneWidget);
    await tester.tap(find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(FilledButton, 'Approve')));
    await tester.pumpAndSettle();
    expect(find.textContaining('1 claims failed.'), findsOneWidget);
    expect(find.textContaining('1 pending across all months'), findsOneWidget);
    expect(find.textContaining('1 selected •'), findsOneWidget);
    expect(requests.where((r) => r.path.endsWith('/action/')).length, 2);
  });

  testWidgets('month picker jumps directly to a different month and year', (
    tester,
  ) async {
    DateTime? result;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: MonthNavigator(
            month: 10,
            year: 2026,
            onChanged: (value) => result = value,
          ),
        ),
      ),
    );
    await tester.tap(find.text('October 2026'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<int>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('2025').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<int>).last);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('January'),
      -200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('January').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(result, DateTime(2025, 1));
    await tester.tap(find.text('This month'));
    expect(result!.month, DateTime.now().month);
    expect(result!.year, DateTime.now().year);
  });

  testWidgets(
    'quantity accepts direct entry and rejects empty or zero values',
    (tester) async {
      int? result = 1;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: QuantityInput(value: 1, onChanged: (value) => result = value),
          ),
        ),
      );
      await tester.enterText(find.byType(TextField), '250');
      await tester.pump();
      expect(result, 250);
      await tester.tap(find.byTooltip('Increase quantity'));
      await tester.pump();
      expect(result, 251);
      await tester.enterText(find.byType(TextField), '');
      await tester.pump();
      expect(result, isNull);
      expect(find.text('Enter 1 or more'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '0');
      await tester.pump();
      expect(result, isNull);
    },
  );

  testWidgets('leave submit reacts to reason after date selection', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [authProvider.overrideWith(_StaffAuth.new)],
        child: MaterialApp(
          theme: AppTheme.light,
          home: const AttendanceScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply Leave'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tap to select date'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Submit'))
          .onPressed,
      isNull,
    );
    await tester.enterText(find.byType(TextField), 'Family appointment');
    await tester.pump();
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Submit'))
          .onPressed,
      isNotNull,
    );
    await tester.enterText(find.byType(TextField), '  ');
    await tester.pump();
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Submit'))
          .onPressed,
      isNull,
    );
  });

  testWidgets('expenses and reports retain valid navigation with Profile tab', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final container = ProviderContainer(
      overrides: [authProvider.overrideWith(_OwnerAuth.new)],
    );
    addTearDown(container.dispose);
    final router = container.read(routerProvider);
    addTearDown(router.dispose);
    router.go('/expenses');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(theme: AppTheme.light, routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    var nav = tester.widget<NavigationBar>(find.byType(NavigationBar));
    expect(
      (nav.destinations[nav.selectedIndex] as NavigationDestination).label,
      'Home',
    );
    expect(find.text('Profile'), findsOneWidget);
    expect(find.text('Hospitals'), findsNothing);
    router.go('/reports');
    await tester.pumpAndSettle();
    expect(find.text('Staff handover'), findsNothing);
    expect(find.text('Doctor prescribing'), findsNothing);
    expect(find.byType(NavigationBar), findsOneWidget);
    nav = tester.widget<NavigationBar>(find.byType(NavigationBar));
    expect(
      (nav.destinations[nav.selectedIndex] as NavigationDestination).label,
      'Home',
    );
    router.go('/profile');
    await tester.pumpAndSettle();
    nav = tester.widget<NavigationBar>(find.byType(NavigationBar));
    expect(
      (nav.destinations[nav.selectedIndex] as NavigationDestination).label,
      'Profile',
    );
  });

  testWidgets('desktop dashboard omits duplicate drawer and keeps mobile drawer',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final container = ProviderContainer(
      overrides: [authProvider.overrideWith(_OwnerAuth.new)],
    );
    final router = container.read(routerProvider);
    try {
      router.go('/');
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(theme: AppTheme.light, routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(WebSidebar), findsOneWidget);
      final desktopDashboardScaffold = tester.widget<Scaffold>(
        find.descendant(
          of: find.byType(DashboardScreen),
          matching: find.byType(Scaffold),
        ),
      );
      expect(desktopDashboardScaffold.drawer, isNull);
      await tester.tap(
        find.descendant(
          of: find.byType(DashboardScreen),
          matching: find.byType(CircleAvatar),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Drawer), findsNothing);
      expect(router.routeInformationProvider.value.uri.path, '/profile');

      tester.view.physicalSize = const Size(420, 900);
      router.go('/');
      await tester.pumpAndSettle();
      expect(find.byType(WebSidebar), findsNothing);
      await tester.tap(
        find.descendant(
          of: find.byType(DashboardScreen),
          matching: find.byType(CircleAvatar),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Drawer), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox());
      router.dispose();
      container.dispose();
    }
  });
}
