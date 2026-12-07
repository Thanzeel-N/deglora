import '../../widgets/page_filters.dart';
import '../../widgets/app_page_content.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/constants/app_colors.dart';
import '../../providers/auth_provider.dart';
import '../../services/attendance_service.dart';
import '../../utils/helpers.dart';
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

class SalaryScreen extends ConsumerStatefulWidget {
  final int? staffId;
  const SalaryScreen({super.key, this.staffId});

  @override
  ConsumerState<SalaryScreen> createState() => _SalaryScreenState();
}

class _SalaryScreenState extends ConsumerState<SalaryScreen> {
  bool _showFilters = false;

  final _service = SalaryService();
  List<dynamic> _salaries = [];
  bool _loading = true;
  bool _calculating = false;
  late int _month;
  late int _year;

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
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final params = <String, dynamic>{'month': _month, 'year': _year};
    if (widget.staffId != null) params['staff_id'] = widget.staffId;
    try {
      final data = await _service.list(params: params);
      if (!mounted) return;
      setState(() {
        _salaries = data;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  Future<void> _calculate() async {
    if (widget.staffId == null) return;
    setState(() => _calculating = true);
    try {
      await _service.calculate({
        'staff_id': widget.staffId,
        'month': _month,
        'year': _year,
      });
      _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Failed: $e')));
      }
    } finally {
      if (mounted) setState(() => _calculating = false);
    }
  }

  Future<void> _finalize(int id) async {
    try {
      await _service.finalize(id);
      _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Failed: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isOwner = ref.watch(authProvider).isOwner;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Salary'),
        actions: [
          if (isOwner && widget.staffId != null && !_loading)
            _calculating
                ? const Padding(
                    padding: EdgeInsets.all(14),
                    child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2)))
                : IconButton(
                    icon: const Icon(Icons.calculate_outlined),
                    tooltip: 'Calculate Salary',
                    onPressed: _calculate,
                  ),
          PageFilterButton(
              expanded: _showFilters,
              onPressed: () => setState(() => _showFilters = !_showFilters)),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : AppPageContent(
              maxWidth: 880,
              child: RefreshIndicator(
                onRefresh: _load,
                child: Column(children: [
                  // ── Month Navigator ──────────────────────────────────
                  PageFilterPanel(
                      expanded: _showFilters,
                      child: MonthNavigator(
                        month: _month,
                        year: _year,
                        onChanged: _setMonth,
                      )),
                  Container(height: 1, color: AppColors.border),

                  // ── Content ──────────────────────────────────────────
                  Expanded(
                    child: _salaries.isEmpty
                        ? const Center(
                            child: Text('No salary records this month',
                                style: TextStyle(color: AppColors.textSecondary)))
                        : ListView(
                            padding: const EdgeInsets.all(16),
                            children: [
                              ..._salaries.map((s) {
                                final sal = s as Map<String, dynamic>;
                                return _salaryTile(sal, isOwner);
                              }),
                              const SizedBox(height: 80),
                            ],
                          ),
                  ),
                ]),
              ),
            ),
    );
  }

  Widget _salaryTile(Map<String, dynamic> sal, bool isOwner) {
    final status = sal['status'] as String? ?? 'draft';
    final isFinalized = status == 'finalized';

    final baseSalary = sal['base_salary'] ?? 0;
    final calculatedSalary = sal['calculated_salary'] ?? baseSalary;
    final deductions = sal['deductions'] ?? 0;
    final netSalary = sal['net_salary'] ?? 0;
    final presentDays = sal['present_days'] ?? 0;
    final workingDays = sal['working_days'] ?? 0;
    final totalHours = sal['total_hours'] ?? 0;
    final periodStart = sal['period_start']?.toString();
    final periodEnd = sal['period_end']?.toString();

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.04), blurRadius: 4)
        ],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // Header
        Row(children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
                color: isFinalized
                    ? AppColors.success.withValues(alpha: 0.12)
                    : AppColors.primaryLight,
                shape: BoxShape.circle),
            child: Icon(
              isFinalized
                  ? Icons.verified_outlined
                  : Icons.account_balance_wallet_outlined,
              color: isFinalized ? AppColors.success : AppColors.primary,
              size: 22,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (sal['staff_name'] != null)
                Text(sal['staff_name'] as String,
                    style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                        color: AppColors.text)),
              Text('${_months[_month - 1]} $_year',
                  style: const TextStyle(
                      fontSize: 11, color: AppColors.textSecondary)),
            ]),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: isFinalized
                  ? AppColors.success.withValues(alpha: 0.12)
                  : const Color(0xFFD97706).withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(capitalize(status),
                style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: isFinalized
                        ? AppColors.success
                        : const Color(0xFFD97706))),
          ),
        ]),

        const SizedBox(height: 14),
        const Divider(height: 1),
        const SizedBox(height: 14),

        // Details
        _detailRow('Base Salary', '₹$baseSalary'),
        if (periodStart != null && periodEnd != null)
          _detailRow('Salary Period', '$periodStart to $periodEnd'),
        _detailRow('Working Days', '$presentDays / $workingDays'),
        _detailRow('Total Hours', '$totalHours'),
        _detailRow('Calculated Salary', '₹$calculatedSalary'),
        _detailRow('Deductions', '- ₹$deductions'),

        const SizedBox(height: 10),
        const Divider(height: 1),
        const SizedBox(height: 10),

        // Net salary
        Row(children: [
          const Expanded(
            child: Text('Net Salary',
                style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppColors.text)),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text('₹$netSalary',
                textAlign: TextAlign.end,
                style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: AppColors.primary)),
          ),
        ]),

        // Finalize button for owner
        if (isOwner && !isFinalized) ...[
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: () => _finalize(sal['id'] as int),
              icon: const Icon(Icons.check_circle, size: 18),
              label: const Text('Finalize'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.success,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
                padding: const EdgeInsets.symmetric(vertical: 10),
              ),
            ),
          ),
        ],
      ]),
    );
  }

  Widget _detailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Text(label,
              style:
                  const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
        ),
        const SizedBox(width: 12),
        Flexible(
          child: Text(value,
              textAlign: TextAlign.end,
              style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.text)),
        ),
      ]),
    );
  }
}
