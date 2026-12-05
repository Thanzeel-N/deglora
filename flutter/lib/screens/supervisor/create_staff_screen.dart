import 'package:flutter/material.dart';
import '../../widgets/app_page_content.dart';
import 'package:go_router/go_router.dart';
import 'package:dio/dio.dart';
import '../../core/constants/app_colors.dart';
import '../../services/auth_service.dart';
import '../../services/supervisor_service.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_input.dart';
import '../../widgets/staff_handover_editor.dart';

class CreateStaffScreen extends StatefulWidget {
  final int? staffId;
  const CreateStaffScreen({super.key, this.staffId});

  @override
  State<CreateStaffScreen> createState() => _CreateStaffScreenState();
}

class _CreateStaffScreenState extends State<CreateStaffScreen> {
  final _formKey = GlobalKey<FormState>();
  final _usernameCtrl = TextEditingController();
  final _firstCtrl = TextEditingController();
  final _lastCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();

  // Profile-equivalent fields
  final _addressCtrl = TextEditingController();
  final _designationCtrl = TextEditingController();
  final _employeeIdCtrl = TextEditingController();
  final _baseSalaryCtrl = TextEditingController();
  final _bankAccountCtrl = TextEditingController();
  final _dateOfJoiningCtrl = TextEditingController();
  final _salaryCycleDayCtrl = TextEditingController(text: '1');

  final _authService = AuthService();
  final _supervisorService = SupervisorService();

  bool get _isEdit => widget.staffId != null;
  bool _loading = false;
  bool _loadingProfile = false;
  final _handoverKey = GlobalKey<StaffHandoverEditorState>();

  bool _isSupervisorToggle = false;
  int? _selectedSupervisorId;
  String _staffType = 'regular';
  String _shift = 'Regular Shift';
  bool _isExpenseEnabled = true;

  List<dynamic> _allStaff = [];

  final _staffTypes = [
    {'value': 'regular', 'label': 'Regular'},
    {'value': 'contract', 'label': 'Contract'},
  ];
  final _shifts = [
    'Regular Shift',
    'Morning Shift',
    'Night Shift',
    'Flexible Shift',
  ];

  @override
  void initState() {
    super.initState();
    _loadStaff();
    if (_isEdit) _loadStaffForEdit();
  }

  Future<void> _loadStaffForEdit() async {
    setState(() { _loading = true; _loadingProfile = true; });
    try {
      final data = await _supervisorService.getStaffById(widget.staffId!);
      if (!mounted) return;
      _usernameCtrl.text = data['username'] as String? ?? '';
      _firstCtrl.text = data['first_name'] as String? ?? '';
      _lastCtrl.text = data['last_name'] as String? ?? '';
      _phoneCtrl.text = data['phone'] as String? ?? '';
      _emailCtrl.text = data['email'] as String? ?? '';
      _addressCtrl.text = data['address'] as String? ?? '';
      _designationCtrl.text = data['designation'] as String? ?? '';
      _employeeIdCtrl.text = data['employee_id'] as String? ?? '';
      _baseSalaryCtrl.text = (data['base_salary'] ?? '').toString();
      _bankAccountCtrl.text = data['bank_account'] as String? ?? '';
      _dateOfJoiningCtrl.text = data['date_of_joining'] as String? ?? '';
      _salaryCycleDayCtrl.text =
          (data['salary_cycle_start_day'] ?? 1).toString();
      final supId = data['supervisor'];
      setState(() {
        _isSupervisorToggle = data['is_supervisor'] as bool? ?? false;
        _selectedSupervisorId = supId is int ? supId : null;
        final rawType = data['staff_type'] as String? ?? 'regular';
        _staffType =
            _staffTypes.any((t) => t['value'] == rawType) ? rawType : 'regular';
        final rawShift = data['shift'] as String? ?? 'Regular Shift';
        _shift = _shifts.contains(rawShift) ? rawShift : 'Regular Shift';
        _isExpenseEnabled = data['is_expense_enabled'] as bool? ?? true;
        _loading = false;
        _loadingProfile = false;
      });
    } catch (_) {
      if (mounted) setState(() { _loading = false; _loadingProfile = false; });
    }
  }

