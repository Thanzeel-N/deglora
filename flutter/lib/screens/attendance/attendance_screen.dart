import 'package:flutter/material.dart';
import '../../widgets/confirm_removal.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/constants/app_colors.dart';
import '../../providers/auth_provider.dart';
import '../../services/attendance_service.dart';
import '../../services/auth_service.dart';
import '../../utils/helpers.dart';
import '../../utils/reports_pdf.dart';
import '../../widgets/app_page_content.dart';
import 'leave_requests_screen.dart';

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
const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _monthNamesShort = [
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
const _attTypes = [
  'present',
  'absent',
  'leave',
  'half_day',
  'holiday',
  'weekend'
];

class AttendanceScreen extends ConsumerStatefulWidget {
  final int? staffId;
  const AttendanceScreen({super.key, this.staffId});

  @override
  ConsumerState<AttendanceScreen> createState() => _AttendanceScreenState();
}

class _AttendanceScreenState extends ConsumerState<AttendanceScreen> {
  final _service = AttendanceService();
  final _govtHolidayService = GovtHolidayService();
  final _leaveService = LeaveApplicationService();
  final _authService = AuthService();

  // Monthly view state
  List<dynamic> _records = [];
  Map<String, dynamic> _summary = {};
  bool _loading = true;
  late int _month;
  late int _year;
  String _statusFilter = 'all';

  // Owner daily view state
  late DateTime _selectedDate;
  List<Map<String, dynamic>> _allStaff = [];
  Map<int, Map<String, dynamic>> _attendanceByStaff = {};
  Map<String, dynamic> _dailySummary = {};
  List<Map<String, dynamic>> _govtHolidays = [];
  final Set<int> _saving = {};
  final Set<int> _expanded = {};
  String _search = '';

  // Leave application state
  List<Map<String, dynamic>> _pendingLeaves = [];
  bool _showLeaveSection = false;
  String? _leaveLoadError;
  bool _submittingLeave = false;
  final Set<int> _reviewingLeaves = {};

  Future<void> _openLeaveRequests() async {
    final auth = ref.read(authProvider);
    if (auth.user == null) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => LeaveRequestsScreen(
            userId: auth.user!.id,
            canReview: auth.isOwner || auth.isSupervisor,
            staffId: widget.staffId)));
    if (mounted) await _load();
  }

  // Print state
  bool _isPrinting = false;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _month = now.month;
    _year = now.year;
    _selectedDate = now;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  Future<void> _load() async {
    final isOwner = ref.read(authProvider).isOwner;
    if (isOwner && widget.staffId == null) {
      await _loadOwnerDaily();
    } else {
      await _loadMonthly();
    }
  }

  // ── Owner daily ──────────────────────────────────────────────────────

  String get _dateStr {
    final d = _selectedDate;
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  String get _displayDate {
    final d = _selectedDate;
    return '${d.day} ${_monthNamesShort[d.month - 1]} | ${_weekdays[d.weekday - 1]}';
  }

  Future<void> _loadOwnerDaily() async {
    setState(() => _loading = true);
    List<Map<String, dynamic>> staffList = const [];
    Map<String, dynamic> attData = const {'records': [], 'summary': {}};
    List<Map<String, dynamic>> leaveList = const [];
    String? leaveLoadError;
    List<Map<String, dynamic>> holidays = const [];

    try {
      staffList = await _authService.listStaff();
    } catch (_) {}

    try {
      attData = await _service.list(params: {'date': _dateStr});
    } catch (_) {}

    try {
      final rawLeave = await _leaveService.list(params: {'status': 'pending'});
      leaveList = rawLeave
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    } catch (e) {
      leaveLoadError = leaveErrorMessage(e);
    }

    try {
      holidays = await _govtHolidayService.list(
        params: {
          'month': _selectedDate.month,
          'year': _selectedDate.year,
        },
      );
    } catch (_) {}

    final records = attData['records'] as List? ?? [];
    final byStaff = <int, Map<String, dynamic>>{};
    for (final r in records) {
      final rec = r as Map<String, dynamic>;
      final sid = rec['staff'] as int? ?? rec['staff_id'] as int?;
      if (sid != null) byStaff[sid] = rec;
    }

    final filteredStaff = staffList.where((s) {
      final role = (s['role'] as String? ?? '').toLowerCase().trim();
      return role != 'owner';
    }).toList();

    if (!mounted) return;
    setState(() {
      _allStaff = filteredStaff;
      _attendanceByStaff = byStaff;
      _dailySummary = attData['summary'] as Map<String, dynamic>? ?? {};
      _pendingLeaves = leaveList;
      _leaveLoadError = leaveLoadError;
      _govtHolidays = holidays;
      _loading = false;
    });
  }

  void _changeDay(int delta) {
    final next = _selectedDate.add(Duration(days: delta));
    if (delta > 0 && next.isAfter(DateTime.now())) return;
    setState(() => _selectedDate = next);
    _loadOwnerDaily();
  }

  List<Map<String, dynamic>> get _filteredStaff {
    if (_search.isEmpty) return _allStaff;
    final q = _search.toLowerCase();
    return _allStaff.where((s) {
      final firstName = (s['first_name'] as String?)?.toLowerCase() ?? '';
      final lastName = (s['last_name'] as String?)?.toLowerCase() ?? '';
      final fullName = '$firstName $lastName'.trim();
      final fallback = ((s['full_name'] as String?)?.toLowerCase() ??
          (s['name'] as String?)?.toLowerCase() ??
          '');
      final searchText = fullName.isNotEmpty ? fullName : fallback;
      return searchText.contains(q);
    }).toList();
  }

  Future<void> _quickMark(int staffId, String attType) async {
    if (_saving.contains(staffId)) return;
    setState(() => _saving.add(staffId));
    try {
      await _service.mark({
        'staff_id': staffId,
        'date': _dateStr,
        'attendance_type': attType,
      });
      await _loadOwnerDaily();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Failed to save attendance')));
      }
    } finally {
      if (mounted) setState(() => _saving.remove(staffId));
    }
  }

  Future<void> _showPunchInDialog(int staffId, String staffName) async {
    TimeOfDay? punchIn;
    TimeOfDay? punchOut;
    final existing = _attendanceByStaff[staffId];
    final inStr = existing?['punch_in_time'] as String?;
    final outStr = existing?['punch_out_time'] as String?;
    punchIn = _parseTimeOfDay(inStr);
    punchOut = _parseTimeOfDay(outStr);
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setLocal) {
        return AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(staffName,
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w700)),
              Text('Mark Present — $_displayDate',
                  style: const TextStyle(
                      fontSize: 12, color: AppColors.textSecondary)),
            ],
          ),
          contentPadding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            GestureDetector(
              onTap: () async {
                final t = await showTimePicker(
                    context: ctx,
                    initialTime:
                        punchIn ?? const TimeOfDay(hour: 9, minute: 0));
                if (t != null) setLocal(() => punchIn = t);
              },
              child: InputDecorator(
                decoration: InputDecoration(
                  labelText: 'Punch In *',
                  prefixIcon: const Icon(Icons.login, size: 18),
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10)),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                ),
                child: Text(
                    punchIn != null ? punchIn!.format(ctx) : 'Tap to set',
                    style: TextStyle(
                        fontSize: 14,
                        color: punchIn != null
                            ? AppColors.text
                            : AppColors.textSecondary)),
              ),
            ),
            const SizedBox(height: 12),
            GestureDetector(
              onTap: () async {
                final t = await showTimePicker(
                    context: ctx,
                    initialTime:
                        punchOut ?? const TimeOfDay(hour: 18, minute: 0));
                if (t != null) setLocal(() => punchOut = t);
              },
              child: InputDecorator(
                decoration: InputDecoration(
                  labelText: 'Punch Out (optional)',
                  prefixIcon: const Icon(Icons.logout, size: 18),
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10)),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                  suffixIcon: punchOut != null
                      ? IconButton(
                          icon: const Icon(Icons.close, size: 16),
                          onPressed: () => setLocal(() => punchOut = null),
                        )
                      : null,
                ),
                child: Text(
                    punchOut != null ? punchOut!.format(ctx) : 'Optional',
                    style: TextStyle(
                        fontSize: 14,
                        color: punchOut != null
                            ? AppColors.text
                            : AppColors.textSecondary)),
              ),
            ),
            const SizedBox(height: 4),
          ]),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel')),
            FilledButton(
                onPressed:
                    punchIn == null ? null : () => Navigator.pop(ctx, true),
                child: const Text('Mark')),
          ],
        );
      }),
    );
    if (saved != true || punchIn == null) return;
    // Mark as 'present' when punch-in is set (punch-out is optional)
    final attType = 'present';
    final payload = <String, dynamic>{
      'staff_id': staffId,
      'date': _dateStr,
      'attendance_type': attType,
      'punch_in_time':
          '${punchIn!.hour.toString().padLeft(2, '0')}:${punchIn!.minute.toString().padLeft(2, '0')}',
    };
    if (punchOut != null) {
      payload['punch_out_time'] =
          '${punchOut!.hour.toString().padLeft(2, '0')}:${punchOut!.minute.toString().padLeft(2, '0')}';
    }
    setState(() => _saving.add(staffId));
    try {
      await _service.mark(payload);
      await _loadOwnerDaily();
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Failed: $e')));
    } finally {
      if (mounted) setState(() => _saving.remove(staffId));
    }
  }

  Future<void> _showOwnerEditDialog(int staffId, String staffName) async {
    final existing = _attendanceByStaff[staffId];
    String attType = existing?['attendance_type'] as String? ?? 'present';
    TimeOfDay? punchIn;
    TimeOfDay? punchOut;
    final inStr = existing?['punch_in_time'] as String?;
    final outStr = existing?['punch_out_time'] as String?;
    punchIn = _parseTimeOfDay(inStr);
    punchOut = _parseTimeOfDay(outStr);
    final remarksCtrl =
        TextEditingController(text: existing?['remarks'] as String? ?? '');
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setLocal) {
        return AlertDialog(
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(staffName,
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w700)),
              Text(_displayDate,
                  style: const TextStyle(
                      fontSize: 12, color: AppColors.textSecondary)),
            ],
          ),
          contentPadding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: ['present', 'absent', 'half_day', 'leave', 'holiday']
                    .map((t) {
                  final active = attType == t;
                  final c = _attColor(t);
                  return GestureDetector(
                    onTap: () => setLocal(() => attType = t),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 7),
                      decoration: BoxDecoration(
                        color: active ? c : Colors.transparent,
                        borderRadius: BorderRadius.circular(20),
                        border:
                            Border.all(color: active ? c : AppColors.border),
                      ),
                      child: Text(
                          t == 'half_day'
                              ? 'Half Day'
                              : t[0].toUpperCase() + t.substring(1),
                          style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: active
                                  ? Colors.white
                                  : AppColors.textSecondary)),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 14),
              if (attType == 'present' || attType == 'half_day') ...[
                Row(children: [
                  Expanded(
                    child: GestureDetector(
                      onTap: () async {
                        final t = await showTimePicker(
                            context: ctx,
                            initialTime:
                                punchIn ?? const TimeOfDay(hour: 9, minute: 0));
                        if (t != null) setLocal(() => punchIn = t);
                      },
                      child: InputDecorator(
                        decoration: InputDecoration(
                          labelText: 'Punch In',
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10)),
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 10),
                        ),
                        child: Text(
                            punchIn != null ? punchIn!.format(ctx) : 'Select',
                            style: const TextStyle(fontSize: 13)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: GestureDetector(
                      onTap: () async {
                        final t = await showTimePicker(
                            context: ctx,
                            initialTime: punchOut ??
                                const TimeOfDay(hour: 18, minute: 0));
                        if (t != null) setLocal(() => punchOut = t);
                      },
                      child: InputDecorator(
                        decoration: InputDecoration(
                          labelText: 'Punch Out',
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10)),
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 10),
                        ),
                        child: Text(
                            punchOut != null ? punchOut!.format(ctx) : 'Select',
                            style: const TextStyle(fontSize: 13)),
                      ),
                    ),
                  ),
                ]),
                const SizedBox(height: 12),
              ],
              TextField(
                controller: remarksCtrl,
                maxLines: 2,
                decoration: InputDecoration(
                  labelText: 'Remarks (optional)',
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10)),
                ),
              ),
              const SizedBox(height: 8),
            ]),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: ((attType == 'present' || attType == 'half_day') &&
                        punchIn == null)
                    ? null
                    : () => Navigator.pop(ctx, true),
                child: const Text('Save')),
          ],
        );
      }),
    );
    if (saved != true) return;
    // Mark as present (punch-out is optional)
    final finalAttType = attType;
    final payload = <String, dynamic>{
      'staff_id': staffId,
      'date': _dateStr,
      'attendance_type': finalAttType,
      'remarks': remarksCtrl.text.trim(),
    };
    if (punchIn != null) {
      payload['punch_in_time'] =
          '${punchIn!.hour.toString().padLeft(2, '0')}:${punchIn!.minute.toString().padLeft(2, '0')}';
    }
    if (punchOut != null) {
      payload['punch_out_time'] =
          '${punchOut!.hour.toString().padLeft(2, '0')}:${punchOut!.minute.toString().padLeft(2, '0')}';
    }
    setState(() => _saving.add(staffId));
    try {
      await _service.mark(payload);
      await _loadOwnerDaily();
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Failed: $e')));
    } finally {
      if (mounted) setState(() => _saving.remove(staffId));
    }
  }

  Future<void> _showHolidayPicker(int staffId, String staffName) async {
    final result = await showModalBottomSheet<String>(
      context: context,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            margin: const EdgeInsets.only(top: 10, bottom: 6),
            width: 36,
            height: 4,
            decoration: BoxDecoration(
                color: AppColors.grayMedium,
                borderRadius: BorderRadius.circular(2)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: Text('Select Holiday Type — $staffName',
                style:
                    const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
          ),
          const Divider(height: 1),
          ListTile(
            leading: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                  color: AppColors.primaryLight,
                  borderRadius: BorderRadius.circular(8)),
              child: const Icon(Icons.weekend_outlined,
                  color: AppColors.primary, size: 18),
            ),
            title: const Text('Weekly Off',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
            subtitle: const Text('Sunday / weekly rest day',
                style: TextStyle(fontSize: 11)),
            onTap: () => Navigator.pop(ctx, 'weekend'),
          ),
          ListTile(
            leading: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                  color: const Color(0xFFDBEAFE),
                  borderRadius: BorderRadius.circular(8)),
              child: const Icon(Icons.celebration_outlined,
                  color: Color(0xFF1D4ED8), size: 18),
            ),
            title: const Text('Public Holiday',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
            subtitle: const Text('National / public holiday',
                style: TextStyle(fontSize: 11)),
            onTap: () => Navigator.pop(ctx, 'holiday'),
          ),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (result != null) await _quickMark(staffId, result);
  }

  // ── Leave Application Methods ─────────────────────────────────────

  Future<void> _showApplyLeaveDialog() async {
    if (_submittingLeave) return;
    DateTime? selectedDate;
    final reasonCtrl = TextEditingController();
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setLocal) {
        return AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Text('Apply for Leave',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          contentPadding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            GestureDetector(
              onTap: () async {
                final d = await showDatePicker(
                  context: ctx,
                  initialDate: DateTime.now().add(const Duration(days: 1)),
                  firstDate: DateTime.now().subtract(const Duration(days: 7)),
                  lastDate: DateTime.now().add(const Duration(days: 90)),
                );
                if (d != null) setLocal(() => selectedDate = d);
              },
              child: InputDecorator(
                decoration: InputDecoration(
                  labelText: 'Leave Date *',
                  prefixIcon: const Icon(Icons.calendar_today, size: 18),
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10)),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                ),
                child: Text(
                  selectedDate != null
                      ? '${selectedDate!.day} ${_monthNamesShort[selectedDate!.month - 1]} ${selectedDate!.year}'
                      : 'Tap to select date',
                  style: TextStyle(
                    fontSize: 14,
                    color: selectedDate != null
                        ? AppColors.text
                        : AppColors.textSecondary,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: reasonCtrl,
              onChanged: (_) => setLocal(() {}),
              maxLines: 3,
              decoration: InputDecoration(
                labelText: 'Reason *',
                hintText: 'Enter reason for leave...',
                border:
                    OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
            const SizedBox(height: 8),
          ]),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel')),
            FilledButton(
              onPressed:
                  selectedDate != null && reasonCtrl.text.trim().isNotEmpty
                      ? () => Navigator.pop(ctx, true)
                      : null,
              child: const Text('Submit'),
            ),
          ],
        );
      }),
    );

    final reason = reasonCtrl.text.trim();
    reasonCtrl.dispose();
    if (saved != true || selectedDate == null || !mounted) return;
    setState(() => _submittingLeave = true);
    try {
      final dateStr =
          '${selectedDate!.year}-${selectedDate!.month.toString().padLeft(2, '0')}-${selectedDate!.day.toString().padLeft(2, '0')}';
      await _leaveService.create({'leave_date': dateStr, 'reason': reason});
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Leave application submitted')));
        await _openLeaveRequests();
      }
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(leaveErrorMessage(e))));
    } finally {
      if (mounted) setState(() => _submittingLeave = false);
    }
  }

  Future<void> _showAddGovtHolidayDialog() async {
    final nameCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    DateTime selectedDate =
        DateTime(_selectedDate.year, _selectedDate.month, _selectedDate.day);
    bool notifyDayBefore = true;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          return AlertDialog(
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: const Text('Add Govt Holiday',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            contentPadding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: InputDecoration(
                    labelText: 'Holiday Name *',
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                ),
                const SizedBox(height: 12),
                GestureDetector(
                  onTap: () async {
                    final d = await showDatePicker(
                      context: ctx,
                      initialDate: selectedDate,
                      firstDate:
                          DateTime.now().subtract(const Duration(days: 365)),
                      lastDate: DateTime.now().add(const Duration(days: 730)),
                    );
                    if (d != null) setLocal(() => selectedDate = d);
                  },
                  child: InputDecorator(
                    decoration: InputDecoration(
                      labelText: 'Holiday Date *',
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10)),
                      prefixIcon: const Icon(Icons.calendar_today, size: 18),
                    ),
                    child: Text(
                      '${selectedDate.day} ${_monthNamesShort[selectedDate.month - 1]} ${selectedDate.year}',
                      style: const TextStyle(fontSize: 14),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: descCtrl,
                  maxLines: 2,
                  decoration: InputDecoration(
                    labelText: 'Description (optional)',
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Notify Day Before',
                      style:
                          TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  subtitle: const Text(
                      'Send alert to dashboard one day before holiday',
                      style: TextStyle(fontSize: 11)),
                  value: notifyDayBefore,
                  onChanged: (v) => setLocal(() => notifyDayBefore = v),
                ),
              ],
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Cancel')),
              FilledButton(
                onPressed: () {
                  if (nameCtrl.text.trim().isEmpty) return;
                  Navigator.pop(ctx, true);
                },
                child: const Text('Add'),
              ),
            ],
          );
        },
      ),
    );

    if (saved != true || nameCtrl.text.trim().isEmpty) return;

    try {
      await _govtHolidayService.create({
        'name': nameCtrl.text.trim(),
        'holiday_date':
            '${selectedDate.year}-${selectedDate.month.toString().padLeft(2, '0')}-${selectedDate.day.toString().padLeft(2, '0')}',
        'description': descCtrl.text.trim(),
        'notify_day_before': notifyDayBefore,
      });
      await _loadOwnerDaily();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('Government holiday added successfully')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to add holiday: $e')),
        );
      }
    }
  }

  Future<void> _showGovtHolidaysSheet() async {
    final localHolidays = List<Map<String, dynamic>>.from(_govtHolidays)
      ..sort((a, b) => (a['holiday_date'] as String? ?? '')
          .compareTo(b['holiday_date'] as String? ?? ''));

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) {
          Future<void> deleteHoliday(Map<String, dynamic> holiday) async {
            final id = holiday['id'] as int?;
            if (id == null) return;
            if (!await confirmRemoval(ctx,
                title: 'Delete holiday?',
                message:
                    'Delete the holiday on ${holiday['holiday_date']}? This cannot be undone.',
                actionLabel: 'Delete')) return;
            try {
              await _govtHolidayService.delete(id);
              localHolidays.removeWhere((h) => h['id'] == id);
              if (ctx.mounted) setModal(() {});
              if (mounted) {
                setState(() {
                  _govtHolidays.removeWhere((h) => h['id'] == id);
                });
              }
            } catch (e) {
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('Failed to delete holiday: $e')),
                );
              }
            }
          }

          return SafeArea(
            child: SizedBox(
              height: MediaQuery.of(context).size.height * 0.72,
              child: Column(
                children: [
                  Container(
                    margin: const EdgeInsets.only(top: 10, bottom: 6),
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppColors.grayMedium,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 10, 8),
                    child: Row(
                      children: [
                        const Icon(Icons.celebration_outlined,
                            color: AppColors.primary, size: 18),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Govt Holidays - ${_months[_selectedDate.month - 1]} ${_selectedDate.year}',
                            style: const TextStyle(
                                fontSize: 14, fontWeight: FontWeight.w800),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: () async {
                            Navigator.pop(ctx);
                            await _showAddGovtHolidayDialog();
                          },
                          icon: const Icon(Icons.add, size: 16),
                          label: const Text('Add'),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Expanded(
                    child: localHolidays.isEmpty
                        ? const Center(
                            child: Text(
                              'No government holidays configured for this month',
                              style: TextStyle(
                                  fontSize: 13, color: AppColors.textSecondary),
                              textAlign: TextAlign.center,
                            ),
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.all(12),
                            itemCount: localHolidays.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(height: 8),
                            itemBuilder: (_, i) {
                              final h = localHolidays[i];
                              final rawDate =
                                  h['holiday_date'] as String? ?? '';
                              String dateText = rawDate;
                              try {
                                final d = DateTime.parse(rawDate);
                                dateText =
                                    '${d.day} ${_monthNamesShort[d.month - 1]} ${d.year} (${_weekdays[d.weekday - 1]})';
                              } catch (_) {}
                              final notify = h['notify_day_before'] == true;

                              return Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: AppColors.border),
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Container(
                                      width: 34,
                                      height: 34,
                                      decoration: BoxDecoration(
                                        color: AppColors.primaryLight,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: const Icon(Icons.celebration,
                                          size: 18, color: AppColors.primary),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            h['name'] as String? ?? 'Holiday',
                                            style: const TextStyle(
                                                fontSize: 13,
                                                fontWeight: FontWeight.w700),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            dateText,
                                            style: const TextStyle(
                                                fontSize: 11,
                                                color: AppColors.textSecondary),
                                          ),
                                          if ((h['description'] as String?)
                                                  ?.isNotEmpty ==
                                              true) ...[
                                            const SizedBox(height: 2),
                                            Text(
                                              h['description'] as String,
                                              style: const TextStyle(
                                                  fontSize: 11,
                                                  color:
                                                      AppColors.textSecondary),
                                            ),
                                          ],
                                          const SizedBox(height: 4),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 8, vertical: 3),
                                            decoration: BoxDecoration(
                                              color: notify
                                                  ? const Color(0xFFDBEAFE)
                                                  : const Color(0xFFE5E7EB),
                                              borderRadius:
                                                  BorderRadius.circular(20),
                                            ),
                                            child: Text(
                                              notify
                                                  ? 'Day-before alert ON'
                                                  : 'Day-before alert OFF',
                                              style: TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.w700,
                                                color: notify
                                                    ? const Color(0xFF1D4ED8)
                                                    : AppColors.textSecondary,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    IconButton(
                                      onPressed: () => deleteHoliday(h),
                                      icon: const Icon(Icons.delete_outline,
                                          size: 18, color: AppColors.danger),
                                      tooltip: 'Delete',
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _handleLeaveAction(int leaveId, String action) async {
    if (_reviewingLeaves.contains(leaveId)) return;
    setState(() => _reviewingLeaves.add(leaveId));
    try {
      await _leaveService.action(leaveId, {'action': action});
      if (mounted) await _loadOwnerDaily();
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(leaveErrorMessage(e))));
    } finally {
      if (mounted) setState(() => _reviewingLeaves.remove(leaveId));
    }
  }

  Future<void> _verifyAutoPunchOut(
      int staffId, int attendanceId, String action) async {
    if (_saving.contains(staffId)) return;
    setState(() => _saving.add(staffId));
    try {
      await _service.action(attendanceId, {
        'action': action,
        'remarks': action == 'approved'
            ? 'Auto punch-out verified by owner'
            : 'Auto punch-out rejected by owner',
      });
      await _loadOwnerDaily();
      if (mounted) {
        final msg = action == 'approved'
            ? 'Auto punch-out verified'
            : 'Auto punch-out rejected';
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(msg)));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Failed: $e')));
      }
    } finally {
      if (mounted) setState(() => _saving.remove(staffId));
    }
  }

  Future<void> _verifyAllAutoPunchOuts(
      List<MapEntry<int, dynamic>> pendingList) async {
    if (pendingList.isEmpty) return;
    setState(() => _loading = true);
    int successCount = 0;
    try {
      for (final entry in pendingList) {
        final attendanceId = entry.value['id'] as int;
        try {
          await _service.action(attendanceId, {
            'action': 'approved',
            'remarks': 'Auto punch-out verified in bulk by owner',
          });
          successCount++;
        } catch (_) {}
      }
      await _loadOwnerDaily();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(
                  'Successfully verified $successCount auto punch-out(s)')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed bulk verification: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  // ── Monthly ──────────────────────────────────────────────────────────

  void _changeMonth(int delta) {
    var m = _month + delta;
    var y = _year;
    if (m > 12) {
      m = 1;
      y++;
    }
    if (m < 1) {
      m = 12;
      y--;
    }
    setState(() {
      _month = m;
      _year = y;
    });
    _loadMonthly();
  }

  Future<void> _loadMonthly() async {
    setState(() => _loading = true);
    final params = <String, dynamic>{
      'month': _month,
      'year': _year,
      'salary_cycle': true,
    };
    if (widget.staffId != null) params['staff_id'] = widget.staffId;
    try {
      final data = await _service.list(params: params);
      setState(() {
        _records = data['records'] as List? ?? [];
        _summary = data['summary'] as Map<String, dynamic>? ?? {};
        _loading = false;
      });
    } catch (_) {
      setState(() => _loading = false);
    }
  }

  Future<void> _printAttendance() async {
    if (_isPrinting || _records.isEmpty) return;
    setState(() => _isPrinting = true);
    try {
      // Determine staff label
      String staffLabel = 'All Staff';
      if (widget.staffId != null) {
        // When opened for a specific staff member, try to get name from records
        final firstRec = _records.isNotEmpty
            ? _records.first as Map<String, dynamic>?
            : null;
        final sName = firstRec?['staff_name'] as String?;
        if (sName != null && sName.isNotEmpty) {
          staffLabel = sName;
        } else {
          // Fallback: use logged-in user name (staff viewing own attendance)
          final auth = ref.read(authProvider);
          staffLabel = auth.user?.fullName ?? 'Staff';
        }
      } else {
        final auth = ref.read(authProvider);
        staffLabel = auth.user?.fullName ?? 'All Staff';
      }
      final periodLabel = _salaryPeriodLabel;
      await printAttendanceReport(
        staffLabel: staffLabel,
        periodLabel: periodLabel,
        summary: _summary,
        rows: _records,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Failed to generate PDF: $e')));
      }
    } finally {
      if (mounted) setState(() => _isPrinting = false);
    }
  }

  String _formatPeriodDate(dynamic raw) {
    if (raw == null) return '';
    final parsed = DateTime.tryParse(raw.toString());
    if (parsed == null) return raw.toString();
    return '${parsed.day} ${_monthNamesShort[parsed.month - 1]} ${parsed.year}';
  }

  String get _salaryPeriodLabel {
    final start = _formatPeriodDate(_summary['period_start']);
    final end = _formatPeriodDate(_summary['period_end']);
    if (start.isNotEmpty && end.isNotEmpty) return '$start - $end';
    return '${_months[_month - 1]} $_year';
  }

  List<dynamic> get _filteredRecords {
    if (_statusFilter == 'all') return _records;
    return _records.where((r) {
      final rec = r as Map<String, dynamic>;
      return rec['attendance_type'] == _statusFilter ||
          rec['status'] == _statusFilter;
    }).toList();
  }

  Future<void> _handleAction(int id, String action) async {
    try {
      await _service.action(id, {'action': action});
      _loadMonthly();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Failed to $action')));
      }
    }
  }

  Future<void> _showMarkDialog({Map<String, dynamic>? existing}) async {
    String attType = existing?['attendance_type'] as String? ?? 'present';
    TimeOfDay? punchIn;
    TimeOfDay? punchOut;

    TimeOfDay? parseTime(String? raw) {
      if (raw == null || raw.isEmpty) return null;
      try {
        final dt = DateTime.parse(raw).toLocal();
        return TimeOfDay(hour: dt.hour, minute: dt.minute);
      } catch (_) {}
      final parts = raw.split(':');
      if (parts.length >= 2) {
        return TimeOfDay(
            hour: int.tryParse(parts[0]) ?? 0,
            minute: int.tryParse(parts[1]) ?? 0);
      }
      return null;
    }

    punchIn = parseTime(existing?['punch_in_time'] as String?);
    punchOut = parseTime(existing?['punch_out_time'] as String?);
    final remarksCtrl =
        TextEditingController(text: existing?['remarks'] as String? ?? '');

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setLocal) {
        return AlertDialog(
          title: Text(existing != null ? 'Edit Attendance' : 'Mark Attendance'),
          contentPadding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Align(
                alignment: Alignment.centerLeft,
                child: Text('Type',
                    style: TextStyle(
                        fontSize: 12, color: AppColors.textSecondary)),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: _attTypes.map((t) {
                  final isActive = attType == t;
                  return GestureDetector(
                    onTap: () => setLocal(() => attType = t),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: isActive ? _attColor(t) : Colors.transparent,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                            color: isActive ? _attColor(t) : AppColors.border),
                      ),
                      child: Text(capitalize(t.replaceAll('_', ' ')),
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: isActive
                                ? Colors.white
                                : AppColors.textSecondary,
                          )),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 16),
              if (attType == 'present' || attType == 'half_day') ...[
                Row(children: [
                  Expanded(
                    child: GestureDetector(
                      onTap: () async {
                        final t = await showTimePicker(
                            context: ctx,
                            initialTime:
                                punchIn ?? const TimeOfDay(hour: 9, minute: 0));
                        if (t != null) setLocal(() => punchIn = t);
                      },
                      child: InputDecorator(
                        decoration: InputDecoration(
                          labelText: 'Punch In',
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10)),
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 10),
                        ),
                        child: Text(
                            punchIn != null ? punchIn!.format(ctx) : 'Select',
                            style: const TextStyle(fontSize: 13)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: GestureDetector(
                      onTap: () async {
                        final t = await showTimePicker(
                            context: ctx,
                            initialTime: punchOut ??
                                const TimeOfDay(hour: 18, minute: 0));
                        if (t != null) setLocal(() => punchOut = t);
                      },
                      child: InputDecorator(
                        decoration: InputDecoration(
                          labelText: 'Punch Out',
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10)),
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 10),
                        ),
                        child: Text(
                            punchOut != null ? punchOut!.format(ctx) : 'Select',
                            style: const TextStyle(fontSize: 13)),
                      ),
                    ),
                  ),
                ]),
                const SizedBox(height: 12),
              ],
              TextField(
                controller: remarksCtrl,
                maxLines: 2,
                decoration: InputDecoration(
                  labelText: 'Remarks',
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10)),
                ),
              ),
              const SizedBox(height: 8),
            ]),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel')),
            TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Save')),
          ],
        );
      }),
    );

    if (saved != true) return;
    final staffId = existing?['staff'] as int? ?? widget.staffId;
    if (staffId == null) return;
    final date = existing?['date'] as String? ??
        '$_year-${_month.toString().padLeft(2, '0')}-01';
    final payload = <String, dynamic>{
      'staff_id': staffId,
      'date': date,
      'attendance_type': attType,
      'remarks': remarksCtrl.text.trim(),
    };
    if (punchIn != null) {
      payload['punch_in_time'] =
          '${punchIn!.hour.toString().padLeft(2, '0')}:${punchIn!.minute.toString().padLeft(2, '0')}';
    }
    if (punchOut != null) {
      payload['punch_out_time'] =
          '${punchOut!.hour.toString().padLeft(2, '0')}:${punchOut!.minute.toString().padLeft(2, '0')}';
    }
    try {
      await _service.mark(payload);
      _loadMonthly();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Failed: $e')));
      }
    }
  }

  // ── Shared helpers ───────────────────────────────────────────────────

  String _fmtTime(String? raw) {
    if (raw == null || raw.isEmpty) return '--';
    try {
      // Try parsing as ISO datetime first
      if (raw.contains('T')) {
        final dt = DateTime.parse(raw).toLocal();
        final h = dt.hour;
        final m = dt.minute;
        final suffix = h < 12 ? 'AM' : 'PM';
        final h12 = h == 0
            ? 12
            : h > 12
                ? h - 12
                : h;
        return '${h12.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')} $suffix';
      }
    } catch (_) {}

    // Try parsing as HH:MM format
    final parts = raw.split(':');
    if (parts.length >= 2) {
      final h = int.tryParse(parts[0]) ?? 0;
      final m = int.tryParse(parts[1]) ?? 0;
      final suffix = h < 12 ? 'AM' : 'PM';
      final h12 = h == 0
          ? 12
          : h > 12
              ? h - 12
              : h;
      return '${h12.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')} $suffix';
    }
    return raw;
  }

  TimeOfDay? _parseTimeOfDay(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      if (raw.contains('T')) {
        final dt = DateTime.parse(raw).toLocal();
        return TimeOfDay(hour: dt.hour, minute: dt.minute);
      }
    } catch (_) {}
    final parts = raw.split(':');
    if (parts.length >= 2) {
      return TimeOfDay(
        hour: int.tryParse(parts[0]) ?? 0,
        minute: int.tryParse(parts[1]) ?? 0,
      );
    }
    return null;
  }

  String _fmt12(dynamic time) {
    if (time == 'Pending') return 'Pending';
    if (time == null) return 'NA';

    var timeStr = time is String ? time : time.toString();

    // Handle ISO datetime format (e.g., "2026-04-20T09:30:00Z")
    if (timeStr.contains('T')) {
      try {
        final dt = DateTime.parse(timeStr).toLocal();
        final h = dt.hour;
        final m = dt.minute;
        final suffix = h < 12 ? 'am' : 'pm';
        final h12 = h == 0
            ? 12
            : h > 12
                ? h - 12
                : h;
        return '${h12.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')} $suffix';
      } catch (_) {}
    }

    // Handle HH:MM format
    final parts = timeStr.split(':');
    if (parts.length < 2) return timeStr;
    final h = int.tryParse(parts[0]) ?? 0;
    final m = int.tryParse(parts[1]) ?? 0;
    final suffix = h < 12 ? 'am' : 'pm';
    final h12 = h == 0
        ? 12
        : h > 12
            ? h - 12
            : h;
    return '${h12.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')} $suffix';
  }

  Color _attColor(String? type) {
    switch (type) {
      case 'present':
        return AppColors.success;
      case 'absent':
        return AppColors.danger;
      case 'leave':
      case 'leave_applied':
        return const Color(0xFFD97706);
      case 'half_day':
        return const Color(0xFF7C3AED);
      case 'holiday':
      case 'weekend':
        return AppColors.primary;
      default:
        return AppColors.gray;
    }
  }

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

  // ── Build ────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final isOwner = ref.watch(authProvider).isOwner;
    if (isOwner && widget.staffId == null) {
      return _buildOwnerDailyView();
    }
    return _buildMonthlyView(isOwner);
  }

  // ════════════════════════════════════════════════════════════════════
  //  OWNER DAILY VIEW
  // ════════════════════════════════════════════════════════════════════

  Widget _buildOwnerDailyView() {
    final filtered = _filteredStaff;
    final present = _dailySummary['present'] ?? 0;
    final absent = _dailySummary['absent'] ?? 0;
    final halfDay = _dailySummary['half_days'] ?? 0;
    final leave = _dailySummary['leaves'] ?? 0;
    final holidays = _dailySummary['holidays'] ?? 0;
    final pending = _dailySummary['pending'] ?? 0;
    final punchOutCount = _attendanceByStaff.values
        .where((r) => r['punch_out_time'] != null)
        .length;
    final pendingAutoPunchOutEntries =
        _attendanceByStaff.entries.where((entry) {
      final att = entry.value;
      final attStatus = att['status'] as String? ?? '';
      final attRemarks = att['remarks'] as String? ?? '';
      final isAutoPunchOut = (att['auto_punch_out'] as bool?) == true ||
          attRemarks.toLowerCase().contains('auto-closed');
      return isAutoPunchOut && attStatus == 'pending' && att['id'] != null;
    }).toList();
    final isToday = _selectedDate.year == DateTime.now().year &&
        _selectedDate.month == DateTime.now().month &&
        _selectedDate.day == DateTime.now().day;

    return Scaffold(
      backgroundColor: const Color(0xFFF5F6FA),
      appBar: AppBar(
        title: const Text('Attendance'),
        backgroundColor: Colors.white,
        foregroundColor: AppColors.text,
        elevation: 0,
        actions: [
          IconButton(
              onPressed: _openLeaveRequests,
              tooltip: 'Leave History',
              icon: const Icon(Icons.history)),
          IconButton(
            icon: const Icon(Icons.celebration_outlined, size: 22),
            tooltip: 'Govt Holidays',
            onPressed: _showGovtHolidaysSheet,
          ),
          Stack(
            alignment: Alignment.topRight,
            children: [
              IconButton(
                icon: const Icon(Icons.assignment_outlined, size: 22),
                tooltip: 'Leave Applications',
                onPressed: () =>
                    setState(() => _showLeaveSection = !_showLeaveSection),
              ),
              if (_pendingLeaves.isNotEmpty)
                Positioned(
                  right: 8,
                  top: 8,
                  child: Container(
                    width: 16,
                    height: 16,
                    decoration: const BoxDecoration(
                      color: AppColors.danger,
                      shape: BoxShape.circle,
                    ),
                    child: Center(
                      child: Text(
                        '${_pendingLeaves.length}',
                        style: const TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w800,
                            color: Colors.white),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          IconButton(
              icon: const Icon(Icons.refresh, size: 20),
              onPressed: _loadOwnerDaily),
        ],
      ),
      body: AppPageContent(
        maxWidth: 960,
        child: Column(children: [
        Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: TextFormField(
            initialValue: _search,
            onChanged: (v) => setState(() => _search = v),
            decoration: InputDecoration(
              hintText: 'Search staff...',
              hintStyle: const TextStyle(
                  fontSize: 13, color: AppColors.textSecondary),
              prefixIcon: const Icon(Icons.search,
                  size: 18, color: AppColors.textSecondary),
              filled: true,
              fillColor: const Color(0xFFF5F6FA),
              contentPadding: const EdgeInsets.symmetric(vertical: 10),
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide.none),
            ),
          ),
        ),
        // ── Date Navigator ──────────────────────────────────────────
        Container(
          color: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          child: Row(children: [
            GestureDetector(
              onTap: () => _changeDay(-1),
              child: Container(
                width: 32,
                height: 32,
                decoration: const BoxDecoration(
                    color: AppColors.primaryLight, shape: BoxShape.circle),
                child: const Icon(Icons.chevron_left,
                    color: AppColors.primary, size: 20),
              ),
            ),
            const Spacer(),
            Text(_displayDate,
                style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: AppColors.text)),
            const Spacer(),
            GestureDetector(
              onTap: () => _changeDay(1),
              child: Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                    color: isToday
                        ? const Color(0xFFE5E7EB)
                        : AppColors.primaryLight,
                    shape: BoxShape.circle),
                child: Icon(Icons.chevron_right,
                    color: isToday
                        ? const Color(0xFFADB5BD)
                        : AppColors.primary,
                    size: 20),
              ),
            ),
          ]),
        ),
        Container(height: 1, color: const Color(0xFFEEEFF3)),

        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _loadOwnerDaily,
                  child: ListView(children: [
                    // ── Summary grid ──────────────────────────────
                    Container(
                      color: Colors.white,
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                      child: Column(children: [
                        Row(children: [
                          _summaryBox('Present', '$present'),
                          _summaryBox('Absent', '$absent'),
                          _summaryBox('Half Day', '$halfDay'),
                        ]),
                        const SizedBox(height: 8),
                        Row(children: [
                          _summaryBox('Leave', '$leave'),
                          _summaryBox('Holiday', '$holidays'),
                          _summaryBox('Pending', '$pending'),
                        ]),
                        const SizedBox(height: 8),
                        Row(children: [
                          _summaryBoxWide('Punch In', '$present'),
                          _summaryBoxWide('Punch Out', '$punchOutCount'),
                        ]),
                      ]),
                    ),
                    Container(height: 8, color: const Color(0xFFF5F6FA)),

                    if (pendingAutoPunchOutEntries.isNotEmpty) ...[
                      Container(
                        color: Colors.white,
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                        child: Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFEF3C7),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFFFCD34D)),
                          ),
                          child: Row(children: [
                            const Icon(Icons.warning_amber_rounded,
                                color: Color(0xFFD97706), size: 22),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${pendingAutoPunchOutEntries.length} Auto Punch-Out(s) Pending',
                                    style: const TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFF92400E)),
                                  ),
                                  const SizedBox(height: 2),
                                  const Text(
                                    'Approve all pending staff auto punch-outs with one click.',
                                    style: TextStyle(
                                        fontSize: 11, color: Color(0xFFB45309)),
                                  ),
                                ],
                              ),
                            ),
                            ElevatedButton.icon(
                              onPressed: () => _verifyAllAutoPunchOuts(
                                  pendingAutoPunchOutEntries),
                              icon: const Icon(Icons.done_all, size: 16),
                              label: Text(
                                'Approve All (${pendingAutoPunchOutEntries.length})',
                                style: const TextStyle(
                                    fontSize: 11, fontWeight: FontWeight.w700),
                              ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF059669),
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 8),
                                shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8)),
                                elevation: 0,
                              ),
                            ),
                          ]),
                        ),
                      ),
                      Container(height: 8, color: const Color(0xFFF5F6FA)),
                    ],

                    // ── Search ────────────────────────────────────

                    Container(height: 1, color: const Color(0xFFEEEFF3)),

                    // ── Leave Applications Section ─────────────────
                    if (_showLeaveSection) ...[
                      Container(
                        color: Colors.white,
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                        child: Row(children: [
                          const Icon(Icons.assignment_outlined,
                              size: 16, color: Color(0xFFD97706)),
                          const SizedBox(width: 8),
                          Text(
                            'Leave Applications (${_pendingLeaves.length} pending)',
                            style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: AppColors.text),
                          ),
                        ]),
                      ),
                      Container(height: 1, color: const Color(0xFFEEEFF3)),
                      if (_pendingLeaves.isEmpty)
                        Container(
                          color: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 24),
                          child: Center(
                            child: Column(children: [
                              Text(
                                  _leaveLoadError ??
                                      'No pending leave applications',
                                  style: const TextStyle(
                                      fontSize: 13,
                                      color: AppColors.textSecondary)),
                              if (_leaveLoadError != null)
                                TextButton(
                                    onPressed: _loadOwnerDaily,
                                    child: const Text('Retry')),
                            ]),
                          ),
                        )
                      else
                        Container(
                          color: Colors.white,
                          child: Column(
                            children: _pendingLeaves.map((leave) {
                              final leaveId = leave['id'] as int;
                              final staffName =
                                  leave['staff_name'] as String? ?? 'Unknown';
                              final leaveDate =
                                  leave['leave_date'] as String? ?? '';
                              final reason = leave['reason'] as String? ?? '';
                              final appliedAt =
                                  leave['applied_at'] as String? ?? '';
                              String appliedStr = '';
                              try {
                                final dt = DateTime.parse(appliedAt).toLocal();
                                appliedStr =
                                    '${dt.day} ${_monthNamesShort[dt.month - 1]} ${dt.year}';
                              } catch (_) {}
                              String leaveDateStr = leaveDate;
                              try {
                                final d = DateTime.parse(leaveDate);
                                leaveDateStr =
                                    '${d.day} ${_monthNamesShort[d.month - 1]} ${d.year} (${_weekdays[d.weekday - 1]})';
                              } catch (_) {}
                              return Column(children: [
                                Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(16, 12, 16, 12),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(children: [
                                        Container(
                                          width: 36,
                                          height: 36,
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFFEF3C7),
                                            borderRadius:
                                                BorderRadius.circular(8),
                                          ),
                                          child: const Icon(
                                              Icons.event_busy_outlined,
                                              size: 18,
                                              color: Color(0xFFD97706)),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(staffName,
                                                  style: const TextStyle(
                                                      fontSize: 13,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: AppColors.text)),
                                              if (appliedStr.isNotEmpty)
                                                Text('Applied: $appliedStr',
                                                    style: const TextStyle(
                                                        fontSize: 11,
                                                        color: AppColors
                                                            .textSecondary)),
                                            ],
                                          ),
                                        ),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 8, vertical: 3),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFFEF3C7),
                                            borderRadius:
                                                BorderRadius.circular(20),
                                          ),
                                          child: const Text('Pending',
                                              style: TextStyle(
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.w700,
                                                  color: Color(0xFFD97706))),
                                        ),
                                      ]),
                                      const SizedBox(height: 10),
                                      // Date field
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 12, vertical: 8),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFF5F6FA),
                                          borderRadius:
                                              BorderRadius.circular(8),
                                        ),
                                        child: Row(children: [
                                          const Icon(Icons.calendar_today,
                                              size: 14,
                                              color: AppColors.textSecondary),
                                          const SizedBox(width: 8),
                                          Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              const Text('Leave Date',
                                                  style: TextStyle(
                                                      fontSize: 10,
                                                      color: AppColors
                                                          .textSecondary)),
                                              Text(leaveDateStr,
                                                  style: const TextStyle(
                                                      fontSize: 12,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color: AppColors.text)),
                                            ],
                                          ),
                                        ]),
                                      ),
                                      const SizedBox(height: 8),
                                      // Reason field
                                      Container(
                                        width: double.infinity,
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 12, vertical: 8),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFF5F6FA),
                                          borderRadius:
                                              BorderRadius.circular(8),
                                        ),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            const Text('Reason',
                                                style: TextStyle(
                                                    fontSize: 10,
                                                    color: AppColors
                                                        .textSecondary)),
                                            const SizedBox(height: 2),
                                            Text(reason,
                                                style: const TextStyle(
                                                    fontSize: 12,
                                                    color: AppColors.text)),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(height: 10),
                                      if (_reviewingLeaves.contains(leaveId))
                                        const LinearProgressIndicator(),
                                      Row(children: [
                                        Expanded(
                                          child: GestureDetector(
                                            onTap: _reviewingLeaves
                                                    .contains(leaveId)
                                                ? null
                                                : () => _handleLeaveAction(
                                                    leaveId, 'approved'),
                                            child: Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      vertical: 8),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFFD1FAE5),
                                                borderRadius:
                                                    BorderRadius.circular(8),
                                              ),
                                              child: const Row(
                                                mainAxisAlignment:
                                                    MainAxisAlignment.center,
                                                children: [
                                                  Icon(Icons.check_circle,
                                                      size: 14,
                                                      color: Color(0xFF059669)),
                                                  SizedBox(width: 4),
                                                  Text('Approve',
                                                      style: TextStyle(
                                                          fontSize: 12,
                                                          fontWeight:
                                                              FontWeight.w700,
                                                          color: Color(
                                                              0xFF059669))),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: GestureDetector(
                                            onTap: _reviewingLeaves
                                                    .contains(leaveId)
                                                ? null
                                                : () => _handleLeaveAction(
                                                    leaveId, 'rejected'),
                                            child: Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      vertical: 8),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFFFEE2E2),
                                                borderRadius:
                                                    BorderRadius.circular(8),
                                              ),
                                              child: const Row(
                                                mainAxisAlignment:
                                                    MainAxisAlignment.center,
                                                children: [
                                                  Icon(Icons.cancel,
                                                      size: 14,
                                                      color: Color(0xFFDC2626)),
                                                  SizedBox(width: 4),
                                                  Text('Reject',
                                                      style: TextStyle(
                                                          fontSize: 12,
                                                          fontWeight:
                                                              FontWeight.w700,
                                                          color: Color(
                                                              0xFFDC2626))),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                      ]),
                                    ],
                                  ),
                                ),
                                const Divider(
                                    height: 1,
                                    thickness: 1,
                                    color: Color(0xFFF0F1F5)),
                              ]);
                            }).toList(),
                          ),
                        ),
                      Container(height: 8, color: const Color(0xFFF5F6FA)),
                    ],

                    // ── Section header ────────────────────────────
                    Container(
                      color: Colors.white,
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                      child: Text(
                        'Monthly Regular (${filtered.length})',
                        style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: AppColors.text),
                      ),
                    ),
                    Container(height: 1, color: const Color(0xFFEEEFF3)),

                    // ── Staff list ────────────────────────────────
                    Container(
                      color: Colors.white,
                      child: filtered.isEmpty
                          ? const Padding(
                              padding: EdgeInsets.symmetric(vertical: 40),
                              child: Center(
                                child: Text('No staff found',
                                    style: TextStyle(
                                        color: AppColors.textSecondary)),
                              ),
                            )
                          : Column(
                              children: List.generate(filtered.length, (i) {
                                return Column(children: [
                                  _staffRow(filtered[i]),
                                  if (i < filtered.length - 1)
                                    const Divider(
                                        height: 1,
                                        thickness: 1,
                                        color: Color(0xFFF0F1F5)),
                                ]);
                              }),
                            ),
                    ),
                  ]),
                ),
        ),
      ]),
      ),
    );
  }

  Widget _summaryBox(String label, String value) => Expanded(
        child: Container(
          margin: const EdgeInsets.only(right: 6),
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
          decoration: BoxDecoration(
            color: const Color(0xFFF5F6FA),
            borderRadius: BorderRadius.circular(8),
          ),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label,
                style: const TextStyle(
                    fontSize: 10, color: AppColors.textSecondary)),
            const SizedBox(height: 4),
            Text(value,
                style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: AppColors.text)),
          ]),
        ),
      );

  Widget _summaryBoxWide(String label, String value) => Expanded(
        child: Container(
          margin: const EdgeInsets.only(right: 6),
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
          decoration: BoxDecoration(
            color: const Color(0xFFF5F6FA),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(children: [
            Text(value,
                style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: AppColors.text)),
            const SizedBox(width: 6),
            Text(label,
                style: const TextStyle(
                    fontSize: 10, color: AppColors.textSecondary)),
            const Spacer(),
            const Icon(Icons.info_outline,
                size: 13, color: AppColors.textSecondary),
          ]),
        ),
      );

  Widget _staffRow(Map<String, dynamic> staff) {
    final staffId = staff['id'] as int? ?? 0;
    if (staffId == 0) return const SizedBox.shrink();

    final firstName = staff['first_name'] as String? ?? '';
    final lastName = staff['last_name'] as String? ?? '';
    final name = '$firstName $lastName'.trim().isNotEmpty
        ? '$firstName $lastName'.trim()
        : staff['full_name'] as String? ??
            staff['name'] as String? ??
            'Unknown';
    final att = _attendanceByStaff[staffId];
    final attType = att?['attendance_type'] as String?;
    final punchIn = att?['punch_in_time'] as String?;
    final punchOut = att?['punch_out_time'] as String?;
    final attStatus = att?['status'] as String? ?? '';
    final attRemarks = att?['remarks'] as String? ?? '';
    final isAutoPunchOut = (att?['auto_punch_out'] as bool?) == true ||
        attRemarks.toLowerCase().contains('auto-closed');
    final needsVerification = isAutoPunchOut && attStatus == 'pending';
    final totalHours = att?['total_hours'];
    final hasPunchIn = punchIn != null;
    final hasPunchOut = punchOut != null;
    final isSaving = _saving.contains(staffId);
    final isExpanded = _expanded.contains(staffId);

    return Column(children: [
      GestureDetector(
        onTap: () => _showOwnerEditDialog(staffId, name),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 10),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name.toUpperCase(),
                          style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: AppColors.text)),
                      if (totalHours != null)
                        Text('$totalHours Hrs',
                            style: const TextStyle(
                                fontSize: 12, color: AppColors.textSecondary)),
                    ]),
              ),
              if (isSaving)
                const SizedBox(
                    width: 60,
                    child: Center(
                        child: SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2))))
              else if (hasPunchOut)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEE2E2),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.check_circle,
                          size: 14, color: Color(0xFFDC2626)),
                      SizedBox(width: 4),
                      Text('Punched Out',
                          style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFFDC2626))),
                    ],
                  ),
                )
              else if (hasPunchIn)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: AppColors.primaryLight,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.login, size: 14, color: AppColors.primary),
                      SizedBox(width: 4),
                      Text('Punched In',
                          style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: AppColors.primary)),
                    ],
                  ),
                )
              else
                Row(mainAxisSize: MainAxisSize.min, children: [
                  _attBtn('Present', 'present', attType == 'present', staffId,
                      onTap: () => _showPunchInDialog(staffId, name)),
                  const SizedBox(width: 6),
                  _attBtn('HD', 'half_day', attType == 'half_day', staffId),
                  const SizedBox(width: 6),
                  _attBtn('Absent', 'absent', attType == 'absent', staffId),
                ]),
              const SizedBox(width: 8),
              GestureDetector(
                onTap: () {
                  setState(() {
                    if (isExpanded) {
                      _expanded.remove(staffId);
                    } else {
                      _expanded.add(staffId);
                    }
                  });
                },
                child: Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                      color: isExpanded
                          ? AppColors.primary
                          : const Color(0xFFEEF2FF),
                      borderRadius: BorderRadius.circular(20)),
                  child: Icon(
                      isExpanded
                          ? Icons.keyboard_arrow_up
                          : Icons.keyboard_arrow_down,
                      size: 18,
                      color: isExpanded ? Colors.white : AppColors.primary),
                ),
              ),
            ]),
            const SizedBox(height: 8),
            // Punch times display
            if (punchIn != null || punchOut != null)
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xFFF5F6FA),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Row(children: [
                  Icon(Icons.login, size: 14, color: AppColors.textSecondary),
                  const SizedBox(width: 6),
                  Text('IN: ${punchIn != null ? _fmt12(punchIn) : '--'}',
                      style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: AppColors.text)),
                  const Spacer(),
                  Icon(Icons.logout, size: 14, color: AppColors.textSecondary),
                  const SizedBox(width: 6),
                  Text(
                      'OUT: ${punchOut != null ? _fmt12(punchOut) : 'Not Set'}',
                      style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: punchOut != null
                              ? AppColors.text
                              : const Color(0xFFD97706))),
                ]),
              )
            else
              Text('REGULAR SHIFT',
                  style: const TextStyle(
                      fontSize: 10,
                      color: AppColors.textSecondary,
                      letterSpacing: 0.2)),
            if (isAutoPunchOut) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                decoration: BoxDecoration(
                  color: needsVerification
                      ? const Color(0xFFFEF3C7)
                      : (attStatus == 'approved'
                          ? const Color(0xFFD1FAE5)
                          : const Color(0xFFFEE2E2)),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Row(children: [
                  Icon(
                    needsVerification
                        ? Icons.warning_amber_rounded
                        : Icons.verified,
                    size: 14,
                    color: needsVerification
                        ? const Color(0xFFD97706)
                        : (attStatus == 'approved'
                            ? const Color(0xFF059669)
                            : const Color(0xFFDC2626)),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      needsVerification
                          ? 'Auto punch-out requires verification'
                          : (attStatus == 'approved'
                              ? 'Auto punch-out verified'
                              : 'Auto punch-out rejected'),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: needsVerification
                            ? const Color(0xFF92400E)
                            : (attStatus == 'approved'
                                ? const Color(0xFF065F46)
                                : const Color(0xFF991B1B)),
                      ),
                    ),
                  ),
                ]),
              ),
            ],
          ]),
        ),
      ),
      if (isExpanded)
        ..._buildExpandedRows(staffId, name, att, punchIn, punchOut),
    ]);
  }

  List<Widget> _buildExpandedRows(int staffId, String name,
      Map<String, dynamic>? att, String? punchIn, String? punchOut) {
    final attType = att?['attendance_type'] as String?;
    final attStatus = att?['status'] as String? ?? '';
    final attRemarks = att?['remarks'] as String? ?? '';
    final attendanceId = att?['id'] as int?;
    final isAutoPunchOut = (att?['auto_punch_out'] as bool?) == true ||
        attRemarks.toLowerCase().contains('auto-closed');
    final needsVerification = isAutoPunchOut && attStatus == 'pending';

    return [
      Container(height: 1, color: const Color(0xFFF0F1F5)),
      // Punch times detail row
      if (punchIn != null || punchOut != null)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Punch Details',
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.text)),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Punch In',
                          style: const TextStyle(
                              fontSize: 11, color: AppColors.textSecondary)),
                      const SizedBox(height: 4),
                      Text(punchIn != null ? _fmt12(punchIn) : '--',
                          style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: AppColors.text)),
                    ]),
              ),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Punch Out',
                          style: const TextStyle(
                              fontSize: 11, color: AppColors.textSecondary)),
                      const SizedBox(height: 4),
                      Text(punchOut != null ? _fmt12(punchOut) : 'Not Set',
                          style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: punchOut != null
                                  ? AppColors.text
                                  : const Color(0xFFD97706))),
                    ]),
              ),
            ]),
          ]),
        ),
      if (isAutoPunchOut) ...[
        Container(height: 1, color: const Color(0xFFF0F1F5)),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text(
              'Auto Punch-Out Verification',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: AppColors.text,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              attRemarks.isNotEmpty
                  ? attRemarks
                  : 'This attendance was auto punched out and needs verification.',
              style:
                  const TextStyle(fontSize: 11, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 10),
            if (needsVerification && attendanceId != null)
              Row(children: [
                Expanded(
                  child: GestureDetector(
                    onTap: () =>
                        _verifyAutoPunchOut(staffId, attendanceId, 'approved'),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      decoration: BoxDecoration(
                        color: const Color(0xFFD1FAE5),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.check_circle,
                              size: 14, color: Color(0xFF059669)),
                          SizedBox(width: 4),
                          Text(
                            'Verify',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF059669),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: GestureDetector(
                    onTap: () =>
                        _verifyAutoPunchOut(staffId, attendanceId, 'rejected'),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFEE2E2),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.cancel,
                              size: 14, color: Color(0xFFDC2626)),
                          SizedBox(width: 4),
                          Text(
                            'Reject',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFFDC2626),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ])
            else
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: BoxDecoration(
                  color: attStatus == 'approved'
                      ? const Color(0xFFD1FAE5)
                      : const Color(0xFFFEE2E2),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  attStatus == 'approved' ? 'Verified' : 'Rejected',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: attStatus == 'approved'
                        ? const Color(0xFF059669)
                        : const Color(0xFFDC2626),
                  ),
                ),
              ),
          ]),
        ),
      ],
      Container(height: 1, color: const Color(0xFFF0F1F5)),
      InkWell(
        onTap: () => _quickMark(staffId, 'leave'),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          child: Row(children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                  color: const Color(0xFFFEF3C7),
                  borderRadius: BorderRadius.circular(8)),
              child: const Icon(Icons.event_busy_outlined,
                  size: 16, color: Color(0xFFD97706)),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Text('Leave',
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppColors.text)),
            ),
            if (attType == 'leave')
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                    color: const Color(0xFFFEF3C7),
                    borderRadius: BorderRadius.circular(20)),
                child: const Text('Applied',
                    style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFFD97706))),
              )
            else
              const Icon(Icons.add_circle_outline,
                  size: 18, color: AppColors.textSecondary),
          ]),
        ),
      ),
      Container(height: 1, color: const Color(0xFFF0F1F5)),
      InkWell(
        onTap: () => _showHolidayPicker(staffId, name),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          child: Row(children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                  color: AppColors.primaryLight,
                  borderRadius: BorderRadius.circular(8)),
              child: const Icon(Icons.celebration_outlined,
                  size: 16, color: AppColors.primary),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Text('Holiday',
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppColors.text)),
            ),
            if (attType == 'holiday' || attType == 'weekend')
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                    color: AppColors.primaryLight,
                    borderRadius: BorderRadius.circular(20)),
                child: Text(
                    attType == 'weekend' ? 'Weekly Off' : 'Public Holiday',
                    style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primary)),
              )
            else
              const Row(mainAxisSize: MainAxisSize.min, children: [
                Text('Weekly Off / Public',
                    style: TextStyle(
                        fontSize: 10, color: AppColors.textSecondary)),
                SizedBox(width: 4),
                Icon(Icons.chevron_right,
                    size: 16, color: AppColors.textSecondary),
              ]),
          ]),
        ),
      ),
      Container(height: 1, color: const Color(0xFFF0F1F5)),
    ];
  }

  Widget _attBtn(String label, String type, bool isActive, int staffId,
      {VoidCallback? onTap}) {
    final bg = isActive ? _attColor(type) : Colors.white;
    final fg = isActive ? Colors.white : AppColors.textSecondary;
    final border = isActive ? _attColor(type) : const Color(0xFFD1D5DB);
    return GestureDetector(
      onTap: onTap ?? () => _quickMark(staffId, type),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: border, width: 1.2),
        ),
        child: Text(label,
            style: TextStyle(
                fontSize: 11, fontWeight: FontWeight.w700, color: fg)),
      ),
    );
  }

  // ════════════════════════════════════════════════════════════════════
  //  MONTHLY VIEW (staff self-view or owner viewing specific staff)
  // ════════════════════════════════════════════════════════════════════

  Widget _buildMonthlyView(bool isOwner) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Attendance'),
        actions: [
          IconButton(
              onPressed: _openLeaveRequests,
              tooltip: 'Leave Requests',
              icon: const Icon(Icons.assignment_outlined)),
          if (_isPrinting)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 12),
              child: Center(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            )
          else
            IconButton(
              icon: const Icon(Icons.print_outlined),
              tooltip: 'Print Attendance',
              onPressed: _records.isEmpty ? null : _printAttendance,
            ),
        ],
      ),
      floatingActionButton: !isOwner
          ? FloatingActionButton.extended(
              onPressed: _submittingLeave ? null : _showApplyLeaveDialog,
              icon: const Icon(Icons.event_busy_outlined),
              label: Text(_submittingLeave ? 'Submitting…' : 'Apply Leave'),
              backgroundColor: const Color(0xFFD97706),
            )
          : null,
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : AppPageContent(
              maxWidth: 960,
              child: RefreshIndicator(
                onRefresh: _loadMonthly,
                child: Column(children: [
                // ── Month Navigator ────────────────────────────────
                Container(
                  padding:
                      const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
                  color: Colors.white,
                  child: Row(children: [
                    GestureDetector(
                      onTap: () => _changeMonth(-1),
                      child: Container(
                        width: 34,
                        height: 34,
                        decoration: const BoxDecoration(
                            color: AppColors.primaryLight,
                            shape: BoxShape.circle),
                        child: const Icon(Icons.chevron_left,
                            color: AppColors.primary, size: 20),
                      ),
                    ),
                    Expanded(
                        child: Column(children: [
                      Text('${_months[_month - 1]} $_year',
                          style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: AppColors.text)),
                      Text(_salaryPeriodLabel,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              fontSize: 12, color: AppColors.textSecondary)),
                    ])),
                    GestureDetector(
                      onTap: () => _changeMonth(1),
                      child: Container(
                        width: 34,
                        height: 34,
                        decoration: const BoxDecoration(
                            color: AppColors.primaryLight,
                            shape: BoxShape.circle),
                        child: const Icon(Icons.chevron_right,
                            color: AppColors.primary, size: 20),
                      ),
                    ),
                  ]),
                ),
                Container(height: 1, color: AppColors.border),

                // ── Filter Chips ───────────────────────────────────
                Container(
                  color: Colors.white,
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(children: [
                      _filterChip('All', 'all'),
                      const SizedBox(width: 8),
                      _filterChip('Present', 'present',
                          color: AppColors.success),
                      const SizedBox(width: 8),
                      _filterChip('Absent', 'absent', color: AppColors.danger),
                      const SizedBox(width: 8),
                      _filterChip('Leave', 'leave',
                          color: const Color(0xFFD97706)),
                      const SizedBox(width: 8),
                      _filterChip('Half Day', 'half_day',
                          color: const Color(0xFF7C3AED)),
                    ]),
                  ),
                ),
                Container(height: 1, color: AppColors.border),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      if (_summary.isNotEmpty) _summaryCard(),
                      const SizedBox(height: 12),
                      if (_records.isEmpty)
                        const Center(
                            child: Padding(
                          padding: EdgeInsets.only(top: 40),
                          child: Text(
                              'No attendance records in this salary cycle',
                              style: TextStyle(color: AppColors.textSecondary)),
                        ))
                      else if (_filteredRecords.isEmpty)
                        Center(
                            child: Padding(
                          padding: const EdgeInsets.only(top: 40),
                          child: Text(
                              'No $_statusFilter records in this salary cycle',
                              style: const TextStyle(
                                  color: AppColors.textSecondary)),
                        ))
                      else
                        ..._filteredRecords.map((r) {
                          final rec = r as Map<String, dynamic>;
                          return _recordTile(rec, isOwner);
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

  Widget _filterChip(String label, String value, {Color? color}) {
    final isActive = _statusFilter == value;
    final activeColor = color ?? AppColors.primary;
    return GestureDetector(
      onTap: () => setState(() => _statusFilter = value),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: isActive ? activeColor : Colors.transparent,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: isActive ? activeColor : AppColors.border),
        ),
        child: Text(label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: isActive ? Colors.white : AppColors.textSecondary,
            )),
      ),
    );
  }

  Widget _summaryCard() {
    final present = _summary['present_days'] ?? _summary['present'] ?? 0;
    final absent = _summary['absent_days'] ?? _summary['absent'] ?? 0;
    final leaves =
        _summary['leaves'] ?? _summary['leave_days'] ?? _summary['leave'] ?? 0;
    final totalHours = _summary['total_hours'] ?? '0';
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
            colors: [AppColors.primary, Color(0xFF1D4ED8)]),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          _summaryItem('Present', '$present'),
          _summaryItem('Absent', '$absent'),
          Tooltip(
              message:
                  'Leave records in this period include approved future dates. They are counted once, not again after the date passes.',
              triggerMode: TooltipTriggerMode.tap,
              child: _summaryItem('Leave', '$leaves')),
          _summaryItem('Hours', '$totalHours'),
        ],
      ),
    );
  }

  Widget _summaryItem(String label, String value) => Column(children: [
        Text(value,
            style: const TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w800)),
        Text(label,
            style: const TextStyle(color: Colors.white70, fontSize: 11)),
      ]);

  Widget _recordTile(Map<String, dynamic> rec, bool isOwner) {
    final attType = rec['attendance_type'] as String? ?? 'present';
    final status = rec['status'] as String? ?? 'pending';
    final isPending = status == 'pending';
    final punchIn = rec['punch_in_time'] as String?;
    final punchOut = rec['punch_out_time'] as String?;

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.04), blurRadius: 4)
        ],
      ),
      child: Column(children: [
        Row(children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
                color: _attColor(attType).withValues(alpha: 0.12),
                shape: BoxShape.circle),
            child: Icon(
              attType == 'present'
                  ? Icons.check_circle_outline
                  : attType == 'absent'
                      ? Icons.cancel_outlined
                      : attType == 'leave'
                          ? Icons.event_busy
                          : attType == 'half_day'
                              ? Icons.timelapse
                              : Icons.celebration_outlined,
              color: _attColor(attType),
              size: 22,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(rec['date'] != null ? formatDate(rec['date'] as String) : '',
                  style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                      color: AppColors.text)),
              if (rec['staff_name'] != null && isOwner)
                Text(rec['staff_name'] as String,
                    style: const TextStyle(
                        fontSize: 11, color: AppColors.textSecondary)),
              if (punchIn != null || punchOut != null)
                Text('${_fmtTime(punchIn)} → ${_fmtTime(punchOut)}',
                    style: const TextStyle(
                        fontSize: 11, color: AppColors.textSecondary)),
            ]),
          ),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: _attColor(attType).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(capitalize(attType.replaceAll('_', ' ')),
                  style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: _attColor(attType))),
            ),
            const SizedBox(height: 4),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: _statusColor(status).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(capitalize(status),
                  style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: _statusColor(status))),
            ),
          ]),
        ]),
        if (rec['remarks'] != null &&
            (rec['remarks'] as String).isNotEmpty) ...[
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(rec['remarks'] as String,
                style: const TextStyle(
                    fontSize: 11,
                    color: AppColors.textSecondary,
                    fontStyle: FontStyle.italic)),
          ),
        ],
        if (rec['total_hours'] != null) ...[
          const SizedBox(height: 4),
          Align(
            alignment: Alignment.centerLeft,
            child: Text('${rec['total_hours']} hrs',
                style: const TextStyle(
                    fontSize: 11, color: AppColors.textSecondary)),
          ),
        ],
        if (isOwner) ...[
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
              child: GestureDetector(
                onTap: () => _showMarkDialog(existing: rec),
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  decoration: BoxDecoration(
                    color: AppColors.primaryLight,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.edit_outlined,
                            size: 14, color: AppColors.primary),
                        SizedBox(width: 4),
                        Text('Edit',
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: AppColors.primary)),
                      ]),
                ),
              ),
            ),
            if (isPending) ...[
              const SizedBox(width: 6),
              Expanded(
                child: GestureDetector(
                  onTap: () => _handleAction(rec['id'] as int, 'approved'),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFD1FAE5),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.check_circle,
                              size: 14, color: Color(0xFF059669)),
                          SizedBox(width: 4),
                          Text('Approve',
                              style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF059669))),
                        ]),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: GestureDetector(
                  onTap: () => _handleAction(rec['id'] as int, 'rejected'),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEE2E2),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.cancel,
                              size: 14, color: Color(0xFFDC2626)),
                          SizedBox(width: 4),
                          Text('Reject',
                              style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFFDC2626))),
                        ]),
                  ),
                ),
              ),
            ],
          ]),
        ],
      ]),
    );
  }
}
