import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:printing/printing.dart';
import '../../core/constants/app_colors.dart';
import '../../core/network/api_client.dart';
import '../../providers/auth_provider.dart';
import '../../services/supervisor_service.dart';
import '../../utils/reports_pdf.dart';

class ReportsScreen extends ConsumerStatefulWidget {
  const ReportsScreen({super.key});

  @override
  ConsumerState<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends ConsumerState<ReportsScreen> {
  final _supService = SupervisorService();
  List<Map<String, dynamic>> _staffList = [];

  // Which report is currently generating (null = idle)
  String? _loading;

  // ── Doctor Visits state ───────────────────────────────────────────────────
  DateTime _dvFrom = DateTime.now().subtract(const Duration(days: 30));
  DateTime _dvTo = DateTime.now();
  List<int> _dvStaffIds = [];
  String _dvStaffName = 'All Staff';

  // ── Expenses state ────────────────────────────────────────────────────────
  DateTime _exFrom = DateTime.now().subtract(const Duration(days: 30));
  DateTime _exTo = DateTime.now();
  List<int> _exStaffIds = [];
  String _exStaffName = 'All Staff';
  String? _exStatus; // null = all

  // ── Salary state (owner only) ─────────────────────────────────────────────
  int _saMonth = DateTime.now().month;
  int _saYear = DateTime.now().year;
  List<int> _saStaffIds = [];
  String _saStaffName = 'All Staff';

  // ── Samples Given state ───────────────────────────────────────────────────
  DateTime _sgFrom = DateTime.now().subtract(const Duration(days: 30));
  DateTime _sgTo = DateTime.now();
  List<int> _sgStaffIds = [];
  String _sgStaffName = 'All Staff';
  String? _sgStatus; // null = all, 'given', 'pending', 'approved', 'rejected'

  // ── Doctor List state ─────────────────────────────────────────────────────
  List<int> _dlStaffIds = [];
  String _dlStaffName = 'All Staff';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadStaff();
    });
  }

  Future<void> _loadStaff() async {
    try {
      // Reports include historical records, so keep deactivated staff filterable.
      final data = await _supService.staffList(includeInactive: true);
      final list = (data is List ? data : (data['results'] ?? [])) as List;
      if (mounted) {
        setState(() => _staffList = list.cast<Map<String, dynamic>>());
      }
    } catch (_) {}
  }

  // ─── Helpers ──────────────────────────────────────────────────────────────

  String _fmt(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  String _fmtDisplay(DateTime d) {
    const months = [
      '',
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
    return '${d.day} ${months[d.month]} ${d.year}';
  }

  String _fmtShortRange(DateTime from, DateTime to) {
    const months = [
      '',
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
    return '${from.day} ${months[from.month]} – ${to.day} ${months[to.month]}';
  }

  String _periodLabel(DateTime from, DateTime to) =>
      '${_fmtDisplay(from)} – ${_fmtDisplay(to)}';

  String _monthName(int m) {
    const months = [
      '',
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
    return months[m];
  }

  String _statusDisplay(String? status) {
    return switch (status) {
      'given' => 'Given',
      'pending' => 'Pending',
      'approved' => 'Approved',
      'rejected' => 'Rejected',
      _ => 'All Statuses',
    };
  }

  Future<void> _pickDate(
    DateTime current,
    void Function(DateTime) onPick,
  ) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
    );
    if (picked != null && mounted) setState(() => onPick(picked));
  }

  Future<void> _pickStaff({
    required List<int> currentIds,
    required String currentName,
    required void Function(List<int> ids, String name) onSelect,
  }) async {
    final ctrl = TextEditingController();
    final List<int> chosen = List.from(currentIds);

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) {
          final q = ctrl.text.toLowerCase();
          final filtered = [
            {'id': null, 'full_name': 'All Staff'},
            ..._staffList,
          ].where((s) {
            if (q.isEmpty) return true;
            final name =
                s['full_name'] as String? ?? s['username'] as String? ?? '';
            return name.toLowerCase().contains(q);
          }).toList();

          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(ctx).viewInsets.bottom,
            ),
            child: SizedBox(
              height: MediaQuery.of(ctx).size.height * 0.6,
              child: Column(
                children: [
                  Container(
                    width: 40,
                    height: 4,
                    margin: const EdgeInsets.symmetric(vertical: 12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFD1D5DB),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: TextField(
                      controller: ctrl,
                      autofocus: true,
                      decoration: InputDecoration(
                        hintText: 'Search staff...',
                        prefixIcon: const Icon(Icons.search, size: 20),
                        filled: true,
                        fillColor: const Color(0xFFF3F4F6),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide.none,
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          vertical: 10,
                          horizontal: 12,
                        ),
                      ),
                      onChanged: (_) => setModal(() {}),
                    ),
                  ),
                  Expanded(
                    child: ListView.builder(
                      itemCount: filtered.length,
                      itemBuilder: (_, i) {
                        final s = filtered[i];
                        final id = s['id'] as int?;
                        final name = s['full_name'] as String? ??
                            s['username'] as String? ??
                            '—';
                        final isInactive = s['is_active'] == false;
                        final sel =
                            id == null ? chosen.isEmpty : chosen.contains(id);
                        return ListTile(
                          title: Text(
                            name,
                            style: TextStyle(
                              fontWeight:
                                  sel ? FontWeight.w700 : FontWeight.normal,
                              color: sel ? AppColors.primary : AppColors.text,
                            ),
                          ),
                          subtitle: isInactive
                              ? const Text('Deactivated — historical data')
                              : null,
                          trailing: sel
                              ? const Icon(
                                  Icons.check,
                                  color: AppColors.primary,
                                  size: 18,
                                )
                              : null,
                          onTap: () {
                            setModal(() {
                              if (id == null) {
                                chosen.clear();
                              } else if (chosen.contains(id)) {
                                chosen.remove(id);
                              } else {
                                chosen.add(id);
                              }
                            });
                          },
                        );
                      },
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(16.0),
                    child: SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: () {
                          String cName = 'All Staff';
                          if (chosen.isNotEmpty) {
                            if (chosen.length == 1) {
                              final st = _staffList.firstWhere(
                                (element) => element['id'] == chosen.first,
                                orElse: () => {},
                              );
                              cName = st['full_name'] as String? ??
                                  st['username'] as String? ??
                                  'Selected (1)';
                            } else {
                              cName = 'Selected (${chosen.length})';
                            }
                          }
                          Navigator.of(ctx).pop();
                          setState(() => onSelect(chosen, cName));
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        child: const Text('Apply Selection'),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    ctrl.dispose();
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  // ─── Generate actions ─────────────────────────────────────────────────────

  Future<void> _generateDoctorVisits() async {
    if (_loading != null) return;
    final staffLabel = _dvStaffName;
    final periodLabel = _periodLabel(_dvFrom, _dvTo);
    setState(() => _loading = 'dv');
    try {
      final res = await ApiClient.instance.get(
        '/reports/doctor-visits/',
        queryParameters: {
          'start_date': _fmt(_dvFrom),
          'end_date': _fmt(_dvTo),
          if (_dvStaffIds.isNotEmpty) 'staff_ids': _dvStaffIds.join(','),
        },
      );
      final data = res.data as Map<String, dynamic>;
      final rows = data['rows'] as List? ?? [];

      await printDoctorVisitsReport(
        staffLabel: staffLabel,
        periodLabel: periodLabel,
        totalVisits: data['total_visits'] as int? ?? 0,
        rows: rows,
      );
    } catch (e) {
      _snack('Error: $e');
    } finally {
      if (mounted) setState(() => _loading = null);
    }
  }

  Future<void> _generateExpenses() async {
    if (_loading != null) return;
    setState(() => _loading = 'ex');
    try {
      final res = await ApiClient.instance.get(
        '/reports/expenses/',
        queryParameters: {
          'start_date': _fmt(_exFrom),
          'end_date': _fmt(_exTo),
          if (_exStaffIds.isNotEmpty) 'staff_ids': _exStaffIds.join(','),
          if (_exStatus != null) 'status': _exStatus,
        },
      );
      final data = res.data as Map<String, dynamic>;
      await printExpenseReport(
        staffLabel: _exStaffName,
        periodLabel: _periodLabel(_exFrom, _exTo),
        totalClaims: data['total_claims'] as int? ?? 0,
        totalAmount: (data['total_amount'] as num?)?.toDouble() ?? 0.0,
        rows: data['rows'] as List? ?? [],
      );
    } catch (e) {
      _snack('Error: $e');
    } finally {
      if (mounted) setState(() => _loading = null);
    }
  }

  Future<void> _generateExpensesZip() async {
    if (_loading != null) return;
    setState(() => _loading = 'ex_zip');
    try {
      final res = await ApiClient.instance.get(
        '/reports/expenses/zip/',
        queryParameters: {
          'start_date': _fmt(_exFrom),
          'end_date': _fmt(_exTo),
          if (_exStaffIds.isNotEmpty) 'staff_ids': _exStaffIds.join(','),
          if (_exStatus != null) 'status': _exStatus,
        },
        options: Options(responseType: ResponseType.bytes),
      );

      final bytes = Uint8List.fromList(res.data as List<int>);
      final filename =
          'Expense_Slips_${_periodLabel(_exFrom, _exTo).replaceAll(' ', '_')}.zip';

      await Printing.sharePdf(bytes: bytes, filename: filename);
    } catch (e) {
      _snack('Error downloading ZIP: $e');
    } finally {
      if (mounted) setState(() => _loading = null);
    }
  }

  Future<void> _generateDoctorList() async {
    if (_loading != null) return;
    setState(() => _loading = 'dl');
    try {
      final res = await ApiClient.instance.get(
        '/reports/doctor-list/',
        queryParameters: {
          if (_dlStaffIds.isNotEmpty) 'staff_ids': _dlStaffIds.join(','),
        },
      );
      final data = res.data as Map<String, dynamic>;
      await printDoctorListReport(
        staffLabel: _dlStaffName,
        rows: data['rows'] as List? ?? [],
      );
    } catch (e) {
      _snack('Error: $e');
    } finally {
      if (mounted) setState(() => _loading = null);
    }
  }

  Future<void> _generateSalary() async {
    if (_loading != null) return;
    setState(() => _loading = 'sa');
    try {
      final res = await ApiClient.instance.get(
        '/reports/salary/',
        queryParameters: {
          'month': _saMonth,
          'year': _saYear,
          if (_saStaffIds.isNotEmpty) 'staff_ids': _saStaffIds.join(','),
        },
      );
      final data = res.data as Map<String, dynamic>;
      await printSalaryReport(
        staffLabel: _saStaffName,
        periodLabel: '${_monthName(_saMonth)} $_saYear',
        totalNetSalary: (data['total_net_salary'] as num?)?.toDouble() ?? 0.0,
        rows: data['rows'] as List? ?? [],
      );
    } catch (e) {
      _snack('Error: $e');
    } finally {
      if (mounted) setState(() => _loading = null);
    }
  }

  Future<void> _generateSamplesGiven() async {
    if (_loading != null) return;
    setState(() => _loading = 'sg');
    try {
      final res = await ApiClient.instance.get(
        '/reports/samples-given/',
        queryParameters: {
          'start_date': _fmt(_sgFrom),
          'end_date': _fmt(_sgTo),
          if (_sgStaffIds.isNotEmpty) 'staff_ids': _sgStaffIds.join(','),
          if (_sgStatus != null) 'status': _sgStatus,
        },
      );
      final data = res.data as Map<String, dynamic>;
      await printSamplesGivenReport(
        staffLabel: _sgStaffName,
        periodLabel: _periodLabel(_sgFrom, _sgTo),
        totalQuantity: data['total_quantity'] as int? ?? 0,
        rows: data['rows'] as List? ?? [],
      );
    } catch (e) {
      _snack('Error: $e');
    } finally {
      if (mounted) setState(() => _loading = null);
    }
  }

  // ─── Month / Year pickers ─────────────────────────────────────────────────

  Future<void> _pickMonth() async {
    const months = [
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
    await showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 40,
            height: 4,
            margin: const EdgeInsets.symmetric(vertical: 12),
            decoration: BoxDecoration(
              color: const Color(0xFFD1D5DB),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text(
              'Select Month',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
          ),
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: 12,
              itemBuilder: (_, i) {
                final sel = _saMonth == i + 1;
                return ListTile(
                  title: Text(
                    months[i],
                    style: TextStyle(
                      color: sel ? AppColors.primary : AppColors.text,
                      fontWeight: sel ? FontWeight.w700 : FontWeight.normal,
                    ),
                  ),
                  trailing: sel
                      ? const Icon(
                          Icons.check,
                          color: AppColors.primary,
                          size: 18,
                        )
                      : null,
                  onTap: () {
                    setState(() => _saMonth = i + 1);
                    Navigator.of(ctx).pop();
                  },
                );
              },
            ),
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }

  Future<void> _pickYear() async {
    final now = DateTime.now().year;
    final years = List.generate(5, (i) => now - i);
    await showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 40,
            height: 4,
            margin: const EdgeInsets.symmetric(vertical: 12),
            decoration: BoxDecoration(
              color: const Color(0xFFD1D5DB),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text(
              'Select Year',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
          ),
          ...years.map((y) {
            final sel = _saYear == y;
            return ListTile(
              title: Text(
                '$y',
                style: TextStyle(
                  color: sel ? AppColors.primary : AppColors.text,
                  fontWeight: sel ? FontWeight.w700 : FontWeight.normal,
                ),
              ),
              trailing: sel
                  ? const Icon(Icons.check, color: AppColors.primary, size: 18)
                  : null,
              onTap: () {
                setState(() => _saYear = y);
                Navigator.of(ctx).pop();
              },
            );
          }),
          const SizedBox(height: 16),
        ],
      ),
    );
  }

  // ─── Build ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final isOwner = ref.watch(authProvider).isOwner;

    return Scaffold(
      backgroundColor: AppColors.grayLight,
      appBar: AppBar(title: const Text('Reports')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              // ── Doctor Visits ─────────────────────────────────────────────
              _ReportCard(
                icon: Icons.medical_services_outlined,
                iconColor: AppColors.primary,
                iconBg: AppColors.primaryLight,
                title: 'Doctor Visits',
                subtitle: 'Detailed visit history with location and samples',
                summary: '${_fmtShortRange(_dvFrom, _dvTo)} · $_dvStaffName',
                loading: _loading == 'dv',
                onGenerate: _generateDoctorVisits,
                filters: [
                  _FilterFieldGrid(
                    fields: [
                      _FilterTile(
                        label: 'From',
                        value: _fmtDisplay(_dvFrom),
                        icon: Icons.calendar_today_outlined,
                        onTap: () => _pickDate(_dvFrom, (d) => _dvFrom = d),
                      ),
                      _FilterTile(
                        label: 'To',
                        value: _fmtDisplay(_dvTo),
                        icon: Icons.calendar_today_outlined,
                        onTap: () => _pickDate(_dvTo, (d) => _dvTo = d),
                      ),
                      _StaffField(
                        label: _dvStaffName,
                        selected: _dvStaffIds.isNotEmpty,
                        onTap: () => _pickStaff(
                          currentIds: _dvStaffIds,
                          currentName: _dvStaffName,
                          onSelect: (ids, name) {
                            _dvStaffIds = ids;
                            _dvStaffName = name;
                          },
                        ),
                        onClear: () => setState(() {
                          _dvStaffIds = [];
                          _dvStaffName = 'All Staff';
                        }),
                      ),
                    ],
                  ),
                ],
              ),

              const SizedBox(height: 14),

              // ── Expenses ──────────────────────────────────────────────────
              _ReportCard(
                icon: Icons.receipt_long_outlined,
                iconColor: const Color(0xFFEA580C),
                iconBg: const Color(0xFFFFF7ED),
                title: 'Expenses',
                subtitle: 'Expense claims summary & staff slips',
                summary:
                    '${_fmtShortRange(_exFrom, _exTo)} · $_exStaffName · ${_statusDisplay(_exStatus)}',
                loading: _loading == 'ex',
                loadingSecondary: _loading == 'ex_zip',
                onGenerate: _generateExpenses,
                onSecondaryAction: _generateExpensesZip,
                secondaryLabel: 'Download Staff Slips (ZIP)',
                secondaryIcon: Icons.archive_outlined,
                filters: [
                  _FilterFieldGrid(
                    fields: [
                      _FilterTile(
                        label: 'From',
                        value: _fmtDisplay(_exFrom),
                        icon: Icons.calendar_today_outlined,
                        onTap: () => _pickDate(_exFrom, (d) => _exFrom = d),
                      ),
                      _FilterTile(
                        label: 'To',
                        value: _fmtDisplay(_exTo),
                        icon: Icons.calendar_today_outlined,
                        onTap: () => _pickDate(_exTo, (d) => _exTo = d),
                      ),
                      _StaffField(
                        label: _exStaffName,
                        selected: _exStaffIds.isNotEmpty,
                        onTap: () => _pickStaff(
                          currentIds: _exStaffIds,
                          currentName: _exStaffName,
                          onSelect: (ids, name) {
                            _exStaffIds = ids;
                            _exStaffName = name;
                          },
                        ),
                        onClear: () => setState(() {
                          _exStaffIds = [];
                          _exStaffName = 'All Staff';
                        }),
                      ),
                      _StatusDropdown(
                        value: _exStatus,
                        options: const [
                          (null, 'All Statuses'),
                          ('pending', 'Pending'),
                          ('approved', 'Approved'),
                          ('rejected', 'Rejected'),
                        ],
                        onChanged: (v) => setState(() => _exStatus = v),
                      ),
                    ],
                  ),
                ],
              ),

              const SizedBox(height: 14),

              // ── Salary (owner only) ───────────────────────────────────────
              if (isOwner) ...[
                _ReportCard(
                  icon: Icons.account_balance_wallet_outlined,
                  iconColor: const Color(0xFF059669),
                  iconBg: const Color(0xFFECFDF5),
                  title: 'Salary',
                  subtitle: 'Net salary, attendance & deductions per staff',
                  summary: '${_monthName(_saMonth)} $_saYear · $_saStaffName',
                  loading: _loading == 'sa',
                  onGenerate: _generateSalary,
                  filters: [
                    _FilterFieldGrid(
                      fields: [
                        _FilterTile(
                          label: 'Month',
                          value: _monthName(_saMonth),
                          icon: Icons.calendar_month_outlined,
                          onTap: _pickMonth,
                        ),
                        _FilterTile(
                          label: 'Year',
                          value: '$_saYear',
                          icon: Icons.event_outlined,
                          onTap: _pickYear,
                        ),
                        _StaffField(
                          label: _saStaffName,
                          selected: _saStaffIds.isNotEmpty,
                          onTap: () => _pickStaff(
                            currentIds: _saStaffIds,
                            currentName: _saStaffName,
                            onSelect: (ids, name) {
                              _saStaffIds = ids;
                              _saStaffName = name;
                            },
                          ),
                          onClear: () => setState(() {
                            _saStaffIds = [];
                            _saStaffName = 'All Staff';
                          }),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 14),
              ],

              // ── Doctor List ───────────────────────────────────────────────
              _ReportCard(
                icon: Icons.people_alt_outlined,
                iconColor: const Color(0xFF7C3AED),
                iconBg: const Color(0xFFFAF5FF),
                title: 'Doctor List',
                subtitle: 'Full list of doctors added by staff',
                summary: _dlStaffName,
                loading: _loading == 'dl',
                onGenerate: _generateDoctorList,
                filters: [
                  _FilterFieldGrid(
                    fields: [
                      _StaffField(
                        label: _dlStaffName,
                        selected: _dlStaffIds.isNotEmpty,
                        onTap: () => _pickStaff(
                          currentIds: _dlStaffIds,
                          currentName: _dlStaffName,
                          onSelect: (ids, name) {
                            _dlStaffIds = ids;
                            _dlStaffName = name;
                          },
                        ),
                        onClear: () => setState(() {
                          _dlStaffIds = [];
                          _dlStaffName = 'All Staff';
                        }),
                      ),
                    ],
                  ),
                ],
              ),

              const SizedBox(height: 14),

              // ── Samples Report ────────────────────────────────────────────
              _ReportCard(
                icon: Icons.science_outlined,
                iconColor: const Color(0xFF0D9488),
                iconBg: const Color(0xFFF0FDFA),
                title: 'Samples Report',
                subtitle:
                    'Product samples requested, approved, or given to doctors',
                summary:
                    '${_fmtShortRange(_sgFrom, _sgTo)} · $_sgStaffName · ${_statusDisplay(_sgStatus)}',
                loading: _loading == 'sg',
                onGenerate: _generateSamplesGiven,
                filters: [
                  _FilterFieldGrid(
                    fields: [
                      _FilterTile(
                        label: 'From',
                        value: _fmtDisplay(_sgFrom),
                        icon: Icons.calendar_today_outlined,
                        onTap: () => _pickDate(_sgFrom, (d) => _sgFrom = d),
                      ),
                      _FilterTile(
                        label: 'To',
                        value: _fmtDisplay(_sgTo),
                        icon: Icons.calendar_today_outlined,
                        onTap: () => _pickDate(_sgTo, (d) => _sgTo = d),
                      ),
                      _StaffField(
                        label: _sgStaffName,
                        selected: _sgStaffIds.isNotEmpty,
                        onTap: () => _pickStaff(
                          currentIds: _sgStaffIds,
                          currentName: _sgStaffName,
                          onSelect: (ids, name) {
                            _sgStaffIds = ids;
                            _sgStaffName = name;
                          },
                        ),
                        onClear: () => setState(() {
                          _sgStaffIds = [];
                          _sgStaffName = 'All Staff';
                        }),
                      ),
                      _StatusDropdown(
                        value: _sgStatus,
                        options: const [
                          (null, 'All Statuses'),
                          ('given', 'Given'),
                          ('pending', 'Pending'),
                          ('approved', 'Approved'),
                          ('rejected', 'Rejected'),
                        ],
                        onChanged: (v) => setState(() => _sgStatus = v),
                      ),
                    ],
                  ),
                ],
              ),

              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }
}

// ─── Sub-widgets ───────────────────────────────────────────────────────────────

class _ReportCard extends StatefulWidget {
  final IconData icon;
  final Color iconColor;
  final Color iconBg;
  final String title;
  final String subtitle;
  final String summary;
  final bool loading;
  final bool loadingSecondary;
  final VoidCallback onGenerate;
  final VoidCallback? onSecondaryAction;
  final String? secondaryLabel;
  final IconData? secondaryIcon;
  final List<Widget> filters;

  const _ReportCard({
    required this.icon,
    required this.iconColor,
    required this.iconBg,
    required this.title,
    required this.subtitle,
    required this.summary,
    required this.loading,
    this.loadingSecondary = false,
    required this.onGenerate,
    this.onSecondaryAction,
    this.secondaryLabel,
    this.secondaryIcon,
    required this.filters,
  });

  @override
  State<_ReportCard> createState() => _ReportCardState();
}

class _ReportCardState extends State<_ReportCard> {
  bool _expanded = false;

  void _toggle() => setState(() => _expanded = !_expanded);

  @override
  Widget build(BuildContext context) {
    final busy = widget.loading || widget.loadingSecondary;

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: _expanded
              ? AppColors.primary.withValues(alpha: 0.35)
              : AppColors.border,
        ),
        boxShadow: _expanded
            ? [
                BoxShadow(
                  color: AppColors.primary.withValues(alpha: 0.06),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
              ]
            : null,
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: _toggle,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final showInlineSummary = constraints.maxWidth >= 620;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: widget.iconBg,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Icon(
                              widget.icon,
                              color: widget.iconColor,
                              size: 22,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  widget.title,
                                  style: const TextStyle(
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.text,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  widget.subtitle,
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (showInlineSummary) ...[
                            const SizedBox(width: 12),
                            _summaryPill(_expanded),
                          ],
                          const SizedBox(width: 10),
                          Tooltip(
                            message: _expanded ? 'Hide filters' : 'Filters',
                            child: InkWell(
                              onTap: _toggle,
                              borderRadius: BorderRadius.circular(10),
                              child: Container(
                                width: 40,
                                height: 40,
                                decoration: BoxDecoration(
                                  color: _expanded
                                      ? AppColors.primaryLight
                                      : AppColors.white,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: _expanded
                                        ? AppColors.primary
                                            .withValues(alpha: 0.35)
                                        : AppColors.border,
                                  ),
                                ),
                                child: Icon(
                                  _expanded
                                      ? Icons.keyboard_arrow_up_rounded
                                      : Icons.keyboard_arrow_down_rounded,
                                  color: _expanded
                                      ? AppColors.primary
                                      : AppColors.textSecondary,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (!showInlineSummary) ...[
                        const SizedBox(height: 10),
                        _summaryPill(_expanded),
                      ],
                    ],
                  );
                },
              ),
            ),
          ),
          if (_expanded) ...[
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ...widget.filters,
                  const SizedBox(height: 16),
                  const Divider(height: 1),
                  const SizedBox(height: 14),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final pdfButton = FilledButton.icon(
                        onPressed: busy ? null : widget.onGenerate,
                        icon: widget.loading
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.download_rounded, size: 18),
                        label: Text(
                          widget.loading ? 'Generating PDF...' : 'Download PDF',
                        ),
                      );
                      final zipButton = widget.onSecondaryAction == null
                          ? null
                          : OutlinedButton.icon(
                              onPressed: busy ? null : widget.onSecondaryAction,
                              style: OutlinedButton.styleFrom(
                                foregroundColor: AppColors.primary,
                                side: const BorderSide(
                                  color: AppColors.primary,
                                  width: 1.5,
                                ),
                              ),
                              icon: widget.loadingSecondary
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: AppColors.primary,
                                      ),
                                    )
                                  : Icon(
                                      widget.secondaryIcon ??
                                          Icons.archive_outlined,
                                      size: 18,
                                    ),
                              label: Text(
                                widget.loadingSecondary
                                    ? 'Downloading ZIP...'
                                    : (widget.secondaryLabel ??
                                        'Download Staff Slips (ZIP)'),
                                textAlign: TextAlign.center,
                              ),
                            );

                      if (constraints.maxWidth < 520) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            pdfButton,
                            if (zipButton != null) ...[
                              const SizedBox(height: 10),
                              zipButton,
                            ],
                          ],
                        );
                      }
                      return Wrap(
                        alignment: WrapAlignment.end,
                        spacing: 12,
                        runSpacing: 10,
                        children: [
                          if (zipButton != null) zipButton,
                          pdfButton,
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _summaryPill(bool active) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: active ? AppColors.primaryLight : AppColors.grayLight,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: active
                ? AppColors.primary.withValues(alpha: 0.25)
                : AppColors.border,
          ),
        ),
        child: Text(
          widget.summary,
          style: TextStyle(
            fontSize: 12,
            fontWeight: active ? FontWeight.w600 : FontWeight.w500,
            color: active ? AppColors.primary : AppColors.textSecondary,
          ),
        ),
      );
}

class _FilterFieldGrid extends StatelessWidget {
  final List<Widget> fields;
  const _FilterFieldGrid({required this.fields});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 700;
        if (wide) {
          if (fields.length == 1) {
            return Align(
              alignment: Alignment.centerLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 320),
                child: fields.first,
              ),
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < fields.length; i++) ...[
                if (i > 0) const SizedBox(width: 12),
                Expanded(child: fields[i]),
              ],
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < fields.length; i++) ...[
              if (i > 0) const SizedBox(height: 10),
              fields[i],
            ],
          ],
        );
      },
    );
  }
}

