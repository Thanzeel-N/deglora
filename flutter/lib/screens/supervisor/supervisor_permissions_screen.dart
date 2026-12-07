import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../core/constants/app_colors.dart';
import '../../services/supervisor_service.dart';

class SupervisorPermissionsScreen extends StatefulWidget {
  final int staffId;
  final String staffName;

  const SupervisorPermissionsScreen({
    super.key,
    required this.staffId,
    required this.staffName,
  });

  @override
  State<SupervisorPermissionsScreen> createState() =>
      _SupervisorPermissionsScreenState();
}

class _SupervisorPermissionsScreenState
    extends State<SupervisorPermissionsScreen> {
  final _service = SupervisorService();

  bool _loading = true;
  bool _saving = false;
  String? _loadError;

  bool _canViewSalary = false;
  bool _canViewBankAccount = false;
  bool _canViewAttendance = true;
  bool _canViewExpenses = true;
  bool _canEditProfile = false;
  bool _canViewSamples = false;
  bool _canApproveSamples = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (widget.staffId <= 0) {
      setState(() {
        _loading = false;
        _loadError = 'Select a supervisor first to manage permissions.';
      });
      return;
    }
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final data = await _service.getStaffById(widget.staffId);
      if (mounted) {
        setState(() {
          _canViewSalary = data['sup_can_view_salary'] as bool? ?? false;
          _canViewBankAccount = data['sup_can_view_bank_account'] as bool? ?? false;
          _canViewAttendance = data['sup_can_view_attendance'] as bool? ?? true;
          _canViewExpenses = data['sup_can_view_expenses'] as bool? ?? true;
          _canEditProfile = data['sup_can_edit_profile'] as bool? ?? false;
          _canViewSamples = data['sup_can_view_samples'] as bool? ?? false;
          _canApproveSamples = data['sup_can_approve_samples'] as bool? ?? true;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadError = _extractError(e, 'Failed to load permissions.');
        });
      }
    }
  }

  String _extractError(Object e, String fallback) {
    if (e is DioException && e.response?.data is Map) {
      final detail = (e.response!.data as Map)['detail'];
      if (detail is String && detail.trim().isNotEmpty) return detail;
    }
    return fallback;
  }

  Future<void> _save() async {
    if (widget.staffId <= 0) return;
    setState(() => _saving = true);
    try {
      await _service.updateSupervisorPermissions(widget.staffId, {
        'sup_can_view_salary': _canViewSalary,
        'sup_can_view_bank_account': _canViewBankAccount,
        'sup_can_view_attendance': _canViewAttendance,
        'sup_can_view_expenses': _canViewExpenses,
        'sup_can_edit_profile': _canEditProfile,
        'sup_can_view_samples': _canViewSamples,
        'sup_can_approve_samples': _canApproveSamples,
      });
      if (mounted) {
        _snack('Permissions saved.');
        if (context.canPop()) {
          context.pop(true);
        } else if (Navigator.of(context).canPop()) {
          Navigator.of(context).pop(true);
        }
      }
    } catch (e) {
      if (mounted) {
        _snack(_extractError(e, 'Failed to save permissions.'));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text('${widget.staffName} — Permissions',
            style: const TextStyle(fontSize: 16)),
        backgroundColor: Colors.white,
        elevation: 0,
        foregroundColor: AppColors.text,
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _loadError != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.error_outline,
                            size: 42, color: AppColors.danger),
                        const SizedBox(height: 12),
                        Text(
                          _loadError!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              fontSize: 14, color: AppColors.text),
                        ),
                        if (widget.staffId > 0) ...[
                          const SizedBox(height: 16),
                          ElevatedButton(
                            onPressed: _load,
                            style: ElevatedButton.styleFrom(
                                backgroundColor: AppColors.primary,
                                foregroundColor: Colors.white),
                            child: const Text('Retry'),
                          ),
                        ],
                      ],
                    ),
                  ),
                )
              : Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 760),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Header description
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.primaryLight,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                          color: AppColors.primary.withValues(alpha: 0.2)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.info_outline,
                            color: AppColors.primary, size: 18),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Control what ${widget.staffName} can see for staff under them.',
                            style: const TextStyle(
                                fontSize: 13,
                                color: AppColors.primary,
                                fontWeight: FontWeight.w500),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 20),

                  // Section: Data Access
                  _SectionLabel('Data Access'),
                  const SizedBox(height: 8),

                  _PermissionTile(
                    icon: Icons.account_balance_wallet_outlined,
                    iconColor: const Color(0xFFF59E0B),
                    title: 'View Salary Details',
                    subtitle: 'Can see base salary and salary records of staff',
                    value: _canViewSalary,
                    onChanged: (v) => setState(() => _canViewSalary = v),
                  ),
                  _PermissionTile(
                    icon: Icons.account_balance_outlined,
                    iconColor: const Color(0xFF6366F1),
                    title: 'View Bank Account',
                    subtitle: 'Can see bank account information of staff',
                    value: _canViewBankAccount,
                    onChanged: (v) => setState(() => _canViewBankAccount = v),
                  ),
                  _PermissionTile(
                    icon: Icons.calendar_month_outlined,
                    iconColor: const Color(0xFF3B82F6),
                    title: 'View Attendance',
                    subtitle: 'Can view attendance records and punch history',
                    value: _canViewAttendance,
                    onChanged: (v) => setState(() => _canViewAttendance = v),
                  ),
                  _PermissionTile(
                    icon: Icons.receipt_long_outlined,
                    iconColor: const Color(0xFF10B981),
                    title: 'View & Manage Expenses',
                    subtitle: 'Can see and approve expense claims submitted by staff',
                    value: _canViewExpenses,
                    onChanged: (v) => setState(() => _canViewExpenses = v),
                  ),
                  _PermissionTile(
                    icon: Icons.card_giftcard_outlined,
                    iconColor: const Color(0xFF0891B2),
                    title: 'View Samples',
                    subtitle: 'Can view sample requests of staff (read-only, no edit or stock assign)',
                    value: _canViewSamples,
                    onChanged: (v) => setState(() => _canViewSamples = v),
                  ),

                  const SizedBox(height: 20),

                  // Section: Edit Permissions
                  _SectionLabel('Edit Permissions'),
                  const SizedBox(height: 8),

                  _PermissionTile(
                    icon: Icons.edit_outlined,
                    iconColor: const Color(0xFFEC4899),
                    title: 'Edit Staff Profile',
                    subtitle: 'Can edit profile details of staff under them',
                    value: _canEditProfile,
                    onChanged: (v) => setState(() => _canEditProfile = v),
                  ),

                  const SizedBox(height: 12),

                  _PermissionTile(
                    icon: Icons.check_circle_outline,
                    iconColor: const Color(0xFF10B981),
                    title: 'Approve Sample Requests',
                    subtitle: 'Can give stage-1 approval for sample requests submitted by staff under them',
                    value: _canApproveSamples,
                    onChanged: (v) => setState(() => _canApproveSamples = v),
                  ),

                  const SizedBox(height: 32),

                  // Save button
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: _saving ? null : _save,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                      child: _saving
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Colors.white))
                          : const Text('Save Permissions',
                              style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 15)),
                    ),
                  ),

                  const SizedBox(height: 20),
                ],
              ),
            ),
                  ),
                ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  final String text;
  const _SectionLabel(this.text);

  @override
  Widget build(BuildContext context) => Text(
        text.toUpperCase(),
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: Color(0xFF94A3B8),
          letterSpacing: 0.8,
        ),
      );
}

class _PermissionTile extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  const _PermissionTile({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 10),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          boxShadow: [
            BoxShadow(
                color: Colors.black.withValues(alpha: 0.04), blurRadius: 4)
          ],
        ),
        child: ListTile(
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          leading: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: iconColor.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: iconColor, size: 20),
          ),
          title: Text(title,
              style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                  color: AppColors.text)),
          subtitle: Text(subtitle,
              style: const TextStyle(
                  fontSize: 12, color: AppColors.textSecondary)),
          trailing: Switch(
            value: value,
            onChanged: onChanged,
            activeThumbColor: AppColors.primary,
          ),
        ),
      );
}
