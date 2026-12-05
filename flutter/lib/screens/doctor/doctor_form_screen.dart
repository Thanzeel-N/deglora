import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/constants/app_colors.dart';
import '../../services/doctor_service.dart';
import '../../services/supervisor_service.dart';
import '../../providers/auth_provider.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_page_content.dart';

class DoctorFormScreen extends ConsumerStatefulWidget {
  final int? id;
  const DoctorFormScreen({super.key, this.id});

  @override
  ConsumerState<DoctorFormScreen> createState() => _DoctorFormScreenState();
}

class _DoctorFormScreenState extends ConsumerState<DoctorFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _specCtrl = TextEditingController();
  final _doctorService = DoctorService();
  final _hospitalNameCtrl = TextEditingController();

  List<Map<String, dynamic>> _staff = [];
  int? _selectedStaffId;
  bool _staffLoadFailed = false;
  bool get _canAssignStaff => !_isEdit && ref.read(authProvider).isSupervisor;
  bool _isActive = true;
  bool _loading = true;
  bool _saving = false;

  bool get _isEdit => widget.id != null;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _specCtrl.dispose();
    _hospitalNameCtrl.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    await Future.wait([
      if (_canAssignStaff) _loadStaff(),
      if (_isEdit) _loadDoctor() else Future.value(),
    ]);
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _loadStaff() async {
    try {
      final data = await SupervisorService().subordinates();
      final userId = ref.read(authProvider).user?.id;
      if (mounted) {
        setState(() {
          _staff = (data as List)
              .map((s) => Map<String, dynamic>.from(s as Map))
              .where((s) => s['role'] == 'staff' && s['supervisor'] == userId)
              .toList();
          _staffLoadFailed = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _staffLoadFailed = true);
    }
  }

  Future<void> _loadDoctor() async {
    try {
      final d = await _doctorService.get(widget.id!);
      if (mounted) {
        _nameCtrl.text = d['name'] as String? ?? '';
        _specCtrl.text = d['specialization'] as String? ?? '';
        _hospitalNameCtrl.text = d['hospital_name'] as String? ?? '';
        _isActive = (d['is_active'] as bool?) ?? true;
      }
    } catch (_) {}
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() => _saving = true);
    try {
      final payload = <String, dynamic>{
        'name': _nameCtrl.text.trim(),
        'specialization': _specCtrl.text.trim(),
        if (!_isEdit) 'is_active': _isActive,
        if (_canAssignStaff && _selectedStaffId != null) 'staff_id': _selectedStaffId,
        'hospital_name': _hospitalNameCtrl.text.trim(),
      };
      if (_isEdit) {
        await _doctorService.update(widget.id!, payload);
      } else {
        await _doctorService.create(payload);
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(_isEdit ? 'Failed to update doctor' : 'Failed to create doctor')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: Text(_isEdit ? 'Edit Doctor' : 'Add Doctor')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : AppPageContent(child: Form(
              key: _formKey,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.04), blurRadius: 6)],
                    ),
                    child: Column(children: [
                      if (_canAssignStaff) ...[
                        DropdownButtonFormField<int>(
                          initialValue: _selectedStaffId,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Add doctor under',
                            helperText: 'Choose yourself or a staff member reporting to you.',
                            helperMaxLines: 2,
                            border: OutlineInputBorder(),
                          ),
                          items: [
                            const DropdownMenuItem<int>(value: null, child: Text('Myself')),
                            ..._staff.map((s) {
                              final name = '${s['first_name'] ?? ''} ${s['last_name'] ?? ''}'.trim();
                              return DropdownMenuItem<int>(
                                value: s['id'] as int,
                                child: Text(name.isEmpty ? '${s['username']}' : '$name (${s['username']})',
                                    overflow: TextOverflow.ellipsis),
                              );
                            }),
                          ],
                          onChanged: (value) => setState(() => _selectedStaffId = value),
                        ),
                        if (_staffLoadFailed)
                          TextButton.icon(
                            onPressed: _loadStaff,
                            icon: const Icon(Icons.refresh),
                            label: const Text('Could not load staff. Tap to retry.'),
                          )
                        else if (_staff.isEmpty)
                          const Text('No staff currently report to you.'),
                        const SizedBox(height: 14),
                      ],
                      TextFormField(
                        controller: _nameCtrl,
                        textCapitalization: TextCapitalization.words,
                        validator: (v) => (v?.trim().isEmpty ?? true) ? 'Name is required' : null,
                        decoration: InputDecoration(
                          labelText: 'Doctor Name',
                          prefixIcon: const Icon(Icons.person_outlined, size: 18),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          filled: true,
                          fillColor: AppColors.background,
                        ),
                      ),
                      const SizedBox(height: 14),
                      TextFormField(
                        controller: _specCtrl,
                        textCapitalization: TextCapitalization.words,
                        decoration: InputDecoration(
                          labelText: 'Specialization',
                          prefixIcon: const Icon(Icons.medical_services_outlined, size: 18),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          filled: true,
                          fillColor: AppColors.background,
                        ),
                      ),
                      const SizedBox(height: 14),
                      TextFormField(
                        controller: _hospitalNameCtrl,
                        textCapitalization: TextCapitalization.words,
                        maxLength: 255,
                        decoration: InputDecoration(
                          labelText: 'Hospital / clinic name (optional)',
                          prefixIcon: const Icon(Icons.local_hospital_outlined, size: 18),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          filled: true,
                          fillColor: AppColors.background,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: _isActive ? Colors.green.withValues(alpha: 0.05) : Colors.orange.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: _isActive ? Colors.green.withValues(alpha: 0.3) : Colors.orange.withValues(alpha: 0.4),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              _isActive ? Icons.check_circle_outline : Icons.pause_circle_outline,
                              color: _isActive ? Colors.green[700] : Colors.orange[800],
                              size: 22,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _isActive ? 'Doctor Status: Active' : 'Doctor Status: Inactive (Deactivated)',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 14,
                                      color: _isActive ? Colors.green[900] : Colors.orange[900],
                                    ),
                                  ),
                                  Text(
                                    _isEdit ? 'Manage staff activation from the doctor profile.' : _isActive
                                        ? 'Visible in active lists & visit logs.'
                                        : 'Resigned / On break. Preserves all past history.',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: _isActive ? Colors.green[700] : Colors.orange[800],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Switch(
                              value: _isActive,
                              activeTrackColor: Colors.green[600],
                              onChanged: _isEdit ? null : (v) => setState(() => _isActive = v),
                            ),
                          ],
                        ),
                      ),
                    ]),
                  ),
                  const SizedBox(height: 24),
                  AppButton(
                    label: _isEdit ? 'Save Changes' : 'Create Doctor',
                    onPressed: _save,
                    isLoading: _saving,
                  ),
                ],
              ),
            )),
    );
  }
}