class _FilterTile extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  final VoidCallback onTap;

  const _FilterTile({
    required this.label,
    required this.value,
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        constraints: const BoxConstraints(minHeight: 56),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: AppColors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              label.toUpperCase(),
              style: const TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.4,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 3),
            Row(
              children: [
                Icon(icon, size: 16, color: AppColors.primary),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.text,
                    ),
                  ),
                ),
                const Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 18,
                  color: AppColors.textSecondary,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _StaffField extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onClear;

  const _StaffField({
    required this.label,
    required this.selected,
    required this.onTap,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        constraints: const BoxConstraints(minHeight: 56),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: AppColors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? AppColors.primary : AppColors.border,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Text(
              'STAFF',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.4,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 3),
            Row(
              children: [
                Icon(
                  Icons.person_outline,
                  size: 16,
                  color: selected ? AppColors.primary : AppColors.textSecondary,
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: selected ? AppColors.primary : AppColors.text,
                    ),
                  ),
                ),
                if (selected)
                  InkWell(
                    onTap: onClear,
                    borderRadius: BorderRadius.circular(12),
                    child: const Padding(
                      padding: EdgeInsets.all(2),
                      child: Icon(
                        Icons.close_rounded,
                        size: 16,
                        color: AppColors.primary,
                      ),
                    ),
                  )
                else
                  const Icon(
                    Icons.keyboard_arrow_down_rounded,
                    size: 18,
                    color: AppColors.textSecondary,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusDropdown extends StatelessWidget {
  final String? value;
  final List<(String?, String)> options;
  final ValueChanged<String?> onChanged;

  const _StatusDropdown({
    required this.value,
    required this.options,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final currentLabel = options
        .firstWhere(
          (opt) => opt.$1 == value,
          orElse: () => options.first,
        )
        .$2;
    return PopupMenuButton<String>(
      tooltip: 'Select status',
      initialValue: value ?? 'all',
      onSelected: (selected) =>
          onChanged(selected == 'all' ? null : selected),
      itemBuilder: (_) => options
          .map(
            (opt) => PopupMenuItem<String>(
              value: opt.$1 ?? 'all',
              child: Row(
                children: [
                  Icon(
                    opt.$1 == value
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                    size: 16,
                    color: opt.$1 == value
                        ? AppColors.primary
                        : AppColors.textSecondary,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    opt.$2,
                    style: TextStyle(
                      fontWeight: opt.$1 == value
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color:
                          opt.$1 == value ? AppColors.primary : AppColors.text,
                    ),
                  ),
                ],
              ),
            ),
          )
          .toList(),
      child: Container(
        constraints: const BoxConstraints(minHeight: 56),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: AppColors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: value != null ? AppColors.primary : AppColors.border,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Text(
              'STATUS',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.4,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 3),
            Row(
              children: [
                Icon(
                  Icons.check_circle_outline,
                  size: 16,
                  color: value != null
                      ? AppColors.primary
                      : AppColors.textSecondary,
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    currentLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: value != null ? AppColors.primary : AppColors.text,
                    ),
                  ),
                ),
                const Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 18,
                  color: AppColors.textSecondary,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
