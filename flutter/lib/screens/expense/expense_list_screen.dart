import '../../widgets/collapsible_filters.dart';
import 'expense_claim_detail_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/constants/app_colors.dart';
import '../../providers/auth_provider.dart';
import '../../services/expense_service.dart';
import '../../utils/helpers.dart';
import '../../utils/request_ordering.dart';
import '../../widgets/month_navigator.dart';

const _months = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

class ExpenseListScreen extends ConsumerStatefulWidget {
  final int? staffId;
  const ExpenseListScreen({super.key, this.staffId});

  @override
  ConsumerState<ExpenseListScreen> createState() => _ExpenseListScreenState();
}

class _ExpenseListScreenState extends ConsumerState<ExpenseListScreen> {
  final _service = ExpenseService();
  List<dynamic> _claims = [];
  Map<String, dynamic>? _summary;
  bool _loading = true;
  late int _month;
  late int _year;
  String _statusFilter = 'all'; // all | pending | approved | rejected
  bool _pendingFirst = true;
  final Set<int> _selectedIds = {};
  bool _bulkActioning = false;
  bool _confirming = false;
  bool _allPending = false;
  bool _allDates = false;
  bool _showFilters = false;
  bool _hasLoaded = false;
  String? _loadError;
  int _loadVersion = 0;
  final Map<int, String> _actioning = {};

  bool get _busy => _confirming || _bulkActioning || _actioning.isNotEmpty;

  List<dynamic> get _visiblePending =>
      _filteredClaims.where((c) => c['status'] == 'pending').toList();

  double get _selectedTotal => _claims
      .where((c) => _selectedIds.contains(c['id']))
      .fold(0.0, (total, c) => total + parseDouble(c['total_amount']));

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _month = now.month;
    _year = now.year;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  void _setMonth(DateTime value) {
    setState(() {
      _month = value.month;
      _year = value.year;
    });
    _resetList();
    _load();
  }

  void _resetList() {
    setState(() {
      _claims = [];
      _summary = null;
      _hasLoaded = false;
      _selectedIds.clear();
    });
  }

  void _setScope(bool allPending) {
    if (_busy || _allPending == allPending) return;
    setState(() {
      _allPending = allPending;
      _allDates = false;
      _statusFilter = 'all';
    });
    _resetList();
    _load();
  }

