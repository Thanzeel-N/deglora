import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../core/constants/app_colors.dart';
import '../../providers/auth_provider.dart';
import '../../services/expense_service.dart';
import '../../services/supervisor_service.dart';
import '../../utils/helpers.dart';
import '../../utils/request_ordering.dart';
import '../../widgets/app_page_content.dart';
import '../../widgets/month_navigator.dart';
import 'expense_claim_detail_screen.dart';

const _shortMonths = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

enum _DateFilterMode { month, customRange, allDates }

class ExpenseListScreen extends ConsumerStatefulWidget {
  final int? staffId;
  const ExpenseListScreen({super.key, this.staffId});

  @override
  ConsumerState<ExpenseListScreen> createState() => _ExpenseListScreenState();
}

class _ExpenseListScreenState extends ConsumerState<ExpenseListScreen> {
  final _service = ExpenseService();
  final _supService = SupervisorService();

  List<dynamic> _claims = [];
  Map<String, dynamic>? _summary;
  List<Map<String, dynamic>> _categories = [];
  List<Map<String, dynamic>> _staffMembers = [];
  bool _loading = true;

  late int _month;
  late int _year;
  _DateFilterMode _dateMode = _DateFilterMode.month;
  DateTime? _dateFrom;
  DateTime? _dateTo;
  String _statusFilter = 'all'; // all | pending | approved | rejected
  int? _categoryId;
  String? _categoryName;
  int? _staffFilterId;
  String? _staffFilterName;
  bool _pendingFirst = true;
  bool _allPending = false;

  final Set<int> _selectedIds = {};
  bool _bulkActioning = false;
  bool _confirming = false;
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

