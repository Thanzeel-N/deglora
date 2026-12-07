import 'package:flutter/material.dart';
import '../../widgets/staff_handover_editor.dart';
import '../../widgets/app_button.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:dio/dio.dart' as _dio;
import 'package:image_picker/image_picker.dart';
import '../../core/constants/app_colors.dart';
import '../../providers/auth_provider.dart';
import '../../services/supervisor_service.dart';
import '../../services/attendance_service.dart';

const _kShifts = [
  'Regular Shift',
  'Morning Shift',
  'Night Shift',
  'Flexible Shift',
];

const _kWeekdays = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

const _kStaffTypes = [
  {'value': 'regular', 'label': 'Regular'},
  {'value': 'contract', 'label': 'Contract'},
];

const _kMonths = [
  'January', 'February', 'March', 'April', 'May', 'June',
  'July', 'August', 'September', 'October', 'November', 'December',
];

class StaffProfileScreen extends ConsumerStatefulWidget {
  final int? staffId;
  const StaffProfileScreen({super.key, this.staffId});

  @override
  ConsumerState<StaffProfileScreen> createState() => _StaffProfileScreenState();
}

class _StaffProfileScreenState extends ConsumerState<StaffProfileScreen> {
  final _profileService = ProfileService();
  final _supervisorService = SupervisorService();
  final _salaryService = SalaryService();

  Map<String, dynamic>? _profile;
  List<dynamic> _allStaff = [];
  Map<String, dynamic>? _latestSalary;

  bool _loading = true;
  bool _saving = false;
  bool _editing = false;
  final _handoverKey = GlobalKey<StaffHandoverEditorState>();

  final _firstNameCtrl = TextEditingController();
  final _lastNameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  final _designationCtrl = TextEditingController();
  final _employeeIdCtrl = TextEditingController();
  final _baseSalaryCtrl = TextEditingController();
  final _bankAccountCtrl = TextEditingController();
  final _dateOfJoiningCtrl = TextEditingController();
  final _salaryCycleDayCtrl = TextEditingController(text: '1');

  bool _isSupervisorToggle = false;
  int? _selectedSupervisorId;
  String _staffType = 'regular';
  String _shift = 'Regular Shift';
  String _sampleRequestDay = 'Monday';
  bool _isExpenseEnabled = true;

  bool get _isSelf {
    final u = ref.read(authProvider).user;
    return widget.staffId == null || widget.staffId == u?.id;
  }

