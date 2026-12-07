import '../../widgets/page_filters.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/constants/app_colors.dart';
import '../../providers/auth_provider.dart';
import '../../services/supervisor_service.dart';

class SupervisorDashboardScreen extends ConsumerStatefulWidget {
  const SupervisorDashboardScreen({super.key});

  @override
  ConsumerState<SupervisorDashboardScreen> createState() =>
      _SupervisorDashboardScreenState();
}

class _SupervisorDashboardScreenState
    extends ConsumerState<SupervisorDashboardScreen> {
  bool _showFilters = false;

  final _service = SupervisorService();
  Map<String, dynamic>? _stats;
  List<dynamic> _staff = [];
  List<dynamic> _filteredStaff = [];
  bool _loading = true;
  final _searchCtrl = TextEditingController();
  Timer? _refreshTimer;
  bool _showInactive = false;

  @override
  void initState() {
    super.initState();
    _searchCtrl.addListener(_filterStaff);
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
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final results = await Future.wait([
        _service.getStats(),
        _service.getStaff(),
      ]);
      final dashData = results[0] as Map<String, dynamic>?;
      final staffList = results[1] as List;

      if (dashData != null) {
        final staffEntries = (dashData['staff'] as List?) ?? [];
        final punchedIn =
            staffEntries.where((e) => e['is_punched_in'] == true).length;
        final visitsToday = staffEntries.fold<int>(
            0, (sum, e) => sum + ((e['visits_today'] as int?) ?? 0));

        setState(() {
          _stats = {
            'total_staff': dashData['staff_count'] ?? staffList.length,
            'punched_in': punchedIn,
            'visits_today': visitsToday,
          };
          _staff = staffList;
          _filterStaff();
          _loading = false;
        });
      } else {
        setState(() {
          _staff = staffList;
          _filterStaff();
          _loading = false;
        });
      }
    } catch (_) {
      setState(() => _loading = false);
    }
  }

  void _filterStaff() {
    final q = _searchCtrl.text.toLowerCase();
    setState(() {
      final byStatus = _staff
          .where((s) => (s['is_active'] as bool? ?? true) != _showInactive);
      _filteredStaff = q.isEmpty
          ? byStatus.toList()
          : byStatus.where((s) {
              final name = '${s['first_name'] ?? ''} ${s['last_name'] ?? ''}'
                  .trim()
                  .toLowerCase();
              final role = (s['role'] as String? ?? '').toLowerCase();
              return name.contains(q) || role.contains(q);
            }).toList();
    });
  }

  Future<void> _setActive(int id, String name, bool isActive) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isActive ? 'Reactivate Staff' : 'Deactivate Staff'),
        content: Text(isActive
            ? 'Reactivate $name and allow them to sign in again?'
            : 'Deactivate $name? Their records will be kept, but they will no longer be able to sign in.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(
                foregroundColor: isActive ? AppColors.primary : Colors.red),
            child: Text(isActive ? 'Reactivate' : 'Deactivate'),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    setState(() => _loading = true);
    try {
      await _service.setStaffActive(id, isActive);
      _load();
    } catch (_) {
      if (mounted) {
        setState(() => _loading = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
                'Failed to ${isActive ? 'reactivate' : 'deactivate'} staff')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isOwner = ref.watch(authProvider).isOwner;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('Team Overview'), actions: [
        PageFilterButton(
            expanded: _showFilters,
            onPressed: () => setState(() => _showFilters = !_showFilters))
      ]),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _buildActiveTab(isOwner),
    );
  }

  Widget _buildActiveTab(bool isOwner) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 800),
        child: RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (_stats != null) _statsGrid(),
              const SizedBox(height: 16),
              PageFilterPanel(
                  expanded: _showFilters,
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    TextField(
                      controller: _searchCtrl,
                      decoration: InputDecoration(
                        hintText: 'Search staff by name...',
                        prefixIcon:
                            const Icon(Icons.search, color: AppColors.gray),
                        filled: true,
                        fillColor: Colors.white,
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide.none),
                        contentPadding: const EdgeInsets.symmetric(
                            vertical: 10, horizontal: 16),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      for (final inactive in [false, true])
                        ChoiceChip(
                          label: Text(inactive ? 'Deactivated' : 'Active'),
                          selected: _showInactive == inactive,
                          onSelected: (_) {
                            _showInactive = inactive;
                            _filterStaff();
                          },
                        ),
                    ]),
                    const SizedBox(height: 12),
                  ])),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                      child: Text(
                          '${_showInactive ? 'Deactivated' : 'Active'} Staff (${_filteredStaff.length})',
                          style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: AppColors.text))),
                  TextButton.icon(
                    onPressed: () =>
                        context.push('/create-staff').then((_) => _load()),
                    icon: const Icon(Icons.add, size: 16),
                    label: const Text('Add'),
                  ),
                ],
              ),
              if (_filteredStaff.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 32),
                  child: Center(
                    child: Text('No staff found',
                        style: TextStyle(color: AppColors.textSecondary)),
                  ),
                ),
              ..._filteredStaff.map((s) => _StaffTile(
                    staff: s as Map<String, dynamic>,
                    isOwner: isOwner,
                    onTap: () => context
                        .push('/profile?staffId=${s['id']}')
                        .then((_) => _load()),
                    onEdit: () => context
                        .push('/create-staff?staffId=${s['id']}')
                        .then((_) => _load()),
                    onStatusChanged: () => _setActive(
                        s['id'] as int,
                        '${s['first_name'] ?? ''} ${s['last_name'] ?? ''}'
                            .trim(),
                        _showInactive),
                    onPermissions: () {
                      final name =
                          '${s['first_name'] ?? ''} ${s['last_name'] ?? ''}'
                              .trim();
                      context.push(
                          '/supervisor-permissions?staffId=${s['id']}&staffName=${Uri.encodeComponent(name)}');
                    },
                  )),
            ],
          ),
        ),
      ),
    );
  }

  Widget _statsGrid() {
    final items = [
      (
        'Total Staff',
        _stats!['total_staff']?.toString() ?? '0',
        Icons.group_outlined
      ),
      (
        'Punched In',
        _stats!['punched_in']?.toString() ?? '0',
        Icons.login_rounded
      ),
      (
        'Visits Today',
        _stats!['visits_today']?.toString() ?? '0',
        Icons.medical_services_outlined
      ),
    ];
    return LayoutBuilder(builder: (context, constraints) {
      final stacked = constraints.maxWidth < 300 ||
          MediaQuery.textScalerOf(context).scale(12) > 20;
      final cards = items
          .map((item) =>
              _StatCard(label: item.$1, value: item.$2, icon: item.$3))
          .toList();
      if (stacked)
        return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final card in cards)
                Padding(padding: const EdgeInsets.only(bottom: 8), child: card)
            ]);
      return IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (var i = 0; i < cards.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(child: cards[i]),
        ]
      ]));
    });
  }
}

