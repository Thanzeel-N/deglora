import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/constants/app_colors.dart';
import '../../providers/auth_provider.dart';
import '../../services/punch_service.dart'; // DashboardService lives here
import '../../services/supervisor_service.dart';
import '../../widgets/app_page_content.dart';

class OwnerDashboardScreen extends ConsumerStatefulWidget {
  const OwnerDashboardScreen({super.key});

  @override
  ConsumerState<OwnerDashboardScreen> createState() =>
      _OwnerDashboardScreenState();
}

class _OwnerDashboardScreenState extends ConsumerState<OwnerDashboardScreen> {
  final _dashService = DashboardService();
  final _supService = SupervisorService();
  Map<String, dynamic>? _stats;
  List<dynamic> _staff = [];
  bool _loading = true;
  Timer? _refreshTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _load();
        _refreshTimer =
            Timer.periodic(const Duration(seconds: 60), (_) => _load());
      }
    });
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final results = await Future.wait([
        _dashService.stats(),
        _supService.getStaff(),
      ]);
      setState(() {
        _stats = results[0] as Map<String, dynamic>?;
        _staff = (results[1] as List)
            .where((staff) => staff['is_active'] as bool? ?? true)
            .toList();
        _loading = false;
      });
    } catch (_) {
      setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authProvider).user;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('Owner Dashboard')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : AppPageContent(
              maxWidth: 1000,
              child: RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    _greetingCard(user?.displayName ?? ''),
                    const SizedBox(height: 16),
                    if (_stats != null) _statsGrid(),
                    const SizedBox(height: 16),
                    _sectionHeader('Quick Actions'),
                    const SizedBox(height: 10),
                    _actionsGrid(context),
                    const SizedBox(height: 16),
                    _sectionHeader('Team (${_staff.length})'),
                    const SizedBox(height: 10),
                    ..._staff
                        .take(5)
                        .map((s) => _staffTile(s as Map<String, dynamic>)),
                    if (_staff.length > 5)
                      TextButton(
                        onPressed: () => context.push('/supervisor'),
                        child: const Text('View all staff'),
                      ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _greetingCard(String name) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
            gradient: const LinearGradient(
                colors: [AppColors.primary, AppColors.primaryDark]),
            borderRadius: BorderRadius.circular(16)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Welcome back,',
              style: TextStyle(color: Colors.white70, fontSize: 13)),
          Text(name,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.w800)),
        ]),
      );

  Widget _statsGrid() {
    final items = [
      ('Total Staff', (_stats!['total_staff'] ?? 0).toString()),
      ('Punched In', (_stats!['present_today'] ?? 0).toString()),
      ('Visits Today', (_stats!['total_visits'] ?? 0).toString()),
      ('Overdue', (_stats!['overdue_doctors'] ?? 0).toString()),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = constraints.maxWidth >= 700 ? 4 : 2;
        return GridView.count(
          crossAxisCount: cols,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisSpacing: 12,
          mainAxisSpacing: 12,
          childAspectRatio: constraints.maxWidth >= 700 ? 1.65 : 1.7,
          children: items
              .map((i) => Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        boxShadow: [
                          BoxShadow(
                              color: Colors.black.withValues(alpha: 0.05),
                              blurRadius: 4)
                        ]),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(i.$2,
                                style: const TextStyle(
                                    fontSize: 24,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.primary)),
                          ),
                          Text(i.$1,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 11, color: AppColors.textSecondary)),
                        ]),
                  ))
              .toList(),
        );
      },
    );
  }

  Widget _actionsGrid(BuildContext context) {
    final actions = [
      ('Staff', Icons.group_outlined, '/supervisor'),
      ('Live Map', Icons.map_outlined, '/live-map'),
      ('Visit Report', Icons.bar_chart_outlined, '/visit-report?staffId=0'),
      ('Expenses', Icons.receipt_long_outlined, '/expenses'),
      ('Salary', Icons.payments_outlined, '/salary'),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = constraints.maxWidth >= 700
            ? 5
            : (constraints.maxWidth >= 380 ? 3 : 2);
        return GridView.count(
          crossAxisCount: cols,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
          childAspectRatio: constraints.maxWidth >= 700 ? 1.15 : 1.05,
          children: actions
              .map((a) => GestureDetector(
                    onTap: () => context.push(a.$3),
                    child: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          boxShadow: [
                            BoxShadow(
                                color: Colors.black.withValues(alpha: 0.04),
                                blurRadius: 4)
                          ]),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(a.$2, color: AppColors.primary, size: 26),
                          const SizedBox(height: 6),
                          Text(a.$1,
                              textAlign: TextAlign.center,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w500,
                                  color: AppColors.text)),
                        ],
                      ),
                    ),
                  ))
              .toList(),
        );
      },
    );
  }

  Widget _staffTile(Map<String, dynamic> s) => GestureDetector(
        onTap: () => context.push('/profile?staffId=${s['id']}'),
        child: Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
              color: Colors.white, borderRadius: BorderRadius.circular(10)),
          child: Row(children: [
            Container(
              width: 36,
              height: 36,
              decoration: const BoxDecoration(
                  color: AppColors.primaryLight, shape: BoxShape.circle),
              child:
                  const Icon(Icons.person, color: AppColors.primary, size: 18),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                  '${s['first_name'] ?? ''} ${s['last_name'] ?? ''}'.trim(),
                  style: const TextStyle(
                      fontWeight: FontWeight.w500,
                      fontSize: 13,
                      color: AppColors.text)),
            ),
            Text(s['role'] as String? ?? '',
                style: const TextStyle(fontSize: 11, color: AppColors.gray)),
          ]),
        ),
      );

  Widget _sectionHeader(String title) => Text(
        title,
        style: const TextStyle(
            fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.text),
      );
}