  bool get _isOwnerEditingOther {
    final u = ref.read(authProvider).user;
    return u?.role == 'owner' && widget.staffId != null && widget.staffId != u?.id;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadProfile();
    });
  }

  @override
  void dispose() {
    for (final c in [
      _firstNameCtrl, _lastNameCtrl, _phoneCtrl, _addressCtrl,
      _designationCtrl, _employeeIdCtrl, _baseSalaryCtrl,
      _bankAccountCtrl, _dateOfJoiningCtrl, _salaryCycleDayCtrl,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _loadProfile() async {
    setState(() => _loading = true);
    try {
      final currentUser = ref.read(authProvider).user;
      dynamic raw;
      if (_isSelf) {
        raw = await _profileService.getProfile();
      } else {
        raw = await _supervisorService.getStaffById(widget.staffId!);
      }
      final data = raw as Map<String, dynamic>;
      if (mounted) {
        setState(() => _profile = data);
        _populateForm(data);
      }

      try {
        final allStaff = await _supervisorService.staffList();
        if (mounted) setState(() => _allStaff = allStaff is List ? allStaff : []);
      } catch (_) {}

      try {
        final targetId = widget.staffId ?? currentUser?.id;
        if (targetId != null) {
          final sals = await _salaryService
              .list(params: {'staff_id': targetId, 'page_size': 10000});
          final salList = sals;
          if (salList.isNotEmpty && mounted) {
            setState(() => _latestSalary = salList.first as Map<String, dynamic>);
          }
        }
      } catch (_) {}
    } catch (_) {
      if (mounted) _snack('Failed to load profile');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _populateForm(Map<String, dynamic> d) {
    _firstNameCtrl.text = d['first_name'] as String? ?? '';
    _lastNameCtrl.text = d['last_name'] as String? ?? '';
    _phoneCtrl.text = d['phone'] as String? ?? '';
    _addressCtrl.text = d['address'] as String? ?? '';
    _designationCtrl.text = d['designation'] as String? ?? '';
    _employeeIdCtrl.text = d['employee_id'] as String? ?? '';
    _baseSalaryCtrl.text = d['base_salary']?.toString() ?? '0';
    _bankAccountCtrl.text = d['bank_account'] as String? ?? '';
    _dateOfJoiningCtrl.text = d['date_of_joining'] as String? ?? '';
    _salaryCycleDayCtrl.text = (d['salary_cycle_start_day'] ?? 1).toString();
    _isSupervisorToggle = d['is_supervisor'] as bool? ?? false;
    _selectedSupervisorId = d['supervisor'] as int?;
    _staffType = d['staff_type'] as String? ?? 'regular';
    _shift = d['shift'] as String? ?? 'Regular Shift';
    _sampleRequestDay = d['sample_request_day'] as String? ?? 'Monday';
    _isExpenseEnabled = d['is_expense_enabled'] as bool? ?? true;
  }

  Future<void> _pickAndUploadImage() async {
    final picker = ImagePicker();
    final image = await picker.pickImage(
      source: ImageSource.gallery,
      imageQuality: 70,
      maxWidth: 800,
    );

    if (image == null) return;

    setState(() => _saving = true);
    try {
      final bytes = await image.readAsBytes();
      final formData = _dio.FormData.fromMap({
        'profile_picture': _dio.MultipartFile.fromBytes(
          bytes,
          filename: 'profile_${DateTime.now().millisecondsSinceEpoch}.jpg',
        ),
      });

      await _profileService.updateSelf(formData);
      await ref.read(authProvider.notifier).refreshUser();
      _snack('Profile picture updated!');
      _loadProfile();
    } catch (e) {
      _snack('Failed to upload image: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _save() async {
    if (_isOwnerEditingOther && _handoverKey.currentState?.validate() == false) return;
    setState(() => _saving = true);
    try {
      if (_isSelf) {
        await _profileService.updateProfile({
          'first_name': _firstNameCtrl.text.trim(),
          'last_name': _lastNameCtrl.text.trim(),
          'phone': _phoneCtrl.text.trim(),
          'address': _addressCtrl.text.trim(),
          'designation': _designationCtrl.text.trim(),
          'shift': _shift,
          'sample_request_day': _sampleRequestDay,
        });
        await ref.read(authProvider.notifier).refreshUser();
      } else {
        final salaryCycleDay = int.tryParse(_salaryCycleDayCtrl.text.trim());
        if (salaryCycleDay == null || salaryCycleDay < 1 || salaryCycleDay > 31) {
          _snack('Salary cycle start day must be between 1 and 31.');
          return;
        }
        await _profileService.updateStaff(widget.staffId!, {
          'first_name': _firstNameCtrl.text.trim(),
          'last_name': _lastNameCtrl.text.trim(),
          'phone': _phoneCtrl.text.trim(),
          'address': _addressCtrl.text.trim(),
          'date_of_joining': _dateOfJoiningCtrl.text.trim().isEmpty
              ? null
              : _dateOfJoiningCtrl.text.trim(),
          'bank_account': _bankAccountCtrl.text.trim(),
          'base_salary': double.tryParse(_baseSalaryCtrl.text) ?? 0,
          'salary_cycle_start_day': salaryCycleDay,
          'is_supervisor': _isSupervisorToggle,
          'supervisor': _selectedSupervisorId,
          'employee_id': _employeeIdCtrl.text.trim(),
          'designation': _designationCtrl.text.trim(),
          'staff_type': _staffType,
          'shift': _shift,
          'sample_request_day': _sampleRequestDay,
          'is_expense_enabled': _isExpenseEnabled,
          if (_handoverKey.currentState?.sources != null)
            'handover_sources': _handoverKey.currentState!.sources,
        });
      }
      if (mounted) {
        setState(() => _editing = false);
        _snack('Profile updated successfully.');
        await _loadProfile();
      }
    } catch (_) {
      if (mounted) _snack('Failed to save changes');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _showChangePasswordDialog() async {
    final pwCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();
    bool obscure = true;
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('Change Password'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: pwCtrl,
                obscureText: obscure,
                decoration: InputDecoration(
                  labelText: 'New Password',
                  border: const OutlineInputBorder(),
                  suffixIcon: IconButton(
                    icon: Icon(
                        obscure ? Icons.visibility_off : Icons.visibility),
                    onPressed: () => setS(() => obscure = !obscure),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: confirmCtrl,
                obscureText: obscure,
                decoration: const InputDecoration(
                  labelText: 'Confirm Password',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                final pw = pwCtrl.text.trim();
                final confirm = confirmCtrl.text.trim();
                if (pw.length < 6) {
                  ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(
                      content: Text('Password must be at least 6 characters')));
                  return;
                }
                if (pw != confirm) {
                  ScaffoldMessenger.of(ctx).showSnackBar(
                      const SnackBar(content: Text('Passwords do not match')));
                  return;
                }
                Navigator.pop(ctx);
                try {
                  final targetId = widget.staffId ?? ref.read(authProvider).user?.id;
                  if (targetId != null) {
                    await _supervisorService.setStaffPassword(targetId, pw);
                    _snack('Password changed successfully.');
                  }
                } catch (_) {
                  _snack('Failed to change password.');
                }
              },
              child: const Text('Change'),
            ),
          ],
        ),
      ),
    );
    pwCtrl.dispose();
    confirmCtrl.dispose();
  }

  void _pickShift() {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
      builder: (_) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text('Select Shift',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
          ),
          ..._kShifts.map((s) => ListTile(
                title: Text(s),
                leading: Radio<String>(
                  value: s,
                  groupValue: _shift,
                  activeColor: AppColors.primary,
                  onChanged: (v) {
                    setState(() => _shift = v!);
                    Navigator.pop(context);
                  },
                ),
                onTap: () {
                  setState(() => _shift = s);
                  Navigator.pop(context);
                },
              )),
          const SizedBox(height: 16),
        ],
      ),
    );
  }

  void _pickSampleRequestDay() {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
      builder: (_) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text('Select Weekly Sample Request Day',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
          ),
          ..._kWeekdays.map((d) => ListTile(
                title: Text(d),
                leading: Radio<String>(
                  value: d,
                  groupValue: _sampleRequestDay,
                  activeColor: AppColors.primary,
                  onChanged: (v) {
                    setState(() => _sampleRequestDay = v!);
                    Navigator.pop(context);
                  },
                ),
                onTap: () {
                  setState(() => _sampleRequestDay = d);
                  Navigator.pop(context);
                },
              )),
          const SizedBox(height: 16),
        ],
      ),
    );
  }

  void _pickSupervisor() {
    final currentId = widget.staffId ?? ref.read(authProvider).user?.id;
    final supervisors = _allStaff
        .where((s) =>
            (s['is_supervisor'] as bool? ?? false) && s['id'] != currentId)
        .toList();
    if (supervisors.isEmpty) {
      _snack('No supervisors available');
      return;
    }
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
      builder: (_) => ListView(
        shrinkWrap: true,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text('Assign Supervisor',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
          ),
          ListTile(
            title: const Text('None'),
            onTap: () {
              setState(() => _selectedSupervisorId = null);
              Navigator.pop(context);
            },
          ),
          ...supervisors.map((s) => ListTile(
                title: Text(
                    '${s['first_name'] ?? ''} ${s['last_name'] ?? ''}'.trim()),
                onTap: () {
                  setState(() => _selectedSupervisorId = s['id'] as int);
                  Navigator.pop(context);
                },
              )),
          const SizedBox(height: 16),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final profile = _profile ?? {};

    // Supervisor permission checks (when a supervisor views a subordinate)
    final currentUser = ref.read(authProvider).user;
    final isSupervisorViewing = !_isSelf && !_isOwnerEditingOther &&
        (currentUser?.isSupervisor ?? false);
    final canViewSalary = _isOwnerEditingOther ||
        !isSupervisorViewing ||
        (currentUser?.supCanViewSalary ?? false);
    final canViewBankAccount = _isOwnerEditingOther ||
        !isSupervisorViewing ||
        (currentUser?.supCanViewBankAccount ?? false);
    final canViewAttendance = _isOwnerEditingOther ||
        !isSupervisorViewing ||
        (currentUser?.supCanViewAttendance ?? true);
    final canViewExpenses = _isOwnerEditingOther ||
        !isSupervisorViewing ||
        (currentUser?.supCanViewExpenses ?? true);
    final canEditProfileAsSupervisor = _isOwnerEditingOther ||
        !isSupervisorViewing ||
        (currentUser?.supCanEditProfile ?? false);

    final firstName = profile['first_name'] as String? ?? '';
    final lastName = profile['last_name'] as String? ?? '';
    final fullName = '$firstName $lastName'.trim();
    final employeeId = profile['employee_id'] as String? ?? '';
    final designation = profile['designation'] as String? ?? '';
    final role = profile['role'] as String? ?? 'staff';
    final isSupervisor = profile['is_supervisor'] as bool? ?? false;
    final profilePicUrl = profile['profile_picture_url'] as String?;
    final supervisorName = profile['supervisor_name'] as String?;

    final initials =
        '${firstName.isNotEmpty ? firstName[0].toUpperCase() : ''}${lastName.isNotEmpty ? lastName[0].toUpperCase() : ''}';
    final roleLabel = role == 'owner'
        ? 'Owner'
        : isSupervisor
            ? 'Supervisor'
            : 'Field Staff';

    final supervisorInList =
        _allStaff.where((s) => s['id'] == _selectedSupervisorId).toList();
    final supervisorLabel = _selectedSupervisorId != null
        ? (supervisorInList.isNotEmpty
            ? '${supervisorInList.first['first_name'] ?? ''} ${supervisorInList.first['last_name'] ?? ''}'
                .trim()
            : supervisorName ?? '—')
        : (supervisorName ?? '—');

    final staffTypeLabel = _kStaffTypes
        .firstWhere((t) => t['value'] == _staffType,
            orElse: () => {'value': 'regular', 'label': 'Regular'})['label']!;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Profile'),
        backgroundColor: Colors.white,
        elevation: 0,
        actions: [
          if (_isOwnerEditingOther && (profile['is_supervisor'] as bool? ?? false))
            IconButton(
              tooltip: 'Manage Permissions',
              icon: const Icon(Icons.shield_outlined),
              onPressed: () {
                final name =
                    '${profile['first_name'] ?? ''} ${profile['last_name'] ?? ''}'
                        .trim();
                context.push(
                    '/supervisor-permissions?staffId=${widget.staffId}&staffName=${Uri.encodeComponent(name)}');
              },
            ),
          if (_isSelf || _isOwnerEditingOther)
            IconButton(
              tooltip: 'Change Password',
              icon: const Icon(Icons.lock_reset_outlined),
              onPressed: _showChangePasswordDialog,
            ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _loadProfile,
        child: _loading 
            ? const Center(child: CircularProgressIndicator())
            : _profile == null
                ? const Center(child: Text('Failed to load profile.'))
                : Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 800),
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
          child: Column(
            children: [
              // ── Header ──────────────────────────────────────────────
              Container(
                color: Colors.white,
                padding: const EdgeInsets.fromLTRB(20, 28, 20, 20),
                child: Column(children: [
                   // Avatar
                  Stack(
                    children: [
                      Container(
                        width: 90,
                        height: 90,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: AppColors.primaryLight,
                          border: Border.all(
                              color: AppColors.primary.withValues(alpha: 0.4), width: 3),
                          image: profilePicUrl != null
                              ? DecorationImage(
                                  image: NetworkImage(profilePicUrl),
                                  fit: BoxFit.cover)
                              : null,
                        ),
                        child: profilePicUrl == null
                            ? Center(
                                child: Text(
                                  initials.isNotEmpty ? initials : 'S',
                                  style: const TextStyle(
                                      fontSize: 34,
                                      fontWeight: FontWeight.w800,
                                      color: AppColors.primary),
                                ),
                              )
                            : null,
                      ),
                      if (_isSelf)
                        Positioned(
                          bottom: 0,
                          right: 0,
                          child: GestureDetector(
                            onTap: _saving ? null : _pickAndUploadImage,
                            child: Container(
                              padding: const EdgeInsets.all(6),
                              decoration: const BoxDecoration(
                                color: AppColors.primary,
                                shape: BoxShape.circle,
                                boxShadow: [
                                  BoxShadow(
                                      color: Colors.black26,
                                      blurRadius: 4,
                                      offset: Offset(0, 2))
                                ],
                              ),
                              child: _saving
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Icon(Icons.camera_alt,
                                      color: Colors.white, size: 16),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text(
                    fullName.isNotEmpty
                        ? fullName
                        : profile['username'] as String? ?? '',
                    style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: AppColors.text),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      if (employeeId.isNotEmpty)
                        _Badge(
                          label: '#$employeeId',
                          bgColor: const Color(0xFFF1F5F9),
                          textColor: const Color(0xFF475569),
                        ),
                      _Badge(
                        label: roleLabel,
                        bgColor: role == 'owner'
                            ? const Color(0xFFFEF3C7)
                            : AppColors.primaryLight,
                        textColor: role == 'owner'
                            ? const Color(0xFFD97706)
                            : AppColors.primary,
                        icon: role == 'owner'
                            ? Icons.shield_rounded
                            : isSupervisor
                                ? Icons.shield_outlined
                                : Icons.person,
                      ),
                      if (designation.isNotEmpty)
                        _Badge(
                          label: designation,
                          bgColor: const Color(0xFFF0FDF4),
                          textColor: const Color(0xFF16A34A),
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  if (!_editing && canEditProfileAsSupervisor)
                    OutlinedButton.icon(
                      onPressed: () => setState(() => _editing = true),
                      icon: const Icon(Icons.edit_outlined,
                          size: 16, color: AppColors.primary),
                      label: const Text('Edit Profile',
                          style: TextStyle(
                              color: AppColors.primary,
                              fontWeight: FontWeight.w700)),
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(
                            color: AppColors.primary, width: 1.5),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                ]),
              ),

              const SizedBox(height: 16),

              // ── Profile Information ──────────────────────────────────
              _SectionCard(
                icon: Icons.person_outline,
                title: 'Profile Information',
                children: [
                  _InfoRow(
                      label: 'First Name',
                      controller: _firstNameCtrl,
                      editing: _editing),
                  _InfoRow(
                      label: 'Last Name',
                      controller: _lastNameCtrl,
                      editing: _editing),
                  _InfoRow(
                    label: 'Employee ID',
                    controller: _employeeIdCtrl,
                    editing: _isOwnerEditingOther && _editing,
                    placeholder: 'e.g. EMP-001',
                  ),
                  _InfoRow(
                    label: 'Designation',
                    controller: _designationCtrl,
                    editing: _editing,
                    placeholder: 'e.g. Medical Representative',
                  ),
                  if (_isOwnerEditingOther && _editing)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('STAFF TYPE',
                              style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF94A3B8),
                                  letterSpacing: 0.3)),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 10,
                            children: [
                              for (final t in _kStaffTypes)
                                GestureDetector(
                                  onTap: () =>
                                      setState(() => _staffType = t['value']!),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 14, vertical: 8),
                                    decoration: BoxDecoration(
                                      color: _staffType == t['value']
                                          ? AppColors.primary
                                          : const Color(0xFFF8FAFC),
                                      border: Border.all(
                                          color: _staffType == t['value']
                                              ? AppColors.primary
                                              : const Color(0xFFE2E8F0),
                                          width: 1.5),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(t['label']!,
                                        style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                            color: _staffType == t['value']
                                                ? Colors.white
                                                : const Color(0xFF475569))),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    )
                  else
                    _StaticRow(label: 'Staff Type', value: staffTypeLabel),
                  _InfoRow(
                    label: 'Contact Number',
                    controller: _phoneCtrl,
                    editing: _editing,
                    keyboardType: TextInputType.phone,
                  ),
                  _InfoRow(
                    label: 'Address',
                    controller: _addressCtrl,
                    editing: _editing,
                    multiline: true,
                  ),
                ],
              ),

              const SizedBox(height: 16),

              // ── Work Information ────────────────────────────────────
              if (role != 'owner')
                _SectionCard(
                  icon: Icons.work_outline,
                  title: 'Work Information',
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('REPORTING MANAGER',
                              style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF94A3B8),
                                  letterSpacing: 0.3)),
                          const SizedBox(height: 4),
                          if (_isOwnerEditingOther && _editing)
                            GestureDetector(
                              onTap: _pickSupervisor,
                              child: Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 10),
                                decoration: BoxDecoration(
                                  border: Border.all(
                                      color: const Color(0xFFE2E8F0),
                                      width: 1.5),
                                  borderRadius: BorderRadius.circular(10),
                                  color: const Color(0xFFF8FAFC),
                                ),
                                child: Row(children: [
                                  Expanded(
                                    child: Text(supervisorLabel,
                                        style: TextStyle(
                                            fontSize: 15,
                                            color: _selectedSupervisorId != null
                                                ? AppColors.primary
                                                : const Color(0xFF475569))),
                                  ),
                                  const Icon(Icons.chevron_right,
                                      size: 16, color: Color(0xFF94A3B8)),
                                ]),
                              ),
                            )
                          else
                            Text(supervisorName ?? '—',
                                style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w500,
                                    color: AppColors.text)),
                        ],
                      ),
                    ),
                    if (_isOwnerEditingOther && _editing) ...[
                      Padding(
                        padding: const EdgeInsets.only(bottom: 14),
                        child: Row(children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('SUPERVISOR ROLE',
                                    style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: Color(0xFF94A3B8),
                                        letterSpacing: 0.3)),
                                const SizedBox(height: 4),
                                Text(
                                  _isSupervisorToggle
                                      ? 'Supervisor — can manage staff'
                                      : 'Regular staff member',
                                  style: const TextStyle(
                                      fontSize: 14,
                                      color: Color(0xFF475569)),
                                ),
                              ],
                            ),
                          ),
                          Switch(
                            value: _isSupervisorToggle,
                            onChanged: (v) =>
                                setState(() => _isSupervisorToggle = v),
                            activeThumbColor: AppColors.primary,
                          ),
                        ]),
                      ),
                      // ── Expense Claim Toggle ────────────────────────
                      Padding(
                        padding: const EdgeInsets.only(bottom: 14),
                        child: Row(children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('EXPENSE CLAIMS',
                                    style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: Color(0xFF94A3B8),
                                        letterSpacing: 0.3)),
                                const SizedBox(height: 4),
                                Text(
                                  _isExpenseEnabled
                                      ? 'Staff can submit expense claims'
                                      : 'Expense claims disabled',
                                  style: const TextStyle(
                                      fontSize: 14,
                                      color: Color(0xFF475569)),
                                ),
                              ],
                            ),
                          ),
                          Switch(
                            value: _isExpenseEnabled,
                            onChanged: (v) =>
                                setState(() => _isExpenseEnabled = v),
                            activeThumbColor: AppColors.primary,
                          ),
                        ]),
                      ),
                    ] else ...[
                      _StaticRow(
                          label: 'Expense Claims',
                          value: (profile['is_expense_enabled'] as bool? ?? true)
                              ? 'Enabled'
                              : 'Disabled'),
                    ],
                    if (_isOwnerEditingOther || isSupervisorViewing)
                      Padding(padding: const EdgeInsets.only(bottom: 14),
                        child: StaffHandoverEditor(
                          key: _handoverKey, recipientId: widget.staffId, profileStyle: true,
                          saveSeparately: isSupervisorViewing,
                          disabled: _saving || (_isOwnerEditingOther && !_editing))),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('SHIFT',
                              style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF94A3B8),
                                  letterSpacing: 0.3)),
                          const SizedBox(height: 4),
                          if (_editing)
                            GestureDetector(
                              onTap: _pickShift,
                              child: Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 10),
                                decoration: BoxDecoration(
                                  border: Border.all(
                                      color: const Color(0xFFE2E8F0),
                                      width: 1.5),
                                  borderRadius: BorderRadius.circular(10),
                                  color: const Color(0xFFF8FAFC),
                                ),
                                child: Row(children: [
                                  Expanded(
                                    child: Text(_shift,
                                        style: const TextStyle(
                                            fontSize: 15,
                                            color: Color(0xFF475569))),
                                  ),
                                  const Icon(Icons.chevron_right,
                                      size: 16, color: Color(0xFF94A3B8)),
                                ]),
                              ),
                            )
                          else
                            Text(_shift,
                                style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w500,
                                    color: AppColors.text)),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('WEEKLY SAMPLE REQUEST DAY',
                              style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF94A3B8),
                                  letterSpacing: 0.3)),
                          const SizedBox(height: 4),
                          if (_editing)
                            GestureDetector(
                              onTap: _pickSampleRequestDay,
                              child: Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 10),
                                decoration: BoxDecoration(
                                  border: Border.all(
                                      color: const Color(0xFFE2E8F0),
                                      width: 1.5),
                                  borderRadius: BorderRadius.circular(10),
                                  color: const Color(0xFFF8FAFC),
                                ),
                                child: Row(children: [
                                  Expanded(
                                    child: Text(_sampleRequestDay,
                                        style: const TextStyle(
                                            fontSize: 15,
                                            color: Color(0xFF475569))),
                                  ),
                                  const Icon(Icons.chevron_right,
                                      size: 16, color: Color(0xFF94A3B8)),
                                ]),
                              ),
                            )
                          else
                            Text(_sampleRequestDay,
                                style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w500,
                                    color: AppColors.text)),
                        ],
                      ),
                    ),
                    _InfoRow(
                      label: 'Date of Joining',
                      controller: _dateOfJoiningCtrl,
                      editing: _isOwnerEditingOther && _editing,
                      placeholder: 'YYYY-MM-DD',
                    ),
                    if (canViewSalary)
                      _InfoRow(
                        label: 'Base Salary',
                        controller: _baseSalaryCtrl,
                        editing: _isOwnerEditingOther && _editing,
                        keyboardType: TextInputType.number,
                        prefix: '₹',
                      ),
                    if (canViewSalary)
                      _InfoRow(
                        label: 'Salary Cycle Start Day (1-31)',
                        controller: _salaryCycleDayCtrl,
                        editing: _isOwnerEditingOther && _editing,
                        keyboardType: TextInputType.number,
                        placeholder: '25 means 25th to 24th',
                      ),
                    if (canViewBankAccount)
                      _InfoRow(
                        label: 'Bank Account',
                        controller: _bankAccountCtrl,
                        editing: _isOwnerEditingOther && _editing,
                        placeholder: 'Account number',
                      ),
                  ],
                ),

              // ── Edit Actions ─────────────────────────────────────────
              if (_editing) ...[
                const SizedBox(height: 16),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _saving ? null : () {
                          setState(() => _editing = false);
                          _populateForm(_profile!);
                          _handoverKey.currentState?.reset();
                        },
                        style: OutlinedButton.styleFrom(
                            padding:
                                const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12))),
                        child: const Text('Cancel'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: AppButton(
                        label: 'Save Changes',
                        onPressed: _save,
                        isLoading: _saving,
                      ),
                    ),
                  ]),
                ),
              ],

              // ── Quick Actions ────────────────────────────────────────
              if (!_editing && role != 'owner') ...[
                const SizedBox(height: 16),
                _SectionCard(
                  icon: Icons.apps_outlined,
                  title: 'Quick Actions',
                  children: [
                    LayoutBuilder(builder: (context, constraints) {
                      final textScale =
                          MediaQuery.textScalerOf(context).scale(1);
                      final cols = constraints.maxWidth < 340 ? 2 : 4;
                      final ratio = cols == 2
                          ? (textScale > 1.2 ? 1.15 : 1.35)
                          : (textScale > 1.2 ? 0.72 : 0.85);
                      return GridView.count(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        crossAxisCount: cols,
                        mainAxisSpacing: 12,
                        crossAxisSpacing: 12,
                        childAspectRatio: ratio,
                        children: _isSelf
                          ? [
                              _QAButton(
                                icon: Icons.medical_services,
                                label: 'Log Visit',
                                color: const Color(0xFF3B82F6),
                                onTap: () => context.push('/visit-entry'),
                              ),
                              if (profile['is_expense_enabled'] as bool? ?? true)
                                _QAButton(
                                  icon: Icons.receipt,
                                  label: 'My Expenses',
                                  color: const Color(0xFF10B981),
                                  onTap: () => context.push(
                                      '/expenses?staffId=${profile['id']}'),
                                ),
                              _QAButton(
                                icon: Icons.timeline,
                                label: 'Timeline',
                                color: const Color(0xFF8B5CF6),
                                onTap: () => context.push(
                                    '/timeline?staffId=${profile['id']}'),
                              ),
                              _QAButton(
                                icon: Icons.account_balance_wallet,
                                label: 'My Salary',
                                color: const Color(0xFFF59E0B),
                                onTap: () => context
                                    .push('/salary?staffId=${profile['id']}'),
                              ),
                            ]
                          : [
                              if (canViewAttendance)
                                _QAButton(
                                  icon: Icons.calendar_today,
                                  label: 'Attendance',
                                  color: const Color(0xFF3B82F6),
                                  onTap: () => context.push(
                                      '/attendance?staffId=${profile['id']}'),
                                ),
                              if ((profile['is_expense_enabled'] as bool? ?? true) && canViewExpenses)
                                _QAButton(
                                  icon: Icons.receipt,
                                  label: 'Expenses',
                                  color: const Color(0xFF10B981),
                                  onTap: () => context.push(
                                      '/expenses?staffId=${profile['id']}'),
                                ),
                              if (canViewSalary)
                                _QAButton(
                                  icon: Icons.account_balance_wallet,
                                  label: 'Salary',
                                  color: const Color(0xFFF59E0B),
                                  onTap: () => context
                                      .push('/salary?staffId=${profile['id']}'),
                                ),
                            ],
                      );
                    }),
                  ],
                ),
              ],

              // ── Latest Salary ────────────────────────────────────────
              if (!_editing && role != 'owner' && _latestSalary != null && canViewSalary) ...[
                const SizedBox(height: 16),
                _buildLatestSalary(),
              ],

              // ── Logout ───────────────────────────────────────────────
              if (_isSelf && !_editing) ...[
                const SizedBox(height: 16),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: SizedBox(
                    width: double.infinity,
                    child: OutlinedButton(
                      onPressed: () async {
                        final confirm = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: const Text('Confirm Logout', style: TextStyle(fontWeight: FontWeight.bold)),
                            content: const Text('Are you sure you want to log out?'),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(ctx, false),
                                child: const Text('Cancel'),
                              ),
                              TextButton(
                                onPressed: () => Navigator.pop(ctx, true),
                                child: const Text('Logout', style: TextStyle(color: AppColors.danger)),
                              ),
                            ],
                          ),
                        );
                        if (confirm == true) {
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            ref.read(authProvider.notifier).logout();
                          });
                        }
                      },
                      style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.danger,
                          side: const BorderSide(color: AppColors.danger),
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12))),
                      child: const Text('Logout',
                          style: TextStyle(fontWeight: FontWeight.w700)),
                    ),
                  ),
                ),
              ],

              const SizedBox(height: 40),
            ],
          ),
        ),
      ),
      ),
      ),
    );
  }

  Widget _buildLatestSalary() {
    final s = _latestSalary!;
    final isFinalized = s['status'] == 'finalized';
    final monthIdx = (s['month'] as int? ?? 1) - 1;
    final monthName = _kMonths[monthIdx.clamp(0, 11)];
    final year = s['year'];
    double parseNum(dynamic v) =>
        v is num ? v.toDouble() : double.tryParse('$v') ?? 0;

    return _SectionCard(
      icon: Icons.account_balance_wallet_outlined,
      title: 'Latest Salary',
      trailing: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: isFinalized
              ? const Color(0xFFD1FAE5)
              : const Color(0xFFFEF3C7),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          isFinalized ? 'Finalized' : 'Draft',
          style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: isFinalized
                  ? const Color(0xFF10B981)
                  : const Color(0xFFD97706)),
        ),
      ),
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text('$monthName $year',
              style: const TextStyle(
                  fontSize: 13, color: AppColors.textSecondary)),
        ),
        LayoutBuilder(builder: (context, constraints) {
          final cols = constraints.maxWidth < 360 ? 2 : 3;
          return GridView.count(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisCount: cols,
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            childAspectRatio: cols == 2 ? 1.75 : 1.9,
            children: [
            _SalaryStat(
                label: 'Base',
                value:
                    '₹${parseNum(s['base_salary']).toStringAsFixed(0)}'),
            _SalaryStat(
                label: 'Days',
                value: '${s['present_days']}/${s['working_days']}'),
            _SalaryStat(
                label: 'Hours',
                value:
                    '${parseNum(s['total_hours']).toStringAsFixed(1)}h'),
            _SalaryStat(
                label: 'Expenses',
                value:
                    '₹${parseNum(s['total_expenses']).toStringAsFixed(0)}'),
            _SalaryStat(
                label: 'Deductions',
                value:
                    '₹${parseNum(s['deductions']).toStringAsFixed(0)}',
                color: const Color(0xFFEF4444)),
            _SalaryStat(
                label: 'Net',
                value:
                    '₹${parseNum(s['net_salary']).toStringAsFixed(0)}',
                color: const Color(0xFF10B981),
                bold: true),
          ],
        );
        }),
      ],
    );
  }
}

