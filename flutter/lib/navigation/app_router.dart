import 'package:fieldwork_app/core/config/app_config.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../core/constants/app_colors.dart';
import '../providers/auth_provider.dart';
import '../screens/auth/login_screen.dart';
import '../screens/dashboard/dashboard_screen.dart';
import '../screens/doctor/doctor_list_screen.dart';
import '../screens/doctor/doctor_detail_screen.dart';
import '../screens/doctor/doctor_form_screen.dart';
import '../screens/doctor/overdue_doctors_screen.dart';
import '../screens/product/product_list_screen.dart';
import '../screens/product/product_detail_screen.dart';
import '../screens/product/product_form_screen.dart';
import '../screens/visit/visit_entry_screen.dart';
import '../screens/visit/visit_detail_screen.dart';
import '../screens/visit/staff_visit_report_screen.dart';
import '../screens/visit/schedule_visit_screen.dart';
import '../screens/visit/visit_edit_screen.dart';
import '../screens/timeline/timeline_screen.dart';
import '../screens/punch/punch_screen.dart';
import '../screens/punch/close_day_screen.dart';
import '../screens/supervisor/supervisor_dashboard_screen.dart';
import '../screens/supervisor/owner_timeline_screen.dart';
import '../screens/supervisor/supervisor_access_screen.dart';
import '../screens/supervisor/create_staff_screen.dart';
import '../screens/supervisor/owner_dashboard_screen.dart';
import '../screens/supervisor/supervisor_permissions_screen.dart';
import '../screens/map/staff_route_map_screen.dart';
import '../screens/map/live_map_screen.dart';
import '../screens/profile/staff_profile_screen.dart';
import '../screens/expense/expense_categories_screen.dart';
import '../screens/expense/expense_claim_screen.dart';
import '../screens/expense/expense_list_screen.dart';
import '../screens/attendance/attendance_screen.dart';
import '../screens/salary/salary_screen.dart';
import '../screens/sample/sample_requests_screen.dart';
import '../screens/reports/reports_screen.dart';
import '../screens/more/more_screen.dart';
import '../screens/more/staff_handover_screen.dart';
import '../screens/doctor/prescribing_screen.dart';

import '../widgets/web_sidebar.dart';