  Future<void> _loadStaff() async {
    try {
      final allStaff = await _supervisorService.staffList();
      if (mounted) setState(() => _allStaff = allStaff is List ? allStaff : []);
    } catch (_) {}
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    if (_handoverKey.currentState?.validate() == false) return;

    // Extra validation for required fields
    if (_usernameCtrl.text.trim().isEmpty ||
        (!_isEdit && _passwordCtrl.text.isEmpty) ||
        _firstCtrl.text.trim().isEmpty ||
        _phoneCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content:
              Text('Please fill in: First Name, Phone, Username, Password.')));
      return;
    }
    if (!_isEdit && _passwordCtrl.text.length < 8) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Password must be at least 8 characters.')));
      return;
    }
    if (_isEdit &&
        _passwordCtrl.text.isNotEmpty &&
        _passwordCtrl.text.length < 8) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('New password must be at least 8 characters.')));
      return;
    }

    setState(() => _loading = true);
    try {
      final payload = <String, dynamic>{
        'username': _usernameCtrl.text.trim(),
        'first_name': _firstCtrl.text.trim(),
        'last_name': _lastCtrl.text.trim(),
        'phone': _phoneCtrl.text.trim(),
        'email': _emailCtrl.text.trim(),
        'role': 'staff',
        'address': _addressCtrl.text.trim(),
        'designation': _designationCtrl.text.trim(),
        'employee_id': _employeeIdCtrl.text.trim(),
        'base_salary': double.tryParse(_baseSalaryCtrl.text) ?? 0,
        'salary_cycle_start_day': int.tryParse(_salaryCycleDayCtrl.text) ?? 1,
        'bank_account': _bankAccountCtrl.text.trim(),
        'date_of_joining': _dateOfJoiningCtrl.text.trim().isEmpty
            ? null
            : _dateOfJoiningCtrl.text.trim(),
        'is_supervisor': _isSupervisorToggle,
        'supervisor': _selectedSupervisorId,
        'staff_type': _staffType,
        'shift': _shift,
        'is_expense_enabled': _isExpenseEnabled,
        if (_handoverKey.currentState?.sources != null)
          'handover_sources': _handoverKey.currentState!.sources,
      };

      if (_isEdit) {
        // Only send password if the user typed a new one
        if (_passwordCtrl.text.isNotEmpty) {
          payload['password'] = _passwordCtrl.text;
        }
        await _supervisorService.updateStaff(widget.staffId!, payload);
      } else {
        payload['password'] = _passwordCtrl.text;
        await _authService.createStaff(payload);
      }

      if (!mounted) return;
      final name = '${_firstCtrl.text.trim()} ${_lastCtrl.text.trim()}'.trim();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(_isEdit
              ? '$name updated successfully.'
              : '$name added successfully.')));
      context.pop();
    } catch (e) {
      String msg =
          'Failed to create staff. Check if username or phone already exists.';
      if (e is DioException &&
          e.response?.data != null &&
          e.response?.data is Map) {
        final data = e.response!.data as Map;
        final first = data.values.first;
        if (first is List && first.isNotEmpty) {
          msg = first[0].toString();
        } else if (first is String) {
          msg = first;
        }
      }
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  void dispose() {
    for (final c in [
      _usernameCtrl,
      _firstCtrl,
      _lastCtrl,
      _phoneCtrl,
      _emailCtrl,
      _passwordCtrl,
      _addressCtrl,
      _designationCtrl,
      _employeeIdCtrl,
      _baseSalaryCtrl,
      _bankAccountCtrl,
      _dateOfJoiningCtrl,
      _salaryCycleDayCtrl,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Widget _buildSectionTitle(String title) {
    return Padding(
      padding: const EdgeInsets.only(top: 24, bottom: 12),
      child: Text(
        title,
        style: const TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w700,
          color: AppColors.text,
        ),
      ),
    );
  }

  Widget _buildDropdown<T>({
    required T value,
    required List<T> items,
    required void Function(T?) onChanged,
    required String Function(T) labelBuilder,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFD1D5DB))),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          isExpanded: true,
          items: items
              .map((item) => DropdownMenuItem(
                  value: item, child: Text(labelBuilder(item))))
              .toList(),
          onChanged: onChanged,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Only users marked as is_supervisor can be assigned as a supervisor
    final supervisors =
        _allStaff.where((s) => s['is_supervisor'] == true).toList();

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: Text(_isEdit ? 'Edit Staff' : 'Create Staff')),
      body: _loadingProfile
          ? const Center(child: CircularProgressIndicator())
          : AppPageContent(child: _buildForm(supervisors)),
    );
  }

  Widget _buildForm(List supervisors) {
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10)
          .copyWith(bottom: 40),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildSectionTitle('Basic Information'),
            AppInput(
                controller: _usernameCtrl,
                label: 'Username *',
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Required' : null),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                  child: AppInput(
                      controller: _firstCtrl,
                      label: 'First Name *',
                      validator: (v) =>
                          (v == null || v.trim().isEmpty) ? 'Required' : null)),
              const SizedBox(width: 10),
              Expanded(
                  child: AppInput(controller: _lastCtrl, label: 'Last Name')),
            ]),
            const SizedBox(height: 12),
            AppInput(
              controller: _passwordCtrl,
              label:
                  _isEdit ? 'New Password (leave blank to keep)' : 'Password *',
              obscureText: true,
              validator: (v) {
                if (!_isEdit && (v == null || v.length < 8))
                  return 'Min 8 chars';
                if (_isEdit && v != null && v.isNotEmpty && v.length < 8)
                  return 'Min 8 chars';
                return null;
              },
            ),
            const SizedBox(height: 12),
            AppInput(
                controller: _phoneCtrl,
                label: 'Phone *',
                keyboardType: TextInputType.phone,
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Required' : null),
            const SizedBox(height: 12),
            AppInput(
                controller: _emailCtrl,
                label: 'Email',
                keyboardType: TextInputType.emailAddress),
            const SizedBox(height: 12),
            AppInput(controller: _addressCtrl, label: 'Address', maxLines: 2),
            _buildSectionTitle('Employment Details'),
            Row(children: [
              Expanded(
                  child: AppInput(
                      controller: _employeeIdCtrl, label: 'Employee ID')),
              const SizedBox(width: 10),
              Expanded(
                  child: AppInput(
                      controller: _designationCtrl, label: 'Designation')),
            ]),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Staff Type',
                          style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textSecondary)),
                      const SizedBox(height: 6),
                      _buildDropdown<Map<String, String>>(
                        value: _staffTypes
                            .firstWhere((t) => t['value'] == _staffType),
                        items: _staffTypes,
                        onChanged: (v) =>
                            setState(() => _staffType = v!['value']!),
                        labelBuilder: (v) => v['label']!,
                      ),
                    ]),
              ),
            ]),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Shift',
                          style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textSecondary)),
                      const SizedBox(height: 6),
                      _buildDropdown<String>(
                        value: _shift,
                        items: _shifts,
                        onChanged: (v) => setState(() => _shift = v!),
                        labelBuilder: (v) => v,
                      ),
                    ]),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: AppInput(
                    controller: _dateOfJoiningCtrl,
                    label: 'Date of Joining (YYYY-MM-DD)',
                    hint: '2023-01-01'),
              ),
            ]),
            _buildSectionTitle('Financial & Reporting'),
            Row(children: [
              Expanded(
                  child: AppInput(
                      controller: _baseSalaryCtrl,
                      label: 'Base Salary',
                      keyboardType: TextInputType.number)),
              const SizedBox(width: 10),
              Expanded(
                  child: AppInput(
                      controller: _bankAccountCtrl, label: 'Bank Account')),
            ]),
            const SizedBox(height: 12),
            AppInput(
              controller: _salaryCycleDayCtrl,
              label: 'Salary Cycle Start Day *',
              hint: 'Example: 25 means 25th to 24th',
              keyboardType: TextInputType.number,
              validator: (value) {
                final day = int.tryParse(value ?? '');
                if (day == null || day < 1 || day > 31)
                  return 'Enter a day from 1 to 31';
                return null;
              },
            ),
            const SizedBox(height: 16),
            if (supervisors.isNotEmpty) ...[
              const Text('Assign Supervisor',
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textSecondary)),
              const SizedBox(height: 6),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFD1D5DB))),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<int?>(
                    value: _selectedSupervisorId,
                    isExpanded: true,
                    hint: const Text('None'),
                    items: [
                      const DropdownMenuItem<int?>(
                          value: null, child: Text('None')),
                      ...supervisors.map((s) => DropdownMenuItem<int?>(
                            value: s['id'] as int,
                            child: Text(
                                '${s['first_name'] ?? ''} ${s['last_name'] ?? ''}'
                                    .trim()),
                          ))
                    ],
                    onChanged: (v) => setState(() => _selectedSupervisorId = v),
                  ),
                ),
              ),
              const SizedBox(height: 16),
            ],
            SwitchListTile(
              title: const Text('Is Supervisor?',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
              subtitle: const Text('Can manage other staff members',
                  style: TextStyle(fontSize: 12)),
              value: _isSupervisorToggle,
              activeThumbColor: AppColors.primary,
              contentPadding: EdgeInsets.zero,
              onChanged: (v) => setState(() => _isSupervisorToggle = v),
            ),
            SwitchListTile(
              title: const Text('Expense Claims Enabled',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
              subtitle: const Text('Allow staff to submit expense claims',
                  style: TextStyle(fontSize: 12)),
              value: _isExpenseEnabled,
              activeThumbColor: AppColors.primary,
              contentPadding: EdgeInsets.zero,
              onChanged: (v) => setState(() => _isExpenseEnabled = v),
            ),
            StaffHandoverEditor(key: _handoverKey, recipientId: widget.staffId, disabled: _loading),
            const SizedBox(height: 32),
            AppButton(
              label: _isEdit ? 'Save Changes' : 'Create Staff Member',
              isLoading: _loading,
              onPressed: _submit,
            ),
          ],
        ),
      ),
    );
  }
}