// ─── Sub-widgets ─────────────────────────────────────────────────────────────

class _SectionCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final List<Widget> children;
  final Widget? trailing;

  const _SectionCard({
    required this.icon,
    required this.title,
    required this.children,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
              color: Colors.black.withValues(alpha: 0.05),
              blurRadius: 6,
              offset: const Offset(0, 1)),
        ],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Row(children: [
            Icon(icon, size: 16, color: AppColors.primary),
            const SizedBox(width: 8),
            Text(title.toUpperCase(),
                style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF334155),
                    letterSpacing: 0.5)),
          ]),
          if (trailing != null) trailing!,
        ]),
        const Divider(height: 20, color: Color(0xFFF1F5F9)),
        ...children,
      ]),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final String label;
  final TextEditingController controller;
  final bool editing;
  final TextInputType keyboardType;
  final bool multiline;
  final String? placeholder;
  final String? prefix;

  const _InfoRow({
    required this.label,
    required this.controller,
    this.editing = true,
    this.keyboardType = TextInputType.text,
    this.multiline = false,
    this.placeholder,
    this.prefix,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label.toUpperCase(),
            style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: Color(0xFF94A3B8),
                letterSpacing: 0.3)),
        const SizedBox(height: 4),
        if (editing)
          Row(children: [
            if (prefix != null) ...[
              Text(prefix!,
                  style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: AppColors.text)),
              const SizedBox(width: 4),
            ],
            Expanded(
              child: TextField(
                controller: controller,
                keyboardType: keyboardType,
                maxLines: multiline ? 3 : 1,
                style:
                    const TextStyle(fontSize: 15, color: AppColors.text),
                decoration: InputDecoration(
                  hintText: placeholder ?? label,
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 10),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(
                        color: Color(0xFFE2E8F0), width: 1.5),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(
                        color: Color(0xFFE2E8F0), width: 1.5),
                  ),
                  filled: true,
                  fillColor: const Color(0xFFF8FAFC),
                ),
              ),
            ),
          ])
        else
          Text(
            controller.text.isNotEmpty
                ? '${prefix ?? ''}${controller.text}'
                : '—',
            style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w500,
                color: AppColors.text),
          ),
      ]),
    );
  }
}