final routerProvider = Provider<GoRouter>((ref) {
  // Keep alive so the router (and its keys) are never disposed & recreated,
  // which would trigger the "!keyReservation.contains(key)" assertion.
  ref.keepAlive();

  final rootKey = GlobalKey<NavigatorState>(debugLabel: 'root');
  final shellKey = GlobalKey<NavigatorState>(debugLabel: 'shell');
  final authListenable = _AuthListenable(ref);
    final startedAt = DateTime.now();

  return GoRouter(
    navigatorKey: rootKey,
    refreshListenable: authListenable,
    redirect: (context, state) {
      final auth = ref.read(authProvider);
      final isLoading = auth.isLoading;
      final isAuthed = auth.isAuthenticated;
      final onLogin = state.matchedLocation == '/login';
            final onSplash = state.matchedLocation == '/splash';

            if (isLoading) {
                // Never allow an infinite splash loop if initialization gets stuck.
                final waited = DateTime.now().difference(startedAt);
                if (waited > const Duration(seconds: 8)) {
                    return isAuthed ? '/' : '/login';
                }
                return onSplash ? null : '/splash';
            }
      if (!isAuthed && !onLogin) return '/login';
      if (isAuthed && onLogin) return '/';
      return null;
    },
    routes: [
      GoRoute(
        path: '/splash',
        builder: (_, __) => const _SplashScreen(),
      ),
      GoRoute(
        path: '/login',
        builder: (_, __) => const LoginScreen(),
      ),

      // Shell with web sidebar / bottom-tab navigation
      ShellRoute(
        navigatorKey: shellKey,
        builder: (context, state, child) => MainShell(child: child),
        routes: [
          GoRoute(path: '/', builder: (_, __) => const DashboardScreen()),
          GoRoute(path: '/more', builder: (_, __) => const MoreScreen()),
          GoRoute(path: '/staff-handover', builder: (_, __) => const StaffHandoverScreen()),
          GoRoute(path: '/prescribing', builder: (_, s) => PrescribingScreen(doctorId: int.tryParse(s.uri.queryParameters['doctorId'] ?? ''))),
          GoRoute(
              path: '/attendance',
              builder: (_, s) => AttendanceScreen(
                  staffId: int.tryParse(s.uri.queryParameters['staffId'] ?? ''))),
          GoRoute(
              path: '/sample-requests',
              builder: (_, __) => const SampleRequestsScreen()),
          GoRoute(path: '/reports', builder: (_, __) => const ReportsScreen()),
          GoRoute(
              path: '/hospitals',
              redirect: (_, __) => '/doctors'),
          GoRoute(
              path: '/doctors',
              builder: (_, __) => const DoctorListScreen()),
          GoRoute(
              path: '/products',
              builder: (_, __) => const ProductListScreen()),
          GoRoute(
              path: '/supervisor',
              builder: (_, __) => const SupervisorDashboardScreen()),
          GoRoute(
              path: '/expenses',
              builder: (_, s) => ExpenseListScreen(
                  staffId:
                      int.tryParse(s.uri.queryParameters['staffId'] ?? ''))),
          GoRoute(
              path: '/salary',
              builder: (_, s) => SalaryScreen(
                  staffId:
                      int.tryParse(s.uri.queryParameters['staffId'] ?? ''))),
          GoRoute(
              path: '/expense-categories',
              builder: (_, __) => const ExpenseCategoriesScreen()),
          GoRoute(
              path: '/profile',
              builder: (_, s) => StaffProfileScreen(
                    staffId: int.tryParse(
                        s.uri.queryParameters['staffId'] ?? ''),
                  )),
        ],
      ),

      // Stack routes (full screen / detail modals)
      GoRoute(path: '/punch', builder: (_, __) => const PunchScreen()),
      GoRoute(
          path: '/visit-entry',
          builder: (_, s) => VisitEntryScreen(
              doctorId:
                  int.tryParse(s.uri.queryParameters['doctorId'] ?? ''))),
      GoRoute(
          path: '/overdue-doctors',
          builder: (_, __) => const OverdueDoctorsScreen()),
      GoRoute(path: '/live-map', builder: (_, __) => const LiveMapScreen()),
      GoRoute(
          path: '/owner-timeline',
          builder: (_, __) => const OwnerTimelineScreen()),
      GoRoute(
          path: '/owner-dashboard',
          builder: (_, __) => const OwnerDashboardScreen()),
      GoRoute(
          path: '/supervisor-access',
          builder: (_, __) => const SupervisorAccessScreen()),
      GoRoute(
          path: '/create-staff',
          builder: (_, s) => CreateStaffScreen(
              staffId:
                  int.tryParse(s.uri.queryParameters['staffId'] ?? ''))),

      // Stack routes (full screen / detail modals)
      GoRoute(
          path: '/product/:id',
          builder: (_, s) =>
              ProductDetailScreen(id: int.parse(s.pathParameters['id']!))),
      GoRoute(
          path: '/product-form',
          builder: (_, s) => ProductFormScreen(
              id: int.tryParse(s.uri.queryParameters['id'] ?? ''))),
      GoRoute(
          path: '/hospital/:id',
          redirect: (_, __) => '/doctors'),
      GoRoute(
          path: '/hospital-form',
          redirect: (_, __) => '/doctor-form'),
      GoRoute(
          path: '/doctor/:id',
          builder: (_, s) =>
              DoctorDetailScreen(id: int.parse(s.pathParameters['id']!),
                  staffId: int.tryParse(s.uri.queryParameters['staff_id'] ?? ''))),
      GoRoute(
          path: '/doctor-form',
          builder: (_, s) => DoctorFormScreen(
              id: int.tryParse(s.uri.queryParameters['id'] ?? ''))),
      GoRoute(
          path: '/visit/:id',
          builder: (_, s) =>
              VisitDetailScreen(id: int.parse(s.pathParameters['id']!))),
      GoRoute(
          path: '/visit-edit',
          builder: (_, s) => VisitEditScreen(
              visit: s.extra as Map<String, dynamic>)),
      GoRoute(
          path: '/visit-report',
          builder: (_, s) => StaffVisitReportScreen(
              staffId:
                  int.parse(s.uri.queryParameters['staffId'] ?? '0'))),
      GoRoute(
          path: '/schedule-visit',
          builder: (_, s) => ScheduleVisitScreen(
              doctorId:
                  int.tryParse(s.uri.queryParameters['doctorId'] ?? ''),
              staffId:
                  int.tryParse(s.uri.queryParameters['staffId'] ?? ''))),
      GoRoute(
          path: '/timeline',
          builder: (_, s) => TimelineScreen(
                staffId: int.parse(s.uri.queryParameters['staffId'] ?? '0'),
                initialDate: s.uri.queryParameters['date'],
              )),
      GoRoute(path: '/close-day', builder: (_, __) => const CloseDayScreen()),
      GoRoute(
          path: '/supervisor-permissions',
          builder: (_, s) => SupervisorPermissionsScreen(
                staffId: int.parse(s.uri.queryParameters['staffId'] ?? '0'),
                staffName: s.uri.queryParameters['staffName'] ?? 'Supervisor',
              )),
      GoRoute(
          path: '/route-map',
          builder: (_, s) => StaffRouteMapScreen(
                staffId:
                    int.parse(s.uri.queryParameters['staffId'] ?? '0'),
                date: s.uri.queryParameters['date'] ?? '',
              )),
      GoRoute(
          path: '/expense-claim',
          builder: (_, state) => ExpenseClaimScreen(
              existingClaim: state.extra as Map<String, dynamic>?)),
    ],
  );
});

