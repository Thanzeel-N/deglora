import '../../widgets/confirm_removal.dart';
import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/visit_constants.dart';
import '../../services/supervisor_service.dart';
import '../../services/visit_service.dart';
import '../../services/websocket_service.dart';
import '../../services/offline_draft_service.dart';
import '../../services/offline_sync_service.dart';
import '../../providers/auth_provider.dart';
import '../../utils/helpers.dart';
import '../../utils/api_error.dart';
import '../../core/network/api_client.dart';
import '../../widgets/app_page_content.dart';

class StaffVisitReportScreen extends ConsumerStatefulWidget {
  final int staffId;
  const StaffVisitReportScreen({super.key, this.staffId = 0});

  @override
  ConsumerState<StaffVisitReportScreen> createState() =>
      _StaffVisitReportScreenState();
}

class _StaffVisitReportScreenState
    extends ConsumerState<StaffVisitReportScreen> {
  final _service = VisitService();
  final _supService = SupervisorService();
  StreamSubscription? _wsSubscription;
  List<dynamic> _records = [];
  bool _loading = false;
  int _loadGeneration = 0;
  CancelToken? _loadCancel;
  Timer? _loadDeadline;
  int _legacyDrafts = 0;

  DateTime _from = DateTime.now();
  DateTime _to = DateTime.now();
  DateTime _selectedDate = DateTime.now();
  int? _filterStaffId;

  // Staff picker (owner only)
  List<Map<String, dynamic>> _staffList = [];
  int? _selectedStaffId; // null = All Staff

  bool get _isOwnerMode => widget.staffId == 0;

  String? _errorMessage;

  // Average stats state
  Map<String, Map<String, dynamic>> _staffAverages = {};
  double? _personalAverage;
  int? _personalVisits;
  int? _personalWorkingDays;

  Future<void> _loadAverages(int generation) async {
    try {
      final res = await ApiClient.instance.get(
          '/reports/monthly-visit-average/',
          cancelToken: _loadCancel,
          queryParameters: {
            'month': _selectedDate.month,
            'year': _selectedDate.year,
          });
      final data = res.data as Map<String, dynamic>;
      if (!mounted || generation != _loadGeneration) return;
      final breakdown = data['staff_breakdown'] as List? ?? [];

      final Map<String, Map<String, dynamic>> averagesMap = {};
      double? pAvg;
      int? pVisits;
      int? pWorkingDays;

      final auth = ref.read(authProvider);
      final myId = auth.user?.id;

      for (final item in breakdown) {
        if (item is Map) {
          final sId = item['staff_id'] as int?;
          averagesMap['$sId'] = Map<String, dynamic>.from(item);

          if (!_isOwnerMode &&
              sId == (widget.staffId > 0 ? widget.staffId : myId)) {
            pAvg = (item['average_visits_per_working_day'] as num?)?.toDouble();
            pVisits = item['total_visits'] as int?;
            pWorkingDays = item['working_days'] as int?;
          }
        }
      }

      setState(() {
        _staffAverages = averagesMap;
        _personalAverage = pAvg;
        _personalVisits = pVisits;
        _personalWorkingDays = pWorkingDays;
      });
    } catch (e) {
      debugPrint('Error loading averages: $e');
    }
  }

  @override
  void initState() {
    super.initState();
    _filterStaffId = widget.staffId > 0 ? widget.staffId : null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        if (_isOwnerMode) _loadStaff();
        _load();
        webSocketService.connectVisits();
        _wsSubscription = webSocketService.visitsStream.listen((data) {
          if (!mounted) return;
          if (data['event_type'] == 'refresh' && !_loading) {
            _load();
          }
        });
      }
    });
  }

  @override
  void dispose() {
    _loadDeadline?.cancel();
    _loadCancel?.cancel();
    _wsSubscription?.cancel();
    webSocketService.disconnectAll();
    super.dispose();
  }

  Future<void> _loadStaff() async {
    try {
      // Historical reports must retain deactivated staff in the picker.
      final data = await _supService.staffList(includeInactive: true);
      final list = (data is List ? data : (data['results'] ?? [])) as List;
      if (!mounted) return;
      setState(() {
        _staffList = list.cast<Map<String, dynamic>>();
      });
    } catch (_) {}
  }

  void _changeDay(int delta) {
    final next = _selectedDate.add(Duration(days: delta));
    if (delta > 0 && next.isAfter(DateTime.now())) return;
    setState(() {
      _selectedDate = next;
      _from = next;
      _to = next;
    });
    _load();
  }

  String get _displayDate {
    final d = _selectedDate;
    final monthNamesShort = [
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
    final weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

    // If a range is selected, show the range instead of single date
    if (_from.year != _to.year ||
        _from.month != _to.month ||
        _from.day != _to.day) {
      return '${_from.day} ${monthNamesShort[_from.month - 1]} - ${_to.day} ${monthNamesShort[_to.month - 1]}';
    }

    return '${d.day} ${monthNamesShort[d.month - 1]} | ${weekdays[d.weekday - 1]}';
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    _loadCancel?.cancel();
    final cancel = _loadCancel = CancelToken();
    void restartDeadline() {
      _loadDeadline?.cancel();
      _loadDeadline = Timer(const Duration(seconds: 15), () {
        if (!mounted || generation != _loadGeneration) return;
        ++_loadGeneration;
        cancel.cancel('Report deadline exceeded');
        setState(() {
          _loading = false;
          _errorMessage = _records.isEmpty
              ? 'The visit report did not respond. Check your connection and tap Retry.'
              : 'Loading stopped. Showing saved or partial visits. Tap Retry to refresh the full report.';
        });
      });
    }

    restartDeadline();
    setState(() {
      _loading = true;
      _records = [];
      _errorMessage = null;
      _staffAverages = {};
      _personalAverage = null;
      _personalVisits = null;
      _personalWorkingDays = null;
    });
    var averagesStarted = false;
    void startAverages() {
      if (averagesStarted || !mounted || generation != _loadGeneration) return;
      averagesStarted = true;
      unawaited(_loadAverages(generation));
    }

    // In owner mode use the dropdown selection; otherwise use the passed staffId
    final effectiveStaffId = _isOwnerMode ? _selectedStaffId : _filterStaffId;
    final checkFrom = DateTime(_from.year, _from.month, _from.day);
    final checkTo = DateTime(_to.year, _to.month, _to.day + 1);

    List<dynamic> draftRecords = [];
    String? localWarning;
    // Start independently: unavailable SQLite/IndexedDB must not block HTTP.
    final localLoad = () async {
      try {
        _legacyDrafts = await OfflineDraftService.instance
            .legacyCount()
            .timeout(const Duration(seconds: 2));
        final drafts = await OfflineDraftService.instance
            .getDrafts()
            .timeout(const Duration(seconds: 2));
        if (!mounted || generation != _loadGeneration) return;
        draftRecords = drafts.where((d) {
          if (effectiveStaffId != null && d['_ownerId'] != effectiveStaffId)
            return false;
          try {
            final dt = DateTime.parse(d['visit_time'] ?? d['_savedAt'] ?? '')
                .toLocal();
            return !dt.isBefore(checkFrom) && dt.isBefore(checkTo);
          } catch (_) {
            return true;
          }
        }).map((d) {
          return {
            ...d,
            'is_offline_draft': true,
            'visit_time': d['visit_time'],
            'staff': d['_ownerId'],
            'doctor_name': d['doctor_name'] ?? 'Pending Doctor',
            'hospital_name': 'Pending Sync',
          };
        }).toList();
        setState(() => _records = [
              ...draftRecords,
              ..._records.where((r) => r['is_offline_draft'] != true),
            ]);
      } catch (_) {
        localWarning =
            'Could not read saved drafts. They have not been deleted.';
      }
    }();

    List<dynamic> filtered = [];
    String? apiError;

    try {
      final startStr =
          '${_from.year}-${_from.month.toString().padLeft(2, '0')}-${_from.day.toString().padLeft(2, '0')}';
      final endStr =
          '${_to.year}-${_to.month.toString().padLeft(2, '0')}-${_to.day.toString().padLeft(2, '0')}';
      final payloadParams = <String, dynamic>{
        'page_size': 25,
        'summary': 'true',
        'start_date': startStr,
        'end_date': endStr,
      };
      if (effectiveStaffId != null) {
        payloadParams['staff_id'] = effectiveStaffId;
      }
      final res = await _service.list(
          params: payloadParams,
          cancelToken: cancel,
          onCached: (rows) {
            if (!mounted || generation != _loadGeneration) return;
            setState(() {
              _records = [...draftRecords, ...rows];
              _errorMessage =
                  'Showing saved visits while checking for updates.';
            });
          },
          onPage: (rows) {
            if (!mounted || generation != _loadGeneration) return;
            restartDeadline();
            startAverages();
            filtered = rows;
            setState(() {
              _records = [...draftRecords, ...rows];
              _errorMessage = null;
            });
          });
      final listData = res;
      if (_service.lastListFromCache)
        apiError =
            'Offline: showing last saved report. New visits may still be waiting to upload.';
      filtered = listData.where((v) {
        if (v is! Map) return false;
        final vt = v['visit_time'] as String?;
        if (vt == null) return true;
        try {
          final dt = DateTime.parse(vt).toLocal();
          return !dt.isBefore(checkFrom) && dt.isBefore(checkTo);
        } catch (_) {
          return true; // retain if format is broken
        }
      }).toList();
    } catch (e) {
      debugPrint('Online Visit Load Error: $e');
      apiError = filtered.isEmpty
          ? readableApiError(e)
          : 'Loading stopped. This report is incomplete. Retry to load the remaining visits.';
    }

    await localLoad;
    if (!mounted || generation != _loadGeneration) return;
    _loadDeadline?.cancel();
    startAverages();
    setState(() {
      _records = [...draftRecords, ...filtered];
      if (localWarning != null)
        apiError = '$localWarning ${apiError ?? ''}'.trim();
      _errorMessage = _legacyDrafts > 0
          ? '$_legacyDrafts older drafts have no staff identity. Retained on this device for recovery. ${apiError ?? ''}'
          : apiError;
      _loading = false;
    });
  }

  Future<void> _deleteVisit(Map<String, dynamic> r) async {
    final confirm = await confirmRemoval(
      context,
      title: 'Delete Visit?',
      message:
          'Are you sure you want to delete this visit? This cannot be undone.',
      actionLabel: 'Delete',
    );
    if (confirm != true) return;
    final visitId = r['id'] as int;
    try {
      await _service.delete(visitId);
      if (!mounted) return;
      setState(() {
        _records.removeWhere((item) => item['id'] == visitId);
      });
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Visit deleted')));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Could not delete visit. Please retry.'),
            backgroundColor: AppColors.danger));
      }
    } finally {
      if (mounted) _load();
    }
  }

  Future<void> _deleteOfflineDraft(String localId) async {
    final confirm = await confirmRemoval(
      context,
      title: 'Delete Draft?',
      message:
          'Are you sure you want to delete this pending visit? This cannot be undone.',
      actionLabel: 'Delete',
    );
    if (confirm != true) return;
    try {
      await OfflineDraftService.instance.removeDraft(localId);
      if (mounted) _load();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Could not delete draft. Please retry.')));
      }
    }
  }

  Future<void> _syncPending() async {
    setState(() => _loading = true);
    final result = await OfflineSyncService.instance.syncPendingDrafts();
    if (!mounted) return;
    setState(() => _loading = false);
    if (result.failed > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content:
              Text('Failed to sync ${result.failed} visits. Check connection.'),
          backgroundColor: Colors.red,
        ),
      );
    } else if (result.synced > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Successfully synced ${result.synced} visits.'),
          backgroundColor: Colors.green,
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No pending visits to sync.')),
      );
    }
    _load();
  }

  Future<void> _recoverOldDrafts() async {
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
              title: const Text('Recover older visits'),
              content: Text(
                  'This device has $_legacyDrafts older drafts without a staff identity. Recover them only if you made them. Otherwise sign in as the staff member who did.'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('Cancel')),
                TextButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('These visits are mine'))
              ],
            ));
    if (confirmed != true) return;
    try {
      await OfflineDraftService.instance.recoverLegacyForCurrentUser();
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
                'Recovery incomplete; remaining drafts are retained. $e')));
    }
    if (mounted) _load();
  }

  String _staffLabel() {
    if (_selectedStaffId == null) return 'All Staff';
    final s = _staffList.firstWhere((s) => s['id'] == _selectedStaffId,
        orElse: () => {});
    return s['full_name'] as String? ?? s['username'] as String? ?? '—';
  }

  Future<void> _pickStaff() async {
    final ctrl = TextEditingController();
    int? chosen = _selectedStaffId;

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
      builder: (ctx) {
        return StatefulBuilder(builder: (ctx, setModal) {
          final q = ctrl.text.toLowerCase();
          final filtered = [
            {'id': null, 'full_name': 'All Staff'},
            ..._staffList,
          ].where((s) {
            if (q.isEmpty) return true;
            final name =
                (s['full_name'] as String? ?? s['username'] as String? ?? '');
            return name.toLowerCase().contains(q);
          }).toList();

          return Padding(
            padding:
                EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
            child: SizedBox(
              height: MediaQuery.of(ctx).size.height * 0.6,
              child: Column(
                children: [
                  // Handle bar
                  Container(
                    width: 40,
                    height: 4,
                    margin: const EdgeInsets.symmetric(vertical: 12),
                    decoration: BoxDecoration(
                        color: const Color(0xFFD1D5DB),
                        borderRadius: BorderRadius.circular(2)),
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
                            borderSide: BorderSide.none),
                        contentPadding: const EdgeInsets.symmetric(
                            vertical: 10, horizontal: 12),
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
                        final selected = chosen == id;
                        return ListTile(
                          title: Text(name,
                              style: TextStyle(
                                  fontWeight: selected
                                      ? FontWeight.w700
                                      : FontWeight.normal,
                                  color: selected
                                      ? AppColors.primary
                                      : AppColors.text)),
                          subtitle: isInactive
                              ? const Text('Deactivated — historical data')
                              : null,
                          trailing: selected
                              ? const Icon(Icons.check,
                                  color: AppColors.primary, size: 18)
                              : null,
                          onTap: () {
                            chosen = id;
                            Navigator.of(ctx).pop();
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          );
        });
      },
    );

    if (chosen != _selectedStaffId) {
      setState(() => _selectedStaffId = chosen);
      _load();
    }
  }

  Future<void> _showFilterSheet() async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
      builder: (ctx) => SafeArea(
          child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.symmetric(vertical: 12),
              decoration: BoxDecoration(
                  color: const Color(0xFFD1D5DB),
                  borderRadius: BorderRadius.circular(2)),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text('Filter Visits',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            ),
            Container(
              color: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
              child: Row(children: [
                GestureDetector(
                  onTap: () {
                    Navigator.pop(ctx);
                    _changeDay(-1);
                  },
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: const BoxDecoration(
                        color: AppColors.primaryLight, shape: BoxShape.circle),
                    child: const Icon(Icons.chevron_left,
                        color: AppColors.primary, size: 20),
                  ),
                ),
                Expanded(
                    child: GestureDetector(
                  onTap: () async {
                    Navigator.pop(ctx);
                    final d = await showDatePicker(
                      context: context,
                      initialDate: _selectedDate,
                      firstDate: DateTime(2020),
                      lastDate: DateTime.now(),
                    );
                    if (d != null) {
                      setState(() {
                        _selectedDate = d;
                        _from = d;
                        _to = d;
                      });
                      _load();
                    }
                  },
                  child: Text(_displayDate,
                      style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: AppColors.text)),
                )),
                GestureDetector(
                  onTap: () {
                    final isToday = _selectedDate.year == DateTime.now().year &&
                        _selectedDate.month == DateTime.now().month &&
                        _selectedDate.day == DateTime.now().day;
                    if (!isToday) {
                      Navigator.pop(ctx);
                      _changeDay(1);
                    }
                  },
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                        color: (_selectedDate.year == DateTime.now().year &&
                                _selectedDate.month == DateTime.now().month &&
                                _selectedDate.day == DateTime.now().day)
                            ? const Color(0xFFE5E7EB)
                            : AppColors.primaryLight,
                        shape: BoxShape.circle),
                    child: Icon(Icons.chevron_right,
                        color: (_selectedDate.year == DateTime.now().year &&
                                _selectedDate.month == DateTime.now().month &&
                                _selectedDate.day == DateTime.now().day)
                            ? const Color(0xFFADB5BD)
                            : AppColors.primary,
                        size: 20),
                  ),
                ),
              ]),
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.date_range, color: AppColors.primary),
              title: const Text('Date Range'),
              subtitle: Text(
                  '${formatDate(_from.toIso8601String())}  -  ${formatDate(_to.toIso8601String())}'),
              onTap: () async {
                Navigator.pop(ctx);
                final d = await showDateRangePicker(
                  context: context,
                  initialDateRange: DateTimeRange(start: _from, end: _to),
                  firstDate: DateTime(2020),
                  lastDate: DateTime.now(),
                );
                if (d != null) {
                  setState(() {
                    _from = d.start;
                    _to = d.end;
                    _selectedDate = d.start;
                  });
                  _load();
                }
              },
            ),
            if (_isOwnerMode)
              ListTile(
                leading: const Icon(Icons.person, color: AppColors.primary),
                title: const Text('Staff'),
                subtitle: Text(_staffLabel()),
                onTap: () {
                  Navigator.pop(ctx);
                  _pickStaff();
                },
              ),
            const SizedBox(height: 16),
          ],
        ),
      )),
    );
  }

  String _formatTimeOnly(String isoStr) {
    try {
      final dt = DateTime.parse(isoStr).toLocal();
      final h = dt.hour == 0 ? 12 : (dt.hour > 12 ? dt.hour - 12 : dt.hour);
      final p = dt.hour >= 12 ? 'PM' : 'AM';
      final m = dt.minute.toString().padLeft(2, '0');
      return '$h:$m $p';
    } catch (_) {
      return '';
    }
  }

  Widget _buildVisitCard(Map<String, dynamic> r) {
    final meetingWith = selectedMeetingRoles(r['meeting_done_with']);
    final jointLabel = jointVisitLabel(r);
    final isOffline = r['is_offline_draft'] == true;
    final auth = ref.read(authProvider);
    final isOwnerOrSup = auth.isOwner || auth.isSupervisor;

    return GestureDetector(
      onTap: () {
        if (isOffline) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('Pending sync. Cannot view details yet.')));
        } else {
          context.push('/visit/${r['id']}');
        }
      },
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
            color: isOffline ? const Color(0xFFFFFBEB) : Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
                color: isOffline ? const Color(0xFFFDE68A) : AppColors.border),
            boxShadow: [
              BoxShadow(
                  color: Colors.black.withValues(alpha: 0.02),
                  blurRadius: 4,
                  offset: const Offset(0, 2))
            ]),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
                color: isOffline
                    ? const Color(0xFFFEF3C7)
                    : AppColors.primaryLight,
                shape: BoxShape.circle),
            child: Icon(
                isOffline
                    ? Icons.sync_problem
                    : Icons.medical_services_outlined,
                color: isOffline ? const Color(0xFFD97706) : AppColors.primary,
                size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(r['doctor_name'] as String? ?? '—',
                  style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                      color: AppColors.text)),
              Text(r['hospital_name'] as String? ?? '—',
                  style: const TextStyle(
                      fontSize: 12, color: AppColors.textSecondary)),
              if (isOffline && r['_syncError'] != null)
                Text(r['_syncError'].toString(),
                    style: const TextStyle(fontSize: 11, color: Colors.red)),
              if (r['staff_name'] != null && !isOffline)
                Text(r['staff_name'] as String,
                    style:
                        const TextStyle(fontSize: 11, color: AppColors.gray)),
              if (meetingWith.isNotEmpty)
                Text('Meeting Done With: ${meetingWith.join(', ')}',
                    style: const TextStyle(
                        fontSize: 11, color: AppColors.textSecondary)),
              if (jointLabel != null)
                Text(jointLabel,
                    style: const TextStyle(
                        fontSize: 12, color: AppColors.textSecondary)),
              if (r['notes'] != null && (r['notes'] as String).isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(r['notes'] as String,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 11,
                          fontStyle: FontStyle.italic,
                          color: AppColors.textSecondary)),
                ),
            ]),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (isOffline)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  margin: const EdgeInsets.only(bottom: 4),
                  decoration: BoxDecoration(
                      color: const Color(0xFFD97706),
                      borderRadius: BorderRadius.circular(4)),
                  child: const Text('Pending',
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: 9,
                          fontWeight: FontWeight.bold)),
                ),
              Text(
                  r['visit_time'] != null
                      ? _formatTimeOnly(r['visit_time'] as String)
                      : '',
                  style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: AppColors.primary)),
              if (isOwnerOrSup && !isOffline && r['can_edit'] != false)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.edit,
                          size: 16, color: AppColors.gray),
                      constraints: const BoxConstraints(),
                      padding: const EdgeInsets.only(top: 8, right: 8),
                      onPressed: () async {
                        try {
                          final details =
                              await _service.getById(r['id'] as int);
                          if (!mounted) return;
                          final res =
                              await context.push('/visit-edit', extra: details);
                          if (res == true && mounted) _load();
                        } catch (e) {
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(readableApiError(e))));
                          }
                        }
                      },
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete,
                          size: 16, color: AppColors.danger),
                      constraints: const BoxConstraints(),
                      padding: const EdgeInsets.only(top: 8),
                      onPressed: () => _deleteVisit(r),
                    ),
                  ],
                ),
              if (isOffline)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.sync,
                          size: 16, color: AppColors.primary),
                      constraints: const BoxConstraints(),
                      padding: const EdgeInsets.only(top: 8, right: 8),
                      onPressed: _syncPending,
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete,
                          size: 16, color: AppColors.danger),
                      constraints: const BoxConstraints(),
                      padding: const EdgeInsets.only(top: 8),
                      onPressed: () =>
                          _deleteOfflineDraft(r['_localId'] as String),
                    ),
                  ],
                ),
            ],
          ),
        ]),
      ),
    );
  }

  Widget _buildStaffAverageCard() {
    if (_personalAverage == null) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            AppColors.primary,
            Color.lerp(AppColors.primary, Colors.black, 0.15)!
          ],
        ),
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.1),
            blurRadius: 6,
            offset: const Offset(0, 3),
          )
        ],
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'My Averages this Month (${_selectedDate.month}/${_selectedDate.year})',
                style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 11,
                    fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              Text(
                'Total Visits: $_personalVisits   |   Worked: $_personalWorkingDays Days',
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.bold),
              ),
            ],
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '$_personalAverage',
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 24,
                    fontWeight: FontWeight.w800),
              ),
              const Text(
                'visits / day',
                style: TextStyle(color: Colors.white70, fontSize: 10),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final groups = <String, List<Map<String, dynamic>>>{};

    if (_isOwnerMode) {
      // Group by Staff Name
      for (final r in _records) {
        final map = r as Map<String, dynamic>;
        final groupStaffId =
            _selectedStaffId ?? map['staff'] ?? map['_ownerId'];
        final selectedStaff =
            _staffList.where((s) => s['id'] == groupStaffId).firstOrNull;
        final staffName = _selectedStaffId != null
            ? ((selectedStaff?['full_name'] as String?) ??
                (selectedStaff?['username'] as String?) ??
                'Staff')
            : ((map['staff_name'] as String?) ?? 'Unknown Staff');
        groups.putIfAbsent('$groupStaffId:$staffName', () => []).add(map);
      }
    } else {
      // Group by Date
      for (final r in _records) {
        final map = r as Map<String, dynamic>;
        final rawDate = map['date'] != null
            ? (map['date'] as String)
            : map['visit_time'] != null
                ? (map['visit_time'] as String).split('T')[0]
                : '';
        final dStr = rawDate.isNotEmpty ? formatDate(rawDate) : 'Unknown Date';
        groups.putIfAbsent(dStr, () => []).add(map);
      }
    }

    // Flatten groups so a month belonging to one staff member does not build
    // hundreds of cards inside one eagerly laid-out Column.
    final displayRows = <Object>[
      for (final entry in groups.entries) ...[entry.key, ...entry.value],
    ];
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Visit Report'),
        actions: [
          if (_legacyDrafts > 0)
            TextButton(
                onPressed: _recoverOldDrafts,
                child: const Text('Recover drafts')),
          if (_records.any((r) => r['is_offline_draft'] == true))
            TextButton.icon(
              onPressed: _syncPending,
              icon: const Icon(Icons.sync, color: AppColors.primary, size: 20),
              label: const Text('Sync',
                  style: TextStyle(
                      color: AppColors.primary, fontWeight: FontWeight.bold)),
            ),
          IconButton(
            tooltip: 'Retry visit report',
            onPressed: _load,
            icon: const Icon(Icons.refresh),
          ),
          IconButton(
            tooltip: 'Filters',
            icon: const Icon(Icons.tune_rounded),
            onPressed: _showFilterSheet,
          ),
        ],
      ),
      body: AppPageContent(
        maxWidth: 960,
        child: Column(
        children: [
          // ── Date Navigator ──────────────────────────────────────────

          Container(height: 1, color: const Color(0xFFEEEFF3)),

          if (!_isOwnerMode) _buildStaffAverageCard(),

          if (_loading && _records.isNotEmpty)
            const Column(children: [
              LinearProgressIndicator(),
              Text('Loading remaining visits…')
            ]),
          Expanded(
            child: _loading && _records.isEmpty
                ? const Center(child: CircularProgressIndicator())
                : Column(
                    children: [
                      if (_errorMessage != null)
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                              vertical: 8, horizontal: 16),
                          color: const Color(0xFFFEF2F2),
                          child: Text(_errorMessage!,
                              style: const TextStyle(
                                  color: AppColors.danger, fontSize: 12),
                              textAlign: TextAlign.center),
                        ),
                      Expanded(
                        child: _records.isEmpty
                            ? Center(
                                child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                    Text(_errorMessage == null
                                        ? 'No visits in this period'
                                        : 'Visit report unavailable'),
                                    if (_errorMessage != null)
                                      TextButton(
                                          onPressed: _load,
                                          child: const Text('Retry')),
                                  ]))
                            : ListView.builder(
                                padding:
                                    const EdgeInsets.fromLTRB(16, 8, 16, 24),
                                itemCount: displayRows.length,
                                itemBuilder: (context, i) {
                                  final row = displayRows[i];
                                  if (row is Map<String, dynamic>) {
                                    return Padding(
                                      padding: const EdgeInsets.only(bottom: 8),
                                      child: _buildVisitCard(row),
                                    );
                                  }
                                  final groupId = row as String;
                                  final groupKey = _isOwnerMode
                                      ? groupId
                                          .substring(groupId.indexOf(':') + 1)
                                      : groupId;

                                  Widget header;
                                  if (_isOwnerMode) {
                                    // Grouped by staff name: show staff details and average visits badge on left
                                    final stats = _staffAverages[groupId
                                        .substring(0, groupId.indexOf(':'))];
                                    final avg = stats?[
                                            'average_visits_per_working_day'] ??
                                        0.0;
                                    final visits = stats?['total_visits'] ?? 0;
                                    final workingDays =
                                        stats?['working_days'] ?? 0;

                                    header = Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                          4, 16, 0, 8),
                                      child: Row(
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 8, vertical: 4),
                                            decoration: BoxDecoration(
                                              color: AppColors.primary,
                                              borderRadius:
                                                  BorderRadius.circular(12),
                                            ),
                                            child: Text(
                                              '$avg',
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontSize: 11,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                              '$groupKey (Visits: $visits, Days: $workingDays)',
                                              style: const TextStyle(
                                                fontSize: 13,
                                                fontWeight: FontWeight.w700,
                                                color: AppColors.textSecondary,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    );
                                  } else {
                                    // Grouped by date: show standard date string header
                                    header = Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                          4, 16, 0, 8),
                                      child: Text(groupKey,
                                          style: const TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w700,
                                              color: AppColors.textSecondary)),
                                    );
                                  }

                                  return header;
                                },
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