class _StaticRow extends StatelessWidget {
  final String label;
  final String value;

  const _StaticRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label.toUpperCase(),
            style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: Color(0xFF94A3B8),
                letterSpacing: 0.3)),
        const SizedBox(height: 4),
        Text(value,
            style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w500,
                color: AppColors.text)),
      ]),
    );
  }
}

class _Badge extends StatelessWidget {
  final String label;
  final Color bgColor;
  final Color textColor;
  final IconData? icon;

  const _Badge({
    required this.label,
    required this.bgColor,
    required this.textColor,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
          color: bgColor, borderRadius: BorderRadius.circular(8)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[
          Icon(icon, size: 12, color: textColor),
          const SizedBox(width: 4),
        ],
        Text(label,
            style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: textColor)),
      ]),
    );
  }
}

class _QAButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  const _QAButton({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(icon, color: color, size: 22),
        ),
        const SizedBox(height: 6),
        Text(
          label,
          textAlign: TextAlign.center,
          style: const TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: AppColors.text),
        ),
      ]),
    );
  }
}

class _SalaryStat extends StatelessWidget {
  final String label;
  final String value;
  final Color? color;
  final bool bold;

  const _SalaryStat({
    required this.label,
    required this.value,
    this.color,
    this.bold = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        Text(label,
            style: const TextStyle(
                fontSize: 10, color: AppColors.textSecondary)),
        const SizedBox(height: 2),
        Text(
          value,
          style: TextStyle(
            fontSize: bold ? 13 : 12,
            fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
            color: color ?? AppColors.text,
          ),
        ),
      ]),
    );
  }
}