// Notifies GoRouter when auth state changes.
class _AuthListenable extends ChangeNotifier {
  _AuthListenable(Ref ref) {
    ref.listen(authProvider, (_, __) => notifyListeners());
  }
}

/// Shell widget providing bottom-tab navigation.
class MainShell extends ConsumerWidget {
  final Widget child;
  const MainShell({super.key, required this.child});

  static const _tabs = [
    (icon: Icons.home_rounded, label: 'Home', path: '/'),
    (icon: Icons.people_rounded, label: 'Doctors', path: '/doctors'),
    (icon: Icons.medication_rounded, label: 'Products', path: '/products'),
    (icon: Icons.analytics_rounded, label: 'Team', path: '/supervisor'),
    // (icon: Icons.more_horiz, label: 'More', path: '/more'),
    (icon: Icons.account_circle_outlined, label: 'Profile', path: '/profile'),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authProvider);
    final isOwnerOrSup = auth.isOwner || auth.isSupervisor;

    final visibleTabs = isOwnerOrSup
        ? _tabs
        : _tabs.where((t) => t.path != '/supervisor').toList();

    final loc = GoRouterState.of(context).matchedLocation;

    int currentIdx = visibleTabs.indexWhere((t) => t.path == '/more');
    if (currentIdx < 0) currentIdx = 0;
    for (int i = 0; i < visibleTabs.length; i++) {
      if (loc.startsWith(visibleTabs[i].path) &&
          (visibleTabs[i].path != '/' || loc == '/')) {
        currentIdx = i;
      }
    }

    final isDesktop = MediaQuery.of(context).size.width >= 800;

    if (isDesktop) {
      return Scaffold(
        body: Row(
          children: [
            WebSidebar(currentPath: loc),
            Expanded(child: child),
          ],
        ),
      );
    }

    return Scaffold(
      body: child,
      bottomNavigationBar: DecoratedBox(
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: AppColors.border)),
        ),
        child: NavigationBar(
          selectedIndex: currentIdx,
          onDestinationSelected: (i) =>
              context.go(visibleTabs[i].path),
          destinations: visibleTabs
              .map((t) => NavigationDestination(
                    icon: Icon(t.icon),
                    label: t.label,
                  ))
              .toList(),
        ),
      ),
    );
  }
}

// ── Splash Screen ────────────────────────────────────────────────────────────
/// Uses ConsumerStatefulWidget so it actively watches auth state and navigates
/// itself — this is the belt-and-suspenders fallback in case GoRouter's
/// refreshListenable misses the state change in release builds.
class _SplashScreen extends ConsumerStatefulWidget {
  const _SplashScreen();

  @override
  ConsumerState<_SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends ConsumerState<_SplashScreen> {
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    _startPolling();
  }

  void _startPolling() {
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    _checkAuth(deadline);
    _pollTimer = Timer.periodic(const Duration(milliseconds: 150), (_) {
      _checkAuth(deadline);
    });
  }

  void _checkAuth(DateTime deadline) {
    if (!mounted) {
      _pollTimer?.cancel();
      return;
    }
    final auth = ref.read(authProvider);
    if (!auth.isLoading) {
      _pollTimer?.cancel();
      context.go(auth.isAuthenticated ? '/' : '/login');
      return;
    }
    if (DateTime.now().isAfter(deadline)) {
      _pollTimer?.cancel();
      context.go('/login');
    }
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.primary,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Logo
            Container(
              width: 280,
              height: 100,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(24),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.15),
                    blurRadius: 20,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(24),
                child: Image.asset(
                  AppConfig.logoAsset,
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => const Icon(
                    Icons.medical_services_rounded,
                    color: AppColors.primary,
                    size: 56,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 24),
            // App name
            const Text(
              AppConfig.appName,
              style: TextStyle(
                color: Colors.white,
                fontSize: 28,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.5,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Healthcare Professional Portal',
              style: TextStyle(
                color: Colors.white70,
                fontSize: 13,
                fontWeight: FontWeight.w400,
              ),
            ),
            const SizedBox(height: 48),
            // Loading indicator
            const SizedBox(
              width: 32,
              height: 32,
              child: CircularProgressIndicator(
                color: Colors.white,
                strokeWidth: 3,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
