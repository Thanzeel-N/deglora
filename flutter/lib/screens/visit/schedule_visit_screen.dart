import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/constants/app_colors.dart';
import '../../providers/auth_provider.dart';
import '../../services/auth_service.dart';
import '../../services/doctor_service.dart';
import '../../services/hospital_service.dart';
import '../../services/visit_service.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_page_content.dart';

class ScheduleVisitScreen extends ConsumerStatefulWidget {
  final int? doctorId;
  final int? staffId;
  const ScheduleVisitScreen({super.key, this.doctorId, this.staffId});

  @override
  ConsumerState<ScheduleVisitScreen> createState() =>
      _ScheduleVisitScreenState();
}

class _ScheduleVisitScreenState extends ConsumerState<ScheduleVisitScreen> {
  final _visitService = VisitService();
  final _doctorService = DoctorService();
  final _hospitalService = HospitalService();
  final _authService = AuthService();
  final _notesCtrl = TextEditingController();

  List<Map<String, dynamic>> _doctors = [];
  List<Map<String, dynamic>> _hospitals = [];
  List<Map<String, dynamic>> _staffList = [];

  int? _doctorId;
  String? _doctorName;
  int? _hospitalId;
  String? _hospitalName;
  int? _assignedStaffId;
  String? _assignedStaffName;
  DateTime? _scheduledDate;
  TimeOfDay? _scheduledTime;