class _StatCard extends StatelessWidget {
  final String label, value;
  final IconData icon;
  const _StatCard(
      {required this.label, required this.value, required this.icon});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            boxShadow: [
              BoxShadow(
                  color: Colors.black.withValues(alpha: 0.05), blurRadius: 4)
            ]),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(icon, color: AppColors.primary, size: 24),
          Text(value,
              style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: AppColors.text)),
          Text(label,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 12, color: AppColors.textSecondary)),
        ]),
      );
}

class _StaffTile extends StatelessWidget {
  final Map<String, dynamic> staff;
  final bool isOwner;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final VoidCallback onStatusChanged;
  final VoidCallback onPermissions;
  const _StaffTile({
    required this.staff,
    required this.isOwner,
    required this.onTap,
    required this.onEdit,
    required this.onStatusChanged,
    required this.onPermissions,
  });

  @override
  Widget build(BuildContext context) {
    final isSupervisor = staff['is_supervisor'] as bool? ?? false;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            boxShadow: [
              BoxShadow(
                  color: Colors.black.withValues(alpha: 0.04), blurRadius: 4)
            ]),
        child: Row(children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
                color: isSupervisor
                    ? AppColors.primaryLight
                    : Colors.grey.shade100,
                shape: BoxShape.circle,
                image: staff['profile_picture_url'] != null
                    ? DecorationImage(
                        image: NetworkImage(staff['profile_picture_url']),
                        fit: BoxFit.cover)
                    : null),
            child: staff['profile_picture_url'] == null
                ? Icon(isSupervisor ? Icons.shield_outlined : Icons.person,
                    color: isSupervisor ? AppColors.primary : AppColors.gray,
                    size: 20)
                : null,
          ),
          const SizedBox(width: 12),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                  '${staff['first_name'] ?? ''} ${staff['last_name'] ?? ''}'
                      .trim(),
                  style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                      color: AppColors.text)),
              Row(children: [
                Text(staff['role'] as String? ?? '',
                    style: const TextStyle(
                        fontSize: 11, color: AppColors.textSecondary)),
                if (isSupervisor) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(
                        color: AppColors.primaryLight,
                        borderRadius: BorderRadius.circular(6)),
                    child: const Text('Supervisor',
                        style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                            color: AppColors.primary)),
                  ),
                ],
              ]),
            ]),
          ),
          // Permissions button (owner viewing a supervisor only)
          if (isOwner && isSupervisor)
            IconButton(
              onPressed: onPermissions,
              icon: const Icon(Icons.settings_outlined,
                  color: AppColors.primary, size: 20),
              tooltip: 'Permissions',
            ),
          IconButton(
            onPressed: onEdit,
            icon: const Icon(Icons.edit_outlined,
                color: AppColors.primary, size: 20),
            tooltip: 'Edit Staff',
          ),
          if (isOwner)
            IconButton(
              onPressed: onStatusChanged,
              icon: Icon(
                  (staff['is_active'] as bool? ?? true)
                      ? Icons.person_off_outlined
                      : Icons.person_add_alt,
                  color: (staff['is_active'] as bool? ?? true)
                      ? Colors.red
                      : AppColors.success,
                  size: 20),
              tooltip: (staff['is_active'] as bool? ?? true)
                  ? 'Deactivate Staff'
                  : 'Reactivate Staff',
            ),
        ]),
      ),
    );
  }
}