  @override
  void didUpdateWidget(covariant ExpenseListScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.staffId != widget.staffId) {
      _resetList();
      _load();
    }
  }

  Future<void> _load() async {
    if (!mounted) return;
    final version = ++_loadVersion;
    final allPending = _allPending;
    setState(() {
      _loading = true;
      _loadError = null;
    });
    final params = <String, dynamic>{
      if (allPending) 'status': 'pending',
      if (!allPending && !_allDates) 'month': _month,
      if (!allPending && !_allDates) 'year': _year,
    };
    final auth = ref.read(authProvider);
    final expenseStaffId = auth.isOwner ? widget.staffId : auth.user?.id;
    if (expenseStaffId != null) params['staff_id'] = expenseStaffId;
    try {
      final results = await Future.wait([
        _service.listClaims(params: params),
        if (!allPending) _service.summary(params: params),
      ]);
      if (!mounted || version != _loadVersion) return;
      setState(() {
        _claims = results[0] as List;
        _summary = allPending ? null : results[1] as Map<String, dynamic>?;
        final pendingIds = _visiblePending.map((c) => c['id']).toSet();
        _selectedIds.removeWhere((id) => !pendingIds.contains(id));
        _hasLoaded = true;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || version != _loadVersion) return;
      setState(() {
        _loading = false;
        _loadError = 'Couldn’t load expenses. Please retry.';
      });
    }
  }

  List<dynamic> get _filteredClaims {
    final claims = _statusFilter == 'all'
        ? List<dynamic>.from(_claims)
        : _claims.where((c) => (c as Map)['status'] == _statusFilter).toList();

    // Claims waiting for action stay at the top instead of being mixed by day.
    claims.sort((a, b) {
      final aClaim = a as Map;
      final bClaim = b as Map;
      return compareRequests(
        aClaim,
        bClaim,
        pendingFirst: _pendingFirst,
        dateKey: 'date',
      );
    });
    return claims;
  }

  Future<void> _handleClaimAction(int id, String action) async {
    if (_busy || _loading) return;
    setState(() => _actioning[id] = action);
    try {
      await _service.claimAction(id, {'action': action});
      if (!mounted) return;
      _applyAction(id, action);
      await _load();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Failed to $action claim')));
      }
    } finally {
      if (mounted) setState(() => _actioning.remove(id));
    }
  }

  void _applyAction(int id, String action) {
    setState(() {
      for (final claim in _claims) {
        if (claim['id'] == id) claim['status'] = action;
      }
      if (_allPending) _claims.removeWhere((c) => c['id'] == id);
      _selectedIds.remove(id);
      _summary = null; // Refreshed from the server after the action.
    });
  }

  Future<void> _bulkAction(String action) async {
    if (_selectedIds.isEmpty || _busy || _loading) return;
    final ids = _selectedIds.toList();
    final verb = action == 'approved' ? 'Approve' : 'Reject';
    setState(() => _confirming = true);
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('$verb ${ids.length} claims?'),
          content: Text('Selected total: ${formatCurrency(_selectedTotal)}'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(verb),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      setState(() {
        _confirming = false;
        _bulkActioning = true;
      });
      final failed = <int>[];
      await Future.wait(
        ids.map((id) async {
          try {
            await _service.claimAction(id, {'action': action});
            if (mounted) _applyAction(id, action);
          } catch (_) {
            failed.add(id);
          }
        }),
      );
      if (!mounted) return;
      await _load();
      if (mounted && failed.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${failed.length} claims failed. Successful claims were updated; retry the remaining selection.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _confirming = false;
          _bulkActioning = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isOwner = ref.watch(authProvider).isOwner;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Expenses'),
        actions: [
          IconButton(
            tooltip: _showFilters ? 'Hide filters' : 'Filters',
            icon: Icon(
              Icons.tune_rounded,
              color: _showFilters ? AppColors.primary : null,
            ),
            onPressed: () => setState(() => _showFilters = !_showFilters),
          ),
          if (isOwner)
            IconButton(
              icon: const Icon(Icons.category_outlined),
              onPressed: () =>
                  context.push('/expense-categories').then((_) => _load()),
            ),
        ],
      ),
      floatingActionButton: isOwner
          ? null
          : FloatingActionButton.extended(
              onPressed: () =>
                  context.push('/expense-claim').then((_) => _load()),
              icon: const Icon(Icons.add),
              label: const Text('New Claim'),
              backgroundColor: AppColors.primary,
            ),
      body: Stack(
        children: [
          _loading && !_hasLoaded
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: () async {
                    if (!_busy) await _load();
                  },
                  child: Column(
                    children: [
                      if (_loading) const LinearProgressIndicator(),
                      if (_loadError != null)
                        Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            children: [
                              Text(
                                _loadError!,
                                style: const TextStyle(color: AppColors.danger),
                              ),
                              TextButton(
                                onPressed: _loading || _busy ? null : _load,
                                child: const Text('Retry'),
                              ),
                            ],
                          ),
                        ),
                      // ── Month Navigator ──────────────────────────────────
                      CollapsibleFilters(
                        showToggle: false,
                        expanded: _showFilters,
                        onToggle: () =>
                            setState(() => _showFilters = !_showFilters),
                        summary: _allPending
                            ? 'Pending - all dates'
                            : '${_allDates ? 'All dates' : '${_months[_month - 1]} $_year'} / ${_statusFilter == 'all' ? 'All statuses' : _statusFilter}',
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _ScopeSwitcher(
                              allPending: _allPending,
                              enabled: !_busy,
                              onChanged: _setScope,
                            ),
                            if (!_allPending)
                              _MonthFilterRow(
                                filterByMonth: !_allDates,
                                enabled: !_busy && !_loading,
                                onChanged: (value) {
                                  setState(() => _allDates = !value);
                                  _resetList();
                                  _load();
                                },
                              ),
                            if (!_allPending && !_allDates)
                              MonthNavigator(
                                month: _month,
                                year: _year,
                                enabled: !_busy && !_loading,
                                onChanged: _setMonth,
                              ),
                            Container(height: 1, color: AppColors.border),
                            // ── Status Filter Chips ───────────────────────────────
                            if (!_allPending)
                              Container(
                                color: Colors.white,
                                padding: const EdgeInsets.fromLTRB(
                                  12,
                                  8,
                                  12,
                                  8,
                                ),
                                child: SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: Row(
                                    children: [
                                      _filterChip('All', 'all'),
                                      const SizedBox(width: 8),
                                      _filterChip(
                                        'Pending',
                                        'pending',
                                        color: const Color(0xFFD97706),
                                      ),
                                      const SizedBox(width: 8),
                                      _filterChip(
                                        'Approved',
                                        'approved',
                                        color: AppColors.success,
                                      ),
                                      const SizedBox(width: 8),
                                      _filterChip(
                                        'Rejected',
                                        'rejected',
                                        color: AppColors.danger,
                                      ),
                                      const SizedBox(width: 16),
                                      PopupMenuButton<bool>(
                                        tooltip: 'Sort expenses',
                                        enabled: !_busy && !_loading,
                                        initialValue: _pendingFirst,
                                        onSelected: (value) => setState(
                                          () => _pendingFirst = value,
                                        ),
                                        itemBuilder: (_) => const [
                                          PopupMenuItem(
                                            value: true,
                                            child: Text(
                                              'Pending first, newest first',
                                            ),
                                          ),
                                          PopupMenuItem(
                                            value: false,
                                            child: Text('Newest first'),
                                          ),
                                        ],
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 12,
                                          ),
                                          child: Row(
                                            children: [
                                              const Icon(Icons.sort, size: 20),
                                              const SizedBox(width: 6),
                                              Text(
                                                _pendingFirst
                                                    ? 'Pending first · Newest first'
                                                    : 'Newest first',
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            Container(height: 1, color: AppColors.border),
                            // ── Content ──────────────────────────────────────────
                          ],
                        ),
                      ),
                      Expanded(
                        child: ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.all(16),
                          children: [
                            if (_allPending && _hasLoaded)
                              Text(
                                '${_claims.length} pending across all months • '
                                '${formatCurrency(_claims.fold<double>(0, (sum, c) => sum + parseDouble(c['total_amount'])))}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            if (_summary != null) _summaryCard(),
                            if (isOwner && _visiblePending.isNotEmpty)
                              CheckboxListTile(
                                controlAffinity:
                                    ListTileControlAffinity.leading,
                                contentPadding: EdgeInsets.zero,
                                title: const Text('Select all visible pending'),
                                subtitle: Text(
                                  '${_selectedIds.length} selected • ${formatCurrency(_selectedTotal)}',
                                ),
                                value: _visiblePending.every(
                                  (c) => _selectedIds.contains(c['id']),
                                ),
                                onChanged: _busy || _loading
                                    ? null
                                    : (value) => setState(() {
                                          _selectedIds.clear();
                                          if (value == true) {
                                            _selectedIds.addAll(
                                              _visiblePending.map(
                                                (c) => c['id'] as int,
                                              ),
                                            );
                                          }
                                        }),
                              ),
                            const SizedBox(height: 12),
                            if (_claims.isEmpty &&
                                _hasLoaded &&
                                _loadError == null)
                              Center(
                                child: Padding(
                                  padding: const EdgeInsets.only(top: 40),
                                  child: Text(
                                    _allPending
                                        ? 'No pending expenses'
                                        : 'No expenses in this period',
                                    style: const TextStyle(
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ),
                              )
                            else if (_filteredClaims.isEmpty &&
                                _hasLoaded &&
                                _loadError == null)
                              Center(
                                child: Padding(
                                  padding: const EdgeInsets.only(top: 40),
                                  child: Text(
                                    'No $_statusFilter expenses in this period',
                                    style: const TextStyle(
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ),
                              )
                            else
                              ..._filteredClaims.map((c) {
                                final claim = c as Map<String, dynamic>;
                                final id = claim['id'] as int;
                                return _ClaimTile(
                                  claim: claim,
                                  onTap: () => Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) => ExpenseClaimDetailScreen(
                                        claim: claim,
                                      ),
                                    ),
                                  ),
                                  isOwner: isOwner,
                                  onAction: _handleClaimAction,
                                  busy: _busy || _loading,
                                  action: _actioning[id],
                                  selectMode:
                                      isOwner && claim['status'] == 'pending',
                                  isSelected: _selectedIds.contains(id),
                                  onSelect: _busy || _loading
                                      ? null
                                      : () => setState(() {
                                            if (_selectedIds.contains(id)) {
                                              _selectedIds.remove(id);
                                            } else {
                                              _selectedIds.add(id);
                                            }
                                          }),
                                  onEdit: isOwner
                                      ? null
                                      : (claim) {
                                          context
                                              .push(
                                                '/expense-claim',
                                                extra: claim,
                                              )
                                              .then((_) => _load());
                                        },
                                );
                              }),
                            const SizedBox(height: 80),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
          if (isOwner && _selectedIds.isNotEmpty)
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: _bulkActioning
                  ? const LinearProgressIndicator()
                  : Container(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                      decoration: const BoxDecoration(
                        color: Colors.white,
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black12,
                            blurRadius: 8,
                            offset: Offset(0, -2),
                          ),
                        ],
                      ),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            _selectedIds.isEmpty
                                ? 'Select claims'
                                : '${_selectedIds.length} selected',
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (_selectedIds.isNotEmpty) ...[
                            ElevatedButton.icon(
                              onPressed: _busy || _loading
                                  ? null
                                  : () => _bulkAction('approved'),
                              icon: const Icon(Icons.check_circle, size: 16),
                              label: const Text('Approve'),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF059669),
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                textStyle: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            ElevatedButton.icon(
                              onPressed: _busy || _loading
                                  ? null
                                  : () => _bulkAction('rejected'),
                              icon: const Icon(Icons.cancel, size: 16),
                              label: const Text('Reject'),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFFDC2626),
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                textStyle: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
            ),
        ],
      ),
    );
  }

  Widget _filterChip(String label, String value, {Color? color}) {
    final isActive = _statusFilter == value;
    final activeColor = color ?? AppColors.primary;
    final count = value == 'all'
        ? _claims.length
        : _claims.where((c) => c['status'] == value).length;
    return ChoiceChip(
      selected: isActive,
      selectedColor: activeColor,
      showCheckmark: false,
      label: Text('$label ($count)'),
      labelStyle: TextStyle(
        color: isActive ? Colors.white : AppColors.textSecondary,
      ),
      materialTapTargetSize: MaterialTapTargetSize.padded,
      onSelected: _busy || _loading
          ? null
          : (_) => setState(() {
                _statusFilter = value;
                _selectedIds.clear();
              }),
    );
  }

  Widget _summaryCard() {
    final total = parseDouble(_summary!['approved']) +
        parseDouble(_summary!['pending']) +
        parseDouble(_summary!['rejected']);
    final approved = _summary!['approved'] ?? 0;
    final pending = _summary!['pending'] ?? 0;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [AppColors.primary, AppColors.primaryDark],
        ),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Wrap(
        spacing: 24,
        runSpacing: 16,
        children: [
          _summaryItem('Total', formatCurrency(total)),
          _summaryItem('Approved', formatCurrency(parseDouble(approved))),
          _summaryItem('Pending', formatCurrency(parseDouble(pending))),
        ],
      ),
    );
  }

  Widget _summaryItem(String label, String value) => Column(
        children: [
          Text(
            value,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.w800,
            ),
          ),
          Text(label,
              style: const TextStyle(color: Colors.white70, fontSize: 11)),
        ],
      );
}

class _ClaimTile extends StatelessWidget {
  final Map<String, dynamic> claim;
  final VoidCallback onTap;
  final bool isOwner;
  final Future<void> Function(int id, String action) onAction;
  final void Function(Map<String, dynamic> claim)? onEdit;
  final bool selectMode;
  final bool isSelected;
  final VoidCallback? onSelect;
  final bool busy;
  final String? action;
  const _ClaimTile({
    required this.claim,
    required this.onTap,
    required this.isOwner,
    required this.onAction,
    this.onEdit,
    this.selectMode = false,
    this.isSelected = false,
    this.onSelect,
    this.busy = false,
    this.action,
  });

  Color _statusColor(String? s) {
    switch (s) {
      case 'approved':
        return AppColors.success;
      case 'rejected':
        return AppColors.danger;
      default:
        return const Color(0xFFD97706);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isPending = claim['status'] == 'pending';
    final card = Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isSelected ? const Color(0xFFEEF2FF) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: isSelected
            ? Border.all(color: AppColors.primary, width: 1.5)
            : null,
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.04), blurRadius: 4),
        ],
      ),
      child: Column(
        children: [
          if (action != null) ...[
            const LinearProgressIndicator(),
            Text(action == 'approved' ? 'Approving…' : 'Rejecting…'),
            const SizedBox(height: 8),
          ],
          Row(
            children: [
              if (selectMode)
                Checkbox(
                  value: isSelected,
                  onChanged: onSelect == null ? null : (_) => onSelect!(),
                  activeColor: AppColors.primary,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              Container(
                width: 44,
                height: 44,
                decoration: const BoxDecoration(
                  color: AppColors.primaryLight,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.receipt_long_outlined,
                  color: AppColors.primary,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      ((claim['items'] as List?)?.isNotEmpty == true
                              ? (claim['items'] as List).first['category_name']
                                  as String?
                              : null) ??
                          claim['remarks'] as String? ??
                          'Expense',
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                        color: AppColors.text,
                      ),
                    ),
                    if (claim['staff_name'] != null && isOwner)
                      Text(
                        claim['staff_name'] as String,
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    Text(
                      claim['date'] != null
                          ? formatDate(claim['date'] as String)
                          : '',
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '₹${claim['total_amount'] ?? claim['amount'] ?? 0}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                    color: AppColors.text,
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: _statusColor(
                      claim['status'] as String?,
                    ).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    capitalize(claim['status'] as String? ?? 'pending'),
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: _statusColor(claim['status'] as String?),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Text(
                  '${(claim['items'] as List?)?.length ?? 0} items · View details',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
              const Icon(Icons.chevron_right, size: 20),
            ],
          ),
          // Staff edit for pending
          if (!isOwner && isPending && onEdit != null) ...[
            const SizedBox(height: 10),
            GestureDetector(
              onTap: () => onEdit!(claim),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 8),
                decoration: BoxDecoration(
                  color: AppColors.primaryLight,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.edit_outlined,
                      size: 16,
                      color: AppColors.primary,
                    ),
                    SizedBox(width: 4),
                    Text(
                      'Edit Claim',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          // Owner approve/reject for pending
          if (isOwner && isPending) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: busy
                      ? null
                      : () => onAction(claim['id'] as int, 'approved'),
                  icon: const Icon(Icons.check_circle, size: 18),
                  label: const Text('Approve'),
                ),
                OutlinedButton.icon(
                  onPressed: busy
                      ? null
                      : () => onAction(claim['id'] as int, 'rejected'),
                  icon: const Icon(Icons.cancel, size: 18),
                  label: const Text('Reject'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
    return InkWell(onTap: busy ? null : onTap, child: card);
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Scope Switcher — animated pill tab bar (All pending / All expenses)
// ─────────────────────────────────────────────────────────────────────────────
class _ScopeSwitcher extends StatelessWidget {
  final bool allPending;
  final bool enabled;
  final void Function(bool) onChanged;

  const _ScopeSwitcher({
    required this.allPending,
    required this.enabled,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppColors.grayLight,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [_tab('All pending', true), _tab('All expenses', false)],
      ),
    );
  }

  Widget _tab(String label, bool value) {
    final isActive = allPending == value;
    return Expanded(
      child: GestureDetector(
        onTap: enabled && !isActive ? () => onChanged(value) : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeInOut,
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: isActive ? AppColors.primary : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            boxShadow: isActive
                ? [
                    BoxShadow(
                      color: AppColors.primary.withValues(alpha: 0.25),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (isActive) ...[
                Icon(
                  value ? Icons.hourglass_top_rounded : Icons.list_alt_rounded,
                  size: 14,
                  color: Colors.white,
                ),
                const SizedBox(width: 6),
              ],
              Flexible(
                  child: AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 200),
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
                  color: isActive ? Colors.white : AppColors.textSecondary,
                ),
                child: Text(label, textAlign: TextAlign.center),
              )),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Month Filter Row — compact card-style toggle
// ─────────────────────────────────────────────────────────────────────────────
class _MonthFilterRow extends StatelessWidget {
  final bool filterByMonth;
  final bool enabled;
  final void Function(bool) onChanged;

  const _MonthFilterRow({
    required this.filterByMonth,
    required this.enabled,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: filterByMonth ? AppColors.primary : AppColors.border,
          width: filterByMonth ? 1.5 : 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 4,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color:
                  filterByMonth ? AppColors.primaryLight : AppColors.grayLight,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(
              Icons.calendar_month_rounded,
              size: 18,
              color:
                  filterByMonth ? AppColors.primary : AppColors.textSecondary,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Filter by month',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppColors.text,
                  ),
                ),
                Text(
                  filterByMonth
                      ? 'Showing selected month'
                      : 'Showing all dates',
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          Switch(
            value: filterByMonth,
            onChanged: enabled ? onChanged : null,
            activeColor: AppColors.primary,
            activeTrackColor: AppColors.primaryLight,
            inactiveThumbColor: AppColors.gray,
            inactiveTrackColor: AppColors.grayLight,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ],
      ),
    );
  }
}