  bool _initializing = true;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _init();
    });
  }

  @override
  void dispose() {
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    final auth = ref.read(authProvider);
    final isOwnerOrSup = auth.isOwner || auth.isSupervisor;
    try {
      final futures = <Future>[
        _doctorService.list(),
        _hospitalService.list(),
        if (isOwnerOrSup) _authService.listStaff(),
      ];
      final results = await Future.wait(futures);
      _doctors = List<Map<String, dynamic>>.from(results[0] as List);
      _hospitals = List<Map<String, dynamic>>.from(results[1] as List);
      if (isOwnerOrSup && results.length > 2) {
        _staffList = results[2] as List<Map<String, dynamic>>;
      }

      if (widget.doctorId != null) {
        final match =
            _doctors.where((d) => d['id'] == widget.doctorId).firstOrNull;
        if (match != null) {
          _doctorId = match['id'] as int;
          _doctorName = match['name'] as String;
        }
      }
      if (widget.staffId != null) {
        final match =
            _staffList.where((s) => s['id'] == widget.staffId).firstOrNull;
        if (match != null) {
          _assignedStaffId = match['id'] as int;
          _assignedStaffName =
              '${match['first_name'] ?? ''} ${match['last_name'] ?? ''}'.trim();
        }
      }
    } catch (_) {}
    if (mounted) setState(() => _initializing = false);
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _scheduledDate ?? now.add(const Duration(days: 1)),
      firstDate: now,
      lastDate: now.add(const Duration(days: 365)),
    );
    if (picked != null) setState(() => _scheduledDate = picked);
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _scheduledTime ?? TimeOfDay.now(),
    );
    if (picked != null) setState(() => _scheduledTime = picked);
  }

  String _formatDate(DateTime d) =>
      '${d.toLocal().toString().split(' ')[0].split('-').reversed.join('/')}';

  String _formatTime(TimeOfDay t) {
    final hour = t.hourOfPeriod == 0 ? 12 : t.hourOfPeriod;
    final min = t.minute.toString().padLeft(2, '0');
    final period = t.period == DayPeriod.am ? 'AM' : 'PM';
    return '$hour:$min $period';
  }

  Future<void> _submit() async {
    if (_doctorId == null || _scheduledDate == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Please select a doctor and date')));
      return;
    }
    setState(() => _loading = true);
    try {
      final y = _scheduledDate!.year;
      final m = _scheduledDate!.month.toString().padLeft(2, '0');
      final d = _scheduledDate!.day.toString().padLeft(2, '0');
      final payload = <String, dynamic>{
        'doctor': _doctorId,
        if (_hospitalId != null) 'hospital': _hospitalId,
        'scheduled_date': '$y-$m-$d',
        if (_scheduledTime != null)
          'scheduled_time':
              '${_scheduledTime!.hour.toString().padLeft(2, '0')}:${_scheduledTime!.minute.toString().padLeft(2, '0')}:00',
        if (_notesCtrl.text.trim().isNotEmpty) 'notes': _notesCtrl.text.trim(),
        if (_assignedStaffId != null) 'staff': _assignedStaffId,
      };
      await _visitService.createScheduled(payload);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Visit scheduled successfully!'),
          backgroundColor: AppColors.success));
      context.pop();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Failed to schedule visit')));
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    final isOwnerOrSup = auth.isOwner || auth.isSupervisor;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('Schedule Visit')),
      body: _initializing
          ? const Center(child: CircularProgressIndicator())
          : AppPageContent(
              maxWidth: 760,
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Doctor card (if pre-selected)
                  if (_doctorName != null) ...[
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: AppColors.border)),
                      child: Row(children: [
                        Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                              color: AppColors.primaryLight,
                              shape: BoxShape.circle),
                          child: const Icon(Icons.person,
                              color: AppColors.primary, size: 20),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Scheduling visit for',
                                  style: TextStyle(
                                      fontSize: 11,
                                      color: AppColors.textSecondary)),
                              Text('Dr. $_doctorName',
                                  style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.text)),
                            ],
                          ),
                        ),
                        TextButton(
                          onPressed: () => setState(() {
                            _doctorId = null;
                            _doctorName = null;
                          }),
                          child: const Text('Change'),
                        ),
                      ]),
                    ),
                    const SizedBox(height: 16),
                  ],

                  // Doctor dropdown (if not pre-set)
                  if (_doctorName == null) ...[
                    _label('Doctor *'),
                    _dropdownTile(
                      icon: Icons.person_outline,
                      text: 'Select Doctor',
                      hasValue: false,
                      onTap: () => _showSearchSheet(
                        title: 'Select Doctor',
                        items: _doctors,
                        labelFn: (d) => d['name'] as String? ?? '',
                        subFn: (d) => d['specialization'] as String? ?? '',
                        onSelect: (d) => setState(() {
                          _doctorId = d['id'] as int;
                          _doctorName = d['name'] as String;
                        }),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],

                  // Hospital dropdown
                  _label('Hospital (optional)'),
                  _dropdownTile(
                    icon: Icons.local_hospital_outlined,
                    text: _hospitalName ?? 'Select Hospital',
                    hasValue: _hospitalName != null,
                    onTap: () => _showSearchSheet(
                      title: 'Select Hospital',
                      items: _hospitals,
                      labelFn: (h) => h['name'] as String? ?? '',
                      allowClear: true,
                      onClear: () => setState(() {
                        _hospitalId = null;
                        _hospitalName = null;
                      }),
                      onSelect: (h) => setState(() {
                        _hospitalId = h['id'] as int;
                        _hospitalName = h['name'] as String;
                      }),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Staff assignment (owner/supervisor only)
                  if (isOwnerOrSup && _staffList.isNotEmpty) ...[
                    _label('Assign to Staff'),
                    _dropdownTile(
                      icon: Icons.badge_outlined,
                      text: _assignedStaffName ?? 'Assign to staff member',
                      hasValue: _assignedStaffName != null,
                      onTap: () => _showSearchSheet(
                        title: 'Assign to Staff',
                        items: _staffList,
                        labelFn: (s) =>
                            '${s['first_name'] ?? ''} ${s['last_name'] ?? ''}'.trim(),
                        allowClear: true,
                        onClear: () => setState(() {
                          _assignedStaffId = null;
                          _assignedStaffName = null;
                        }),
                        onSelect: (s) => setState(() {
                          _assignedStaffId = s['id'] as int;
                          _assignedStaffName =
                              '${s['first_name'] ?? ''} ${s['last_name'] ?? ''}'
                                  .trim();
                        }),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],

                  // Date picker
                  const Text('Scheduled Date *',
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppColors.text)),
                  const SizedBox(height: 6),
                  GestureDetector(
                    onTap: _pickDate,
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFD1D5DB))),
                      child: Row(children: [
                        Icon(Icons.calendar_today_outlined,
                            color: AppColors.primary, size: 20),
                        const SizedBox(width: 10),
                        Text(
                            _scheduledDate == null
                                ? 'Select date'
                                : _formatDate(_scheduledDate!),
                            style: TextStyle(
                                fontSize: 14,
                                color: _scheduledDate == null
                                    ? AppColors.gray
                                    : AppColors.text)),
                        const Spacer(),
                        const Icon(Icons.chevron_right,
                            color: AppColors.textSecondary, size: 18),
                      ]),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Time picker (optional)
                  const Text('Scheduled Time (optional)',
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppColors.text)),
                  const SizedBox(height: 6),
                  GestureDetector(
                    onTap: _pickTime,
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFD1D5DB))),
                      child: Row(children: [
                        const Icon(Icons.access_time,
                            color: AppColors.primary, size: 20),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                              _scheduledTime == null
                                  ? 'Tap to set time'
                                  : _formatTime(_scheduledTime!),
                              style: TextStyle(
                                  fontSize: 14,
                                  color: _scheduledTime == null
                                      ? AppColors.gray
                                      : AppColors.text)),
                        ),
                        if (_scheduledTime != null)
                          GestureDetector(
                            onTap: () =>
                                setState(() => _scheduledTime = null),
                            child: const Icon(Icons.close,
                                size: 18, color: AppColors.textSecondary),
                          ),
                        if (_scheduledTime == null)
                          const Icon(Icons.chevron_right,
                              color: AppColors.textSecondary, size: 18),
                      ]),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Notes
                  const Text('Notes',
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppColors.text)),
                  const SizedBox(height: 6),
                  TextField(
                    controller: _notesCtrl,
                    maxLines: 3,
                    decoration: InputDecoration(
                      hintText: 'Any notes for this visit...',
                      hintStyle:
                          const TextStyle(color: AppColors.textSecondary),
                      filled: true,
                      fillColor: Colors.white,
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide:
                              const BorderSide(color: Color(0xFFD1D5DB))),
                      enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide:
                              const BorderSide(color: Color(0xFFD1D5DB))),
                    ),
                  ),
                  const SizedBox(height: 28),

                  AppButton(
                    label: 'Schedule Visit',
                    isLoading: _loading,
                    onPressed: _submit,
                  ),
                  const SizedBox(height: 40),
                ],
              ),
              ),
            ),
    );
  }

  // ── Helpers ────────────────────────────────────────────────────

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(text,
            style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.text)),
      );

  Widget _dropdownTile({
    required IconData icon,
    required String text,
    required bool hasValue,
    required VoidCallback onTap,
  }) =>
      GestureDetector(
        onTap: onTap,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          margin: const EdgeInsets.only(bottom: 0),
          decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFD1D5DB))),
          child: Row(children: [
            Icon(icon, color: AppColors.primary, size: 20),
            const SizedBox(width: 10),
            Expanded(
                child: Text(text,
                    style: TextStyle(
                        fontSize: 14,
                        color: hasValue ? AppColors.text : AppColors.gray))),
            const Icon(Icons.chevron_right,
                color: AppColors.textSecondary, size: 18),
          ]),
        ),
      );

  void _showSearchSheet({
    required String title,
    required List<Map<String, dynamic>> items,
    required String Function(Map<String, dynamic>) labelFn,
    String Function(Map<String, dynamic>)? subFn,
    required void Function(Map<String, dynamic>) onSelect,
    bool allowClear = false,
    VoidCallback? onClear,
  }) {
    String search = '';
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => StatefulBuilder(
        builder: (ctx, setBS) {
          final filtered = items.where((i) {
            if (search.isEmpty) return true;
            final q = search.toLowerCase();
            return labelFn(i).toLowerCase().contains(q) ||
                (subFn != null && subFn(i).toLowerCase().contains(q));
          }).toList();
          return Padding(
            padding:
                EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
            child: Container(
              constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(ctx).size.height * 0.7),
              padding: const EdgeInsets.all(20),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Row(mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                  Text(title,
                      style: const TextStyle(
                          fontSize: 18, fontWeight: FontWeight.w700)),
                  IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(ctx)),
                ]),
                TextField(
                  autofocus: true,
                  onChanged: (v) => setBS(() => search = v),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search, size: 18),
                    hintText: 'Search...',
                    filled: true,
                    fillColor: AppColors.grayLight,
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide:
                            const BorderSide(color: AppColors.border)),
                  ),
                ),
                const SizedBox(height: 8),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      if (allowClear)
                        ListTile(
                          leading: const Icon(Icons.clear,
                              color: AppColors.textSecondary),
                          title: const Text('None',
                              style:
                                  TextStyle(color: AppColors.textSecondary)),
                          onTap: () {
                            onClear?.call();
                            Navigator.pop(ctx);
                          },
                        ),
                      ...filtered.map((i) => ListTile(
                            title: Text(labelFn(i)),
                            subtitle: subFn != null && subFn(i).isNotEmpty
                                ? Text(subFn(i),
                                    style: const TextStyle(
                                        fontSize: 12,
                                        color: AppColors.textSecondary))
                                : null,
                            onTap: () {
                              onSelect(i);
                              Navigator.pop(ctx);
                            },
                          )),
                    ],
                  ),
                ),
              ]),
            ),
          );
        },
      ),
    );
  }
}