  int get _activeFilterCount {
    var count = 0;
    if (_allPending) {
      count++;
    } else {
      if (_dateMode != _DateFilterMode.month) count++;
      if (_statusFilter != 'all') count++;
    }
    if (_categoryId != null) count++;
    if (_staffFilterId != null) count++;
    if (!_pendingFirst) count++;
    return count;
  }

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _month = now.month;
    _year = now.year;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _loadFilterOptions();
        _load();
      }
    });
  }

  Future<void> _loadFilterOptions() async {
    final auth = ref.read(authProvider);
    try {
      final cats = await _service.listCategories();
      if (mounted) {
        setState(() {
          _categories = cats.whereType<Map<String, dynamic>>().toList();
        });
      }
    } catch (_) {}

    if (auth.isOwner && widget.staffId == null) {
      try {
        final raw = await _supService.staffList(includeInactive: true);
        final list = (raw is List ? raw : (raw['results'] ?? [])) as List;
        if (mounted) {
          setState(() {
            _staffMembers = list.whereType<Map<String, dynamic>>().toList();
          });
        }
      } catch (_) {}
    }
  }

  void _resetList() {
    setState(() {
      _claims = [];
      _summary = null;
      _hasLoaded = false;
      _selectedIds.clear();
    });
  }

  @override
  void didUpdateWidget(covariant ExpenseListScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.staffId != widget.staffId) {
      _resetList();
      _load();
    }
  }

  String _isoDate(DateTime d) => DateFormat('yyyy-MM-dd').format(d);

  String _shortDate(DateTime d) => DateFormat('d MMM').format(d);

  Map<String, dynamic> _buildQueryParams() {
    final auth = ref.read(authProvider);
    final params = <String, dynamic>{};
    if (_allPending) {
      params['status'] = 'pending';
    } else if (_dateMode == _DateFilterMode.month) {
      params['month'] = _month;
      params['year'] = _year;
    } else if (_dateMode == _DateFilterMode.customRange) {
      final from = _dateFrom;
      final to = _dateTo ?? _dateFrom;
      if (from != null && to != null && _isoDate(from) == _isoDate(to)) {
        params['date'] = _isoDate(from);
      } else {
        if (from != null) params['date_from'] = _isoDate(from);
        if (to != null) params['date_to'] = _isoDate(to);
      }
    }

    final effectiveStaffId =
        auth.isOwner ? (_staffFilterId ?? widget.staffId) : auth.user?.id;
    if (effectiveStaffId != null) params['staff_id'] = effectiveStaffId;
    if (_categoryId != null) params['category_id'] = _categoryId;
    return params;
  }

  Future<void> _load() async {
    if (!mounted) return;
    final version = ++_loadVersion;
    final allPending = _allPending;
    setState(() {
      _loading = true;
      _loadError = null;
    });
    final params = _buildQueryParams();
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
    final fromIso = _dateFrom != null ? _isoDate(_dateFrom!) : null;
    final toIso = (_dateTo ?? _dateFrom) != null
        ? _isoDate(_dateTo ?? _dateFrom!)
        : null;

    final claims = _claims.where((raw) {
      final c = raw as Map;
      if (!_allPending &&
          _statusFilter != 'all' &&
          c['status'] != _statusFilter) {
        return false;
      }
      if (_staffFilterId != null &&
          c['staff'] != null &&
          c['staff'] != _staffFilterId) {
        return false;
      }
      if (_categoryId != null) {
        final items = (c['items'] as List?) ?? const [];
        final hasCat = items.any((item) {
          final m = item as Map;
          return m['category'] == _categoryId ||
              m['category_id'] == _categoryId ||
              (_categoryName != null && m['category_name'] == _categoryName);
        });
        if (!hasCat) return false;
      }
      if (!_allPending &&
          _dateMode == _DateFilterMode.customRange &&
          (fromIso != null || toIso != null)) {
        final claimDate = c['date']?.toString();
        if (claimDate != null && claimDate.isNotEmpty) {
          final dayOnly =
              claimDate.length >= 10 ? claimDate.substring(0, 10) : claimDate;
          if (fromIso != null && dayOnly.compareTo(fromIso) < 0) return false;
          if (toIso != null && dayOnly.compareTo(toIso) > 0) return false;
        }
      }
      return true;
    }).toList();

    claims.sort((a, b) {
      return compareRequests(
        a as Map,
        b as Map,
        pendingFirst: _pendingFirst,
        dateKey: 'date',
      );
    });
    return claims;
  }

  List<({int id, String name})> get _categoryOptions {
    final map = <int, String>{};
    for (final c in _categories) {
      final id = c['id'];
      final name = (c['name'] as String?)?.trim() ?? '';
      if (id is int && name.isNotEmpty) {
        map[id] = name;
      }
    }
    for (final raw in _claims) {
      final items = ((raw as Map)['items'] as List?) ?? const [];
      for (final item in items) {
        final m = item as Map;
        final id = m['category'] ?? m['category_id'];
        final name = (m['category_name'] as String?)?.trim() ?? '';
        if (id is int && name.isNotEmpty) {
          map.putIfAbsent(id, () => name);
        }
      }
    }
    final entries = map.entries
        .map((e) => (id: e.key, name: e.value))
        .toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return entries;
  }

  List<({int id, String name})> get _staffOptions {
    final map = <int, String>{};
    for (final s in _staffMembers) {
      final id = s['id'];
      final full = (s['full_name'] as String?)?.trim();
      final combined =
          '${s['first_name'] ?? ''} ${s['last_name'] ?? ''}'.trim();
      final fallback = (s['username'] as String?)?.trim() ?? '';
      final name = (full != null && full.isNotEmpty)
          ? full
          : (combined.isNotEmpty ? combined : fallback);
      if (id is int && name.isNotEmpty && s['role'] != 'owner') {
        map[id] = name;
      }
    }
    for (final raw in _claims) {
      final c = raw as Map;
      final id = c['staff'];
      final name = (c['staff_name'] as String?)?.trim() ?? '';
      if (id is int && name.isNotEmpty) {
        map.putIfAbsent(id, () => name);
      }
    }
    final entries = map.entries
        .map((e) => (id: e.key, name: e.value))
        .toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return entries;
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
      _summary = null;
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

  String _periodChipLabel() {
    if (_allPending) return 'All pending';
    switch (_dateMode) {
      case _DateFilterMode.month:
        return '${_shortMonths[_month - 1]} $_year';
      case _DateFilterMode.customRange:
        final from = _dateFrom ?? DateTime.now();
        final to = _dateTo ?? from;
        if (_isoDate(from) == _isoDate(to)) {
          return _shortDate(from);
        }
        return '${_shortDate(from)} – ${_shortDate(to)}';
      case _DateFilterMode.allDates:
        return 'All dates';
    }
  }

  Future<void> _openFilterModal() async {
    if (_busy) return;
    final isOwner = ref.read(authProvider).isOwner;
    final showStaffFilter = isOwner && widget.staffId == null;
    final categoryOpts = _categoryOptions;
    final staffOpts = showStaffFilter ? _staffOptions : const <({int id, String name})>[];

    var draftAllPending = _allPending;
    var draftDateMode = _dateMode;
    var draftMonth = _month;
    var draftYear = _year;
    var draftDateFrom = _dateFrom ?? DateTime.now();
    var draftDateTo = _dateTo ?? _dateFrom ?? DateTime.now();
    var draftStatus = _statusFilter;
    int? draftCategoryId = _categoryId;
    String? draftCategoryName = _categoryName;
    int? draftStaffId = _staffFilterId;
    String? draftStaffName = _staffFilterName;
    var draftPendingFirst = _pendingFirst;

    await showResponsiveModal<void>(
      context: context,
      builder: (modalCtx) => StatefulBuilder(
        builder: (modalCtx, setModalState) {
          Future<void> pickDate({required bool isFrom}) async {
            final current = isFrom ? draftDateFrom : draftDateTo;
            final picked = await showDatePicker(
              context: modalCtx,
              initialDate: current,
              firstDate: DateTime(2020),
              lastDate: DateTime(2035),
            );
            if (picked == null) return;
            setModalState(() {
              if (isFrom) {
                draftDateFrom = picked;
                if (draftDateTo.isBefore(picked)) draftDateTo = picked;
              } else {
                draftDateTo = picked;
                if (picked.isBefore(draftDateFrom)) draftDateFrom = picked;
              }
            });
          }

          void resetDraft() {
            final now = DateTime.now();
            setModalState(() {
              draftAllPending = false;
              draftDateMode = _DateFilterMode.month;
              draftMonth = now.month;
              draftYear = now.year;
              draftDateFrom = now;
              draftDateTo = now;
              draftStatus = 'all';
              draftCategoryId = null;
              draftCategoryName = null;
              draftStaffId = null;
              draftStaffName = null;
              draftPendingFirst = true;
            });
          }

          void applyAndClose() {
            final now = DateTime.now();
            final nextAllPending = draftAllPending;
            final nextDateMode =
                nextAllPending ? _DateFilterMode.month : draftDateMode;
            final nextMonth = nextAllPending ? now.month : draftMonth;
            final nextYear = nextAllPending ? now.year : draftYear;
            final nextDateFrom =
                nextDateMode == _DateFilterMode.customRange ? draftDateFrom : null;
            final nextDateTo =
                nextDateMode == _DateFilterMode.customRange ? draftDateTo : null;

            final needsReload = _allPending != nextAllPending ||
                _dateMode != nextDateMode ||
                _month != nextMonth ||
                _year != nextYear ||
                _dateFrom != nextDateFrom ||
                _dateTo != nextDateTo ||
                _categoryId != draftCategoryId ||
                _staffFilterId != draftStaffId;

            setState(() {
              _allPending = nextAllPending;
              _dateMode = nextDateMode;
              _month = nextMonth;
              _year = nextYear;
              _dateFrom = nextDateFrom;
              _dateTo = nextDateTo;
              _statusFilter = nextAllPending ? 'all' : draftStatus;
              _categoryId = draftCategoryId;
              _categoryName = draftCategoryName;
              _staffFilterId = draftStaffId;
              _staffFilterName = draftStaffName;
              _pendingFirst = draftPendingFirst;
              _selectedIds.clear();
            });
            Navigator.of(modalCtx).pop();
            if (needsReload) {
              _resetList();
              _load();
            }
          }

          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Modal Header
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 12, 10),
                child: Row(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: AppColors.primaryLight,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(
                        Icons.tune_rounded,
                        size: 18,
                        color: AppColors.primary,
                      ),
                    ),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text(
                        'Filter Expenses',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: AppColors.text,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close filters',
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () => Navigator.of(modalCtx).pop(),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: AppColors.border),

              // Modal Body
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // View Scope
                      const _ModalSectionLabel('View'),
                      const SizedBox(height: 8),
                      _ScopeSwitcher(
                        allPending: draftAllPending,
                        enabled: true,
                        onChanged: (pendingOnly) {
                          final now = DateTime.now();
                          setModalState(() {
                            draftAllPending = pendingOnly;
                            if (!pendingOnly) {
                              draftDateMode = _DateFilterMode.month;
                              draftMonth = now.month;
                              draftYear = now.year;
                              draftStatus = 'all';
                            }
                          });
                        },
                      ),

                      if (!draftAllPending) ...[
                        const SizedBox(height: 18),
                        const _ModalSectionLabel('Date'),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            _modalChip(
                              label: 'Month',
                              selected: draftDateMode == _DateFilterMode.month,
                              onTap: () => setModalState(
                                () => draftDateMode = _DateFilterMode.month,
                              ),
                            ),
                            _modalChip(
                              label: 'Date range',
                              selected:
                                  draftDateMode == _DateFilterMode.customRange,
                              onTap: () => setModalState(
                                () => draftDateMode = _DateFilterMode.customRange,
                              ),
                            ),
                            _modalChip(
                              label: 'All dates',
                              selected:
                                  draftDateMode == _DateFilterMode.allDates,
                              onTap: () => setModalState(
                                () => draftDateMode = _DateFilterMode.allDates,
                              ),
                            ),
                          ],
                        ),
                        if (draftDateMode == _DateFilterMode.month) ...[
                          const SizedBox(height: 10),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: AppColors.border),
                              ),
                              child: MonthNavigator(
                                month: draftMonth,
                                year: draftYear,
                                enabled: true,
                                onChanged: (d) => setModalState(() {
                                  draftMonth = d.month;
                                  draftYear = d.year;
                                }),
                              ),
                            ),
                          ),
                        ] else if (draftDateMode ==
                            _DateFilterMode.customRange) ...[
                          const SizedBox(height: 10),
                          LayoutBuilder(
                            builder: (ctx, c) {
                              final fromBtn = _DatePickerField(
                                label: 'From date',
                                date: draftDateFrom,
                                onTap: () => pickDate(isFrom: true),
                              );
                              final toBtn = _DatePickerField(
                                label: 'To date',
                                date: draftDateTo,
                                onTap: () => pickDate(isFrom: false),
                              );
                              if (c.maxWidth < 340) {
                                return Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    fromBtn,
                                    const SizedBox(height: 8),
                                    toBtn,
                                  ],
                                );
                              }
                              return Row(
                                children: [
                                  Expanded(child: fromBtn),
                                  const SizedBox(width: 10),
                                  Expanded(child: toBtn),
                                ],
                              );
                            },
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              ActionChip(
                                label: const Text('Today'),
                                onPressed: () {
                                  final now = DateTime.now();
                                  setModalState(() {
                                    draftDateFrom = now;
                                    draftDateTo = now;
                                  });
                                },
                              ),
                              ActionChip(
                                label: const Text('Last 7 days'),
                                onPressed: () {
                                  final now = DateTime.now();
                                  setModalState(() {
                                    draftDateFrom =
                                        now.subtract(const Duration(days: 6));
                                    draftDateTo = now;
                                  });
                                },
                              ),
                            ],
                          ),
                        ] else ...[
                          const SizedBox(height: 8),
                          const Text(
                            'Showing claims across all dates.',
                            style: TextStyle(
                              fontSize: 12,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],

                        const SizedBox(height: 18),
                        const _ModalSectionLabel('Status'),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            _modalChip(
                              label: 'All',
                              selected: draftStatus == 'all',
                              onTap: () =>
                                  setModalState(() => draftStatus = 'all'),
                            ),
                            _modalChip(
                              label: 'Pending',
                              selected: draftStatus == 'pending',
                              color: const Color(0xFFD97706),
                              onTap: () =>
                                  setModalState(() => draftStatus = 'pending'),
                            ),
                            _modalChip(
                              label: 'Approved',
                              selected: draftStatus == 'approved',
                              color: AppColors.success,
                              onTap: () =>
                                  setModalState(() => draftStatus = 'approved'),
                            ),
                            _modalChip(
                              label: 'Rejected',
                              selected: draftStatus == 'rejected',
                              color: AppColors.danger,
                              onTap: () =>
                                  setModalState(() => draftStatus = 'rejected'),
                            ),
                          ],
                        ),
                      ],

                      const SizedBox(height: 18),
                      const _ModalSectionLabel('Category'),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<int?>(
                        isExpanded: true,
                        initialValue: categoryOpts.any((o) => o.id == draftCategoryId)
                            ? draftCategoryId
                            : null,
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.category_outlined, size: 18),
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 12,
                          ),
                        ),
                        items: [
                          const DropdownMenuItem<int?>(
                            value: null,
                            child: Text('All categories'),
                          ),
                          ...categoryOpts.map(
                            (o) => DropdownMenuItem<int?>(
                              value: o.id,
                              child: Text(
                                o.name,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ],
                        onChanged: (val) => setModalState(() {
                          draftCategoryId = val;
                          draftCategoryName = val == null
                              ? null
                              : categoryOpts
                                  .firstWhere((o) => o.id == val)
                                  .name;
                        }),
                      ),

                      if (showStaffFilter) ...[
                        const SizedBox(height: 18),
                        const _ModalSectionLabel('Staff'),
                        const SizedBox(height: 8),
                        DropdownButtonFormField<int?>(
                          isExpanded: true,
                          initialValue: staffOpts.any((o) => o.id == draftStaffId)
                              ? draftStaffId
                              : null,
                          decoration: const InputDecoration(
                            prefixIcon: Icon(Icons.person_outline, size: 18),
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 12,
                            ),
                          ),
                          items: [
                            const DropdownMenuItem<int?>(
                              value: null,
                              child: Text('All staff'),
                            ),
                            ...staffOpts.map(
                              (o) => DropdownMenuItem<int?>(
                                value: o.id,
                                child: Text(
                                  o.name,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ],
                          onChanged: (val) => setModalState(() {
                            draftStaffId = val;
                            draftStaffName = val == null
                                ? null
                                : staffOpts
                                    .firstWhere((o) => o.id == val)
                                    .name;
                          }),
                        ),
                      ],

                      const SizedBox(height: 18),
                      const _ModalSectionLabel('Sort order'),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _modalChip(
                            label: 'Pending first',
                            selected: draftPendingFirst,
                            onTap: () =>
                                setModalState(() => draftPendingFirst = true),
                          ),
                          _modalChip(
                            label: 'Newest first',
                            selected: !draftPendingFirst,
                            onTap: () =>
                                setModalState(() => draftPendingFirst = false),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),

              // Modal Footer
              const Divider(height: 1, color: AppColors.border),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: resetDraft,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.textSecondary,
                          side: const BorderSide(color: AppColors.border),
                        ),
                        child: const Text('Reset'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 2,
                      child: FilledButton(
                        onPressed: applyAndClose,
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          foregroundColor: Colors.white,
                        ),
                        child: const Text('Apply Filters'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _modalChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
    Color? color,
  }) {
    final active = color ?? AppColors.primary;
    return ChoiceChip(
      selected: selected,
      selectedColor: active,
      backgroundColor: AppColors.grayLight,
      side: BorderSide(color: selected ? active : AppColors.border),
      shape: const StadiumBorder(),
      showCheckmark: false,
      label: Text(label),
      labelStyle: TextStyle(
        fontSize: 12,
        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
        color: selected ? Colors.white : AppColors.textSecondary,
      ),
      onSelected: (_) => onTap(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isOwner = ref.watch(authProvider).isOwner;
    final visibleClaims = _filteredClaims;

    return Scaffold(
      backgroundColor: AppColors.grayLight,
      appBar: AppBar(
        title: const Text('Expenses'),
        actions: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              IconButton(
                tooltip: 'Filters',
                icon: Icon(
                  Icons.tune_rounded,
                  color: _activeFilterCount > 0 ? AppColors.primary : null,
                ),
                onPressed: _busy ? null : _openFilterModal,
              ),
              if (_activeFilterCount > 0)
                Positioned(
                  right: 10,
                  top: 10,
                  child: Container(
                    width: 8,
                    height: 8,
                    decoration: const BoxDecoration(
                      color: AppColors.primary,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
            ],
          ),
          if (isOwner)
            IconButton(
              tooltip: 'Expense Categories',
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
              : AppPageContent(
                  maxWidth: 960,
                  child: RefreshIndicator(
                    onRefresh: () async {
                      if (!_busy) await _load();
                    },
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_loading) const LinearProgressIndicator(),
                        if (_loadError != null)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                            child: Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color:
                                      AppColors.danger.withValues(alpha: 0.35),
                                ),
                              ),
                              child: Wrap(
                                spacing: 12,
                                runSpacing: 8,
                                alignment: WrapAlignment.spaceBetween,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    _loadError!,
                                    style: const TextStyle(
                                      color: AppColors.danger,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                  TextButton(
                                    onPressed: _loading || _busy ? null : _load,
                                    child: const Text('Retry'),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        // Compact active filter bar (tapping opens popup modal)
                        _buildFilterStrip(),
                        Expanded(
                          child: ListView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                            children: [
                              if (_allPending && _hasLoaded)
                                Container(
                                  margin: const EdgeInsets.only(bottom: 12),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 11,
                                  ),
                                  decoration: BoxDecoration(
                                    color: AppColors.primaryLight,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: AppColors.primary
                                          .withValues(alpha: 0.2),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      const Icon(
                                        Icons.hourglass_top_rounded,
                                        size: 18,
                                        color: AppColors.primary,
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(
                                          '${visibleClaims.length} pending across all months • '
                                          '${formatCurrency(visibleClaims.fold<double>(0, (sum, c) => sum + parseDouble(c['total_amount'])))}',
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w600,
                                            fontSize: 13,
                                            color: AppColors.primaryDark,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              if (_summary != null) _summaryCard(),
                              if (isOwner && _visiblePending.isNotEmpty)
                                Container(
                                  margin: const EdgeInsets.only(top: 12),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: _selectedIds.isNotEmpty
                                          ? AppColors.primary
                                          : AppColors.border,
                                    ),
                                  ),
                                  child: CheckboxListTile(
                                    controlAffinity:
                                        ListTileControlAffinity.leading,
                                    activeColor: AppColors.primary,
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 2,
                                    ),
                                    title: const Text(
                                      'Select all visible pending',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 14,
                                        color: AppColors.text,
                                      ),
                                    ),
                                    subtitle: Text(
                                      '${_selectedIds.length} selected • ${formatCurrency(_selectedTotal)}',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: AppColors.textSecondary,
                                      ),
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
                                ),
                              const SizedBox(height: 12),
                              if (_claims.isEmpty &&
                                  _hasLoaded &&
                                  _loadError == null)
                                _emptyStateCard(
                                  _allPending
                                      ? 'No pending expenses'
                                      : 'No expenses in this period',
                                )
                              else if (visibleClaims.isEmpty &&
                                  _hasLoaded &&
                                  _loadError == null)
                                _emptyStateCard(
                                  'No matching expenses for selected filters',
                                )
                              else
                                ...visibleClaims.map((c) {
                                  final claim = c as Map<String, dynamic>;
                                  final id = claim['id'] as int;
                                  return _ClaimTile(
                                    claim: claim,
                                    onTap: () => Navigator.of(context).push(
                                      MaterialPageRoute(
                                        builder: (_) =>
                                            ExpenseClaimDetailScreen(
                                          claim: claim,
                                        ),
                                      ),
                                    ),
                                    isOwner: isOwner,
                                    onAction: _handleClaimAction,
                                    busy: _busy || _loading,
                                    action: _actioning[id],
                                    selectMode: isOwner &&
                                        claim['status'] == 'pending',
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
                ),
          if (isOwner && _selectedIds.isNotEmpty)
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: _bulkActioning
                  ? const LinearProgressIndicator()
                  : Container(
                      decoration: const BoxDecoration(
                        color: Colors.white,
                        border: Border(top: BorderSide(color: AppColors.border)),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black12,
                            blurRadius: 10,
                            offset: Offset(0, -3),
                          ),
                        ],
                      ),
                      child: AppPageContent(
                        maxWidth: 960,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                          child: Wrap(
                            spacing: 10,
                            runSpacing: 8,
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                _selectedIds.isEmpty
                                    ? 'Select claims'
                                    : '${_selectedIds.length} selected',
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.text,
                                ),
                              ),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  ElevatedButton.icon(
                                    onPressed: _busy || _loading
                                        ? null
                                        : () => _bulkAction('approved'),
                                    icon: const Icon(
                                      Icons.check_circle_outline,
                                      size: 16,
                                    ),
                                    label: const Text('Approve'),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: AppColors.primary,
                                      foregroundColor: Colors.white,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 14,
                                        vertical: 10,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      textStyle: const TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  ElevatedButton.icon(
                                    onPressed: _busy || _loading
                                        ? null
                                        : () => _bulkAction('rejected'),
                                    icon: const Icon(
                                      Icons.cancel_outlined,
                                      size: 16,
                                    ),
                                    label: const Text('Reject'),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: AppColors.danger,
                                      foregroundColor: Colors.white,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 14,
                                        vertical: 10,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      textStyle: const TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
            ),
        ],
      ),
    );
  }

  Widget _buildFilterStrip() {
    final chips = <Widget>[
      _ActiveFilterPill(
        icon: _allPending
            ? Icons.hourglass_top_rounded
            : Icons.calendar_today_outlined,
        label: _periodChipLabel(),
        highlighted: _allPending || _dateMode != _DateFilterMode.month,
        onTap: _busy ? null : _openFilterModal,
      ),
      if (!_allPending && _statusFilter != 'all')
        _ActiveFilterPill(
          label: capitalize(_statusFilter),
          highlighted: true,
          onTap: _busy ? null : _openFilterModal,
          onClear: () => setState(() {
            _statusFilter = 'all';
            _selectedIds.clear();
          }),
        ),
      if (_categoryName != null)
        _ActiveFilterPill(
          label: _categoryName!,
          highlighted: true,
          onTap: _busy ? null : _openFilterModal,
          onClear: () {
            setState(() {
              _categoryId = null;
              _categoryName = null;
              _selectedIds.clear();
            });
            _resetList();
            _load();
          },
        ),
      if (_staffFilterName != null)
        _ActiveFilterPill(
          label: _staffFilterName!,
          highlighted: true,
          onTap: _busy ? null : _openFilterModal,
          onClear: () {
            setState(() {
              _staffFilterId = null;
              _staffFilterName = null;
              _selectedIds.clear();
            });
            _resetList();
            _load();
          },
        ),
    ];

    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (var i = 0; i < chips.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              chips[i],
            ],
          ],
        ),
      ),
    );
  }

  Widget _emptyStateCard(String message) {
    return Container(
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 36),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: const BoxDecoration(
              color: AppColors.primaryLight,
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.receipt_long_outlined,
              color: AppColors.primary,
              size: 24,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  Widget _summaryCard() {
    final total = parseDouble(_summary!['approved']) +
        parseDouble(_summary!['pending']) +
        parseDouble(_summary!['rejected']);
    final approved = _summary!['approved'] ?? 0;
    final pending = _summary!['pending'] ?? 0;
    final claimsCount = _summary!['total_claims'] ?? _claims.length;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppColors.primary, AppColors.primaryDark],
        ),
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: AppColors.primary.withValues(alpha: 0.18),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth >= 560) {
            return Row(
              children: [
                _desktopSummaryTile(
                  'Total ($claimsCount)',
                  formatCurrency(total),
                  Icons.account_balance_wallet_outlined,
                ),
                const SizedBox(width: 12),
                _desktopSummaryTile(
                  'Approved',
                  formatCurrency(parseDouble(approved)),
                  Icons.check_circle_outline_rounded,
                ),
                const SizedBox(width: 12),
                _desktopSummaryTile(
                  'Pending',
                  formatCurrency(parseDouble(pending)),
                  Icons.hourglass_top_rounded,
                ),
              ],
            );
          }

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Flexible(
                    child: Text(
                      'Total Expenses',
                      style: TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '$claimsCount claims',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerLeft,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    formatCurrency(total),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Divider(
                  height: 1,
                  color: Colors.white.withValues(alpha: 0.16),
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.11),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: _mobileMetric(
                        'Approved',
                        formatCurrency(parseDouble(approved)),
                      ),
                    ),
                    Container(
                      width: 1,
                      height: 30,
                      margin: const EdgeInsets.symmetric(horizontal: 10),
                      color: Colors.white.withValues(alpha: 0.18),
                    ),
                    Expanded(
                      child: _mobileMetric(
                        'Pending',
                        formatCurrency(parseDouble(pending)),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _desktopSummaryTile(String label, String value, IconData icon) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 14, color: Colors.white70),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                value,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _mobileMetric(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: const TextStyle(
            color: Colors.white70,
            fontSize: 11,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 3),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w800,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}

class _ActiveFilterPill extends StatelessWidget {
  final IconData? icon;
  final String label;
  final bool highlighted;
  final VoidCallback? onTap;
  final VoidCallback? onClear;

  const _ActiveFilterPill({
    this.icon,
    required this.label,
    required this.highlighted,
    this.onTap,
    this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Container(
          padding: EdgeInsets.fromLTRB(
            11,
            6,
            onClear != null ? 6 : 11,
            6,
          ),
          decoration: BoxDecoration(
            color: highlighted
                ? AppColors.primaryLight.withValues(alpha: 0.7)
                : AppColors.grayLight,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: highlighted
                  ? AppColors.primary.withValues(alpha: 0.35)
                  : AppColors.border,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(
                  icon,
                  size: 13,
                  color:
                      highlighted ? AppColors.primary : AppColors.textSecondary,
                ),
                const SizedBox(width: 5),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color:
                      highlighted ? AppColors.primaryDark : AppColors.text,
                ),
              ),
              if (onClear != null) ...[
                const SizedBox(width: 4),
                GestureDetector(
                  onTap: onClear,
                  child: const Padding(
                    padding: EdgeInsets.all(2),
                    child: Icon(
                      Icons.close_rounded,
                      size: 14,
                      color: AppColors.primaryDark,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ModalSectionLabel extends StatelessWidget {
  final String text;
  const _ModalSectionLabel(this.text);

  @override
  Widget build(BuildContext context) => Text(
        text,
        style: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: AppColors.text,
        ),
      );
}

class _DatePickerField extends StatelessWidget {
  final String label;
  final DateTime date;
  final VoidCallback onTap;

  const _DatePickerField({
    required this.label,
    required this.date,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.grayLight,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(
          children: [
            const Icon(
              Icons.calendar_today_outlined,
              size: 16,
              color: AppColors.primary,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: const TextStyle(
                      fontSize: 10,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  Text(
                    DateFormat('d MMM y').format(date),
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppColors.text,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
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
    final status = claim['status'] as String?;
    final isPending = status == 'pending';
    final statusColor = _statusColor(status);
    final amountText = formatCurrency(
      parseDouble(claim['total_amount'] ?? claim['amount']),
    );
    final itemCount = (claim['items'] as List?)?.length ?? 0;
    final title = ((claim['items'] as List?)?.isNotEmpty == true
            ? (claim['items'] as List).first['category_name'] as String?
            : null) ??
        claim['remarks'] as String? ??
        'Expense';

    final statusPill = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: statusColor.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: statusColor.withValues(alpha: 0.28)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: statusColor,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 5),
          Text(
            capitalize(status ?? 'pending'),
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: statusColor,
            ),
          ),
        ],
      ),
    );

    final amountWidget = Text(
      amountText,
      style: const TextStyle(
        fontWeight: FontWeight.w800,
        fontSize: 17,
        color: AppColors.text,
        fontFeatures: [FontFeature.tabularFigures()],
      ),
    );

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: isSelected
            ? AppColors.primaryLight.withValues(alpha: 0.35)
            : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isSelected ? AppColors.primary : AppColors.border,
          width: isSelected ? 1.5 : 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: busy ? null : onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final textScale = MediaQuery.textScalerOf(context).scale(1);
                final compactHeader = constraints.maxWidth < 380 ||
                    (textScale > 1.35 && constraints.maxWidth < 480);
                final stackMobileActions =
                    constraints.maxWidth < 440 && textScale <= 1.35;

                final leadingInfo = Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (selectMode)
                      Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: Checkbox(
                          value: isSelected,
                          onChanged:
                              onSelect == null ? null : (_) => onSelect!(),
                          activeColor: AppColors.primary,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                        ),
                      ),
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: AppColors.primaryLight,
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: const Icon(
                        Icons.receipt_long_outlined,
                        color: AppColors.primary,
                        size: 21,
                      ),
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                              color: AppColors.text,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 10,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (claim['staff_name'] != null && isOwner)
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.person_outline_rounded,
                                      size: 13,
                                      color: AppColors.textSecondary,
                                    ),
                                    const SizedBox(width: 4),
                                    Flexible(
                                      child: Text(
                                        claim['staff_name'] as String,
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w500,
                                          color: AppColors.textSecondary,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              if (claim['date'] != null)
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.calendar_today_outlined,
                                      size: 12,
                                      color: AppColors.textSecondary,
                                    ),
                                    const SizedBox(width: 4),
                                    Flexible(
                                      child: Text(
                                        formatDate(claim['date'] as String),
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: AppColors.textSecondary,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                );

                final approveBtn = FilledButton.icon(
                  onPressed: busy
                      ? null
                      : () => onAction(claim['id'] as int, 'approved'),
                  icon: const Icon(Icons.check_circle_outline, size: 16),
                  label: const Text('Approve'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    minimumSize: const Size(0, 38),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                );

                final rejectBtn = OutlinedButton.icon(
                  onPressed: busy
                      ? null
                      : () => onAction(claim['id'] as int, 'rejected'),
                  icon: const Icon(Icons.cancel_outlined, size: 16),
                  label: const Text('Reject'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.danger,
                    side: BorderSide(
                      color: AppColors.danger.withValues(alpha: 0.45),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    minimumSize: const Size(0, 38),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                );

                final editBtn = OutlinedButton.icon(
                  onPressed:
                      onEdit == null ? null : () => onEdit!(claim),
                  icon: const Icon(Icons.edit_outlined, size: 16),
                  label: const Text('Edit Claim'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.primary,
                    side: const BorderSide(color: AppColors.primary),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    minimumSize: const Size(0, 38),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                );

                final detailsRow = Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.list_alt_rounded,
                      size: 15,
                      color: AppColors.textSecondary,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        '$itemCount items · View details',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 2),
                    const Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: AppColors.textSecondary,
                    ),
                  ],
                );

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (action != null) ...[
                      const LinearProgressIndicator(),
                      const SizedBox(height: 6),
                      Text(
                        action == 'approved' ? 'Approving…' : 'Rejecting…',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppColors.primary,
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    if (compactHeader) ...[
                      leadingInfo,
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 10,
                        runSpacing: 6,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [amountWidget, statusPill],
                      ),
                    ] else
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: leadingInfo),
                          const SizedBox(width: 12),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              amountWidget,
                              const SizedBox(height: 6),
                              statusPill,
                            ],
                          ),
                        ],
                      ),
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 11),
                      child: Divider(height: 1, color: AppColors.border),
                    ),
                    if (stackMobileActions && isOwner && isPending) ...[
                      detailsRow,
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(child: approveBtn),
                          const SizedBox(width: 10),
                          Expanded(child: rejectBtn),
                        ],
                      ),
                    ] else if (stackMobileActions &&
                        !isOwner &&
                        isPending &&
                        onEdit != null) ...[
                      detailsRow,
                      const SizedBox(height: 10),
                      SizedBox(width: double.infinity, child: editBtn),
                    ] else
                      Wrap(
                        spacing: 12,
                        runSpacing: 10,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          detailsRow,
                          if (isOwner && isPending)
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [approveBtn, rejectBtn],
                            )
                          else if (!isOwner && isPending && onEdit != null)
                            editBtn,
                        ],
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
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
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppColors.grayLight,
        borderRadius: BorderRadius.circular(12),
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
          padding: const EdgeInsets.symmetric(vertical: 9),
          decoration: BoxDecoration(
            color: isActive ? AppColors.primary : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
            boxShadow: isActive
                ? [
                    BoxShadow(
                      color: AppColors.primary.withValues(alpha: 0.2),
                      blurRadius: 6,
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
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
