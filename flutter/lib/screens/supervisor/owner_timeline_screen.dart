import '../../widgets/page_filters.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import '../../core/constants/app_colors.dart';
import '../../services/punch_service.dart';
import '../../services/supervisor_service.dart';
import '../../services/websocket_service.dart';
import '../../utils/helpers.dart';
import '../../utils/location_utils.dart';
import '../../widgets/timeline_activity_card.dart';
import '../../widgets/pulsing_location_marker.dart';
import '../../widgets/app_page_content.dart';
// Fix (Issue 1b): import the shared tile user-agent constant.
import '../map/live_map_screen.dart' show kTileUserAgent;

class OwnerTimelineScreen extends StatefulWidget {
  const OwnerTimelineScreen({super.key});

  @override
  State<OwnerTimelineScreen> createState() => _OwnerTimelineScreenState();
}

class _OwnerTimelineScreenState extends State<OwnerTimelineScreen> {
  bool _showFilters = false;

  final _timelineService = TimelineService();
  final _locationService = LocationService();
  final _supService = SupervisorService();

  // Staff
  List<Map<String, dynamic>> _staffList = [];
  Map<String, dynamic>? _selectedStaff;
  bool _loadingStaff = true;

  // Date
  DateTime _selectedDate = DateTime.now();

  // Timeline data
  List<dynamic> _entries = [];
  Map<String, dynamic>? _session;
  Map<String, dynamic>? _dayStats;
  Map<String, dynamic>? _lastLocation;
  bool _loading = false;
  int _expandedIdx = -1;
  StreamSubscription<Map<String, dynamic>>? _wsSubscription;

  // Map
  bool _showMap = true;
  bool _mapLoading = false;
  Map<String, dynamic>? _mapData;
  List<LatLng> _activityFocus = [];
  int _focusRevision = 0;

  Future<void> _locateActivity(Map<String, dynamic> entry) async {
    final points = <LatLng>[];
    for (final prefix in ['', 'end_']) {
      final lat = double.tryParse('${entry['${prefix}latitude']}');
      final lng = double.tryParse('${entry['${prefix}longitude']}');
      if (lat != null && lng != null) points.add(LatLng(lat, lng));
    }
    if (points.isEmpty || _selectedStaff == null) return;
    final gen = _loadGeneration;
    setState(() {
      _activityFocus = points;
      _focusRevision++;
      _showMap = true;
    });
    if (_mapData != null || _mapLoading) return;
    setState(() => _mapLoading = true);
    try {
      final data = await _locationService.mapTimeline(
          _selectedStaff!['id'] as int, _dateStr);
      if (mounted && gen == _loadGeneration) setState(() => _mapData = data);
    } catch (_) {
      if (mounted && gen == _loadGeneration) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content:
                Text('Could not load the route. Tap the activity to retry.')));
      }
    } finally {
      if (mounted && gen == _loadGeneration)
        setState(() => _mapLoading = false);
    }
  }

  // Geocode cache
  final Map<int, String?> _geocodeCache = {};
  final Set<int> _geocodeLoading = {};

  // Fix (Issue 5b): generation counter prevents a slow response from an old
  // date/staff overwriting the current data when the user navigates fast.
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadStaff();
    });
  }

  @override
  void dispose() {
    _wsSubscription?.cancel();
    webSocketService.disconnectAll();
    super.dispose();
  }

  Future<void> _loadStaff() async {
    try {
      // A deactivated staff member's old timeline remains available.
      final data = await _supService.staffList(includeInactive: true);
      final list = (data is List ? data : (data['results'] ?? [])) as List;
      setState(() {
        _staffList = list.cast<Map<String, dynamic>>();
        _loadingStaff = false;
        if (_staffList.isNotEmpty) {
          _selectedStaff = _staffList.first;
          _load();
          _scheduleRefresh();
        }
      });
    } catch (e) {
      // Fix (Issue 8): log instead of silently swallowing.
      debugPrint('OwnerTimelineScreen._loadStaff failed: $e');
      setState(() => _loadingStaff = false);
    }
  }

  void _scheduleRefresh() {
    _wsSubscription?.cancel();
    if (_isToday) {
      // Use WebSocket for real-time today updates
      _connectWebSocket();
    }
  }

  void _connectWebSocket() {
    final staffId = _selectedStaff?['id'] as int?;
    if (staffId == null) return;

    webSocketService.connectTimeline(staffId, _dateStr);
    _wsSubscription = webSocketService.timelineStream.listen(
      (data) {
        if (!mounted || !_isToday) return;
        if (data['event_type'] == 'location') {
          final payload = data['payload'] as Map<String, dynamic>?;
          final loc = payload?['last_location'] as Map<String, dynamic>?;
          if (loc != null) setState(() => _lastLocation = loc);
          return;
        }
        setState(() {
          _entries = (data['entries'] as List?) ?? [];
          _session = data['session'] as Map<String, dynamic>?;
          _dayStats = data['day_stats'] as Map<String, dynamic>?;
          if (data['last_location'] != null) {
            _lastLocation = data['last_location'] as Map<String, dynamic>;
          }
        });
      },
      onError: (e) {
        // Fix (Issue 8): log instead of silently swallowing.
        debugPrint('Owner timeline WebSocket error: $e');
      },
    );
  }

  Future<void> _load() async {
    if (_selectedStaff == null) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    // Fix (Issue 5b): increment generation so stale responses are discarded.
    final gen = ++_loadGeneration;
    _activityFocus = [];
    _focusRevision++;
    setState(() {
      _loading = true;
      _geocodeCache.clear();
      _geocodeLoading.clear();
      _expandedIdx = -1;
      _mapData = null;
    });
    try {
      debugPrint("--- TIMELINE SCREEN DEBUG ---");
      debugPrint(
          "Selected staff: ${_selectedStaff!['id']} (${_selectedStaff!['username']})");
      debugPrint("Selected date: $_dateStr");

      final raw =
          await _timelineService.get(_selectedStaff!['id'] as int, _dateStr);
      final data = raw;
      // Fix (Issue 5b): discard response if a newer load was triggered.
      if (gen != _loadGeneration) return;
      if (mounted) {
        setState(() {
          _entries = (data['entries'] as List?) ?? [];
          _session = data['session'] as Map<String, dynamic>?;
          _dayStats = data['day_stats'] as Map<String, dynamic>?;
          _lastLocation = data['last_location'] as Map<String, dynamic>?;
          _loading = false;
        });
      }

      if (_showMap) {
        setState(() => _mapLoading = true);
        try {
          final mdata = await _locationService.mapTimeline(
              _selectedStaff!['id'] as int, _dateStr);
          // Fix (Issue 5b): discard stale map response.
          if (gen != _loadGeneration) return;
          if (mounted) {
            setState(() {
              _mapData = mdata;
              if (mdata['last_location'] != null && _lastLocation == null) {
                _lastLocation = mdata['last_location'] as Map<String, dynamic>;
              }
              _mapLoading = false;
            });
          }
        } catch (e) {
          // Fix (Issue 8): log instead of silently swallowing.
          debugPrint('OwnerTimelineScreen._load map fetch failed: $e');
          if (gen != _loadGeneration) return;
          if (mounted) {
            setState(() {
              _mapData = null;
              _mapLoading = false;
            });
          }
        }
      }
    } catch (e) {
      // Fix (Issue 8): log instead of silently swallowing.
      debugPrint('OwnerTimelineScreen._load failed: $e');
      if (gen != _loadGeneration) return;
      if (mounted) {
        setState(() {
          _entries = [];
          _session = null;
          _dayStats = null;
          _lastLocation = null;
          _loading = false;
        });
      }
    }
  }

  // ─── Date helpers ──────────────────────────────────────────────────────────

  String get _dateStr =>
      '${_selectedDate.year}-${_selectedDate.month.toString().padLeft(2, '0')}-${_selectedDate.day.toString().padLeft(2, '0')}';

  bool get _isToday {
    final now = DateTime.now();
    return _selectedDate.year == now.year &&
        _selectedDate.month == now.month &&
        _selectedDate.day == now.day;
  }

  String get _dateLabel {
    const wdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const months = [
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
      'Dec'
    ];
    final d = _selectedDate;
    return '${wdays[d.weekday - 1]}, ${months[d.month - 1]} ${d.day}';
  }

  void _goPrev() {
    setState(
        () => _selectedDate = _selectedDate.subtract(const Duration(days: 1)));
    _load();
    _scheduleRefresh();
  }

  void _goNext() {
    final next = _selectedDate.add(const Duration(days: 1));
    if (next.isAfter(DateTime.now())) return;
    setState(() => _selectedDate = next);
    _load();
    _scheduleRefresh();
  }

  // ─── Map ───────────────────────────────────────────────────────────────────

  Future<void> _toggleMap() async {
    if (_showMap) {
      setState(() => _showMap = false);
      return;
    }
    if (_selectedStaff == null) {
      if (mounted) {
        setState(() {
          _showMap = true;
          _mapLoading = false;
          _mapData = null;
        });
      }
      return;
    }
    if (_mapData == null) {
      setState(() => _mapLoading = true);
      try {
        final data = await _locationService.mapTimeline(
            _selectedStaff!['id'] as int, _dateStr);
        setState(() {
          _mapData = data;
          if (data['last_location'] != null && _lastLocation == null) {
            _lastLocation = data['last_location'] as Map<String, dynamic>;
          }
        });
      } catch (e) {
        // Fix (Issue 8): log instead of silently swallowing.
        debugPrint('OwnerTimelineScreen._toggleMap failed: $e');
        setState(() => _mapData = null);
      } finally {
        setState(() => _mapLoading = false);
      }
    }
    setState(() => _showMap = true);
  }

  // ─── Staff picker bottom sheet ─────────────────────────────────────────────

  Future<void> _pickStaff() async {
    final ctrl = TextEditingController();
    Map<String, dynamic>? chosen = _selectedStaff;

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
      builder: (ctx) => StatefulBuilder(builder: (ctx, setModal) {
        final q = ctrl.text.toLowerCase();
        final filtered = _staffList.where((s) {
          if (q.isEmpty) return true;
          final name =
              '${s['first_name'] ?? ''} ${s['last_name'] ?? ''} ${s['full_name'] ?? ''}'
                  .toLowerCase();
          return name.contains(q);
        }).toList();

        return Padding(
          padding:
              EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
          child: SizedBox(
            height: MediaQuery.of(ctx).size.height * 0.6,
            child: Column(children: [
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
                    final name =
                        '${s['first_name'] ?? ''} ${s['last_name'] ?? ''}'
                                .trim()
                                .isNotEmpty
                            ? '${s['first_name'] ?? ''} ${s['last_name'] ?? ''}'
                                .trim()
                            : s['username'] as String? ?? '—';
                    final isInactive = s['is_active'] == false;
                    final sel = chosen?['id'] == s['id'];
                    return ListTile(
                      leading: CircleAvatar(
                        radius: 18,
                        backgroundColor:
                            sel ? AppColors.primary : AppColors.primaryLight,
                        child: Text(
                          name.isNotEmpty ? name[0].toUpperCase() : '?',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                            color: sel ? Colors.white : AppColors.primary,
                          ),
                        ),
                      ),
                      title: Text(name,
                          style: TextStyle(
                              fontWeight:
                                  sel ? FontWeight.w700 : FontWeight.normal,
                              color: sel ? AppColors.primary : AppColors.text)),
                      subtitle: isInactive
                          ? const Text('Deactivated — historical data')
                          : null,
                      trailing: sel
                          ? const Icon(Icons.check,
                              color: AppColors.primary, size: 18)
                          : null,
                      onTap: () {
                        chosen = s;
                        Navigator.of(ctx).pop();
                      },
                    );
                  },
                ),
              ),
            ]),
          ),
        );
      }),
    );

    if (chosen != null && chosen!['id'] != _selectedStaff?['id']) {
      setState(() => _selectedStaff = chosen);
      _load();
      _scheduleRefresh();
    }
  }

  // ─── Helpers ───────────────────────────────────────────────────────────────

  IconData _iconFor(String? type) {
    switch (type) {
      case 'punch_in':
        return Icons.login_rounded;
      case 'punch_out':
        return Icons.logout_rounded;
      case 'visit':
        return Icons.medical_services_outlined;
      default:
        return Icons.circle_outlined;
    }
  }

  Color _colorFor(String? type) {
    switch (type) {
      case 'punch_in':
        return AppColors.success;
      case 'punch_out':
        return AppColors.danger;
      case 'visit':
        return AppColors.primary;
      default:
        return AppColors.gray;
    }
  }

  String _titleFor(Map<String, dynamic> e) {
    final type = e['type'] as String?;
    switch (type) {
      case 'punch_in':
        return 'Day Started';
      case 'punch_out':
        return 'Day Closed';
      case 'visit':
        final doc = e['doctor_name'] as String?;
        return doc != null ? 'Dr. $doc' : 'Doctor Visit';
      default:
        return 'Event';
    }
  }

  String get _staffDisplayName {
    if (_selectedStaff == null) return '';
    final fn = _selectedStaff!['first_name'] as String? ?? '';
    final ln = _selectedStaff!['last_name'] as String? ?? '';
    return '$fn $ln'.trim().isNotEmpty
        ? '$fn $ln'.trim()
        : _selectedStaff!['username'] as String? ?? '';
  }

  // ─── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Staff Timeline'),
        actions: [
          if (_isToday)
            Container(
              margin: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                  color: AppColors.primary,
                  borderRadius: BorderRadius.circular(10)),
              child: const Text('Today',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.bold)),
            ),
          PageFilterButton(
              expanded: _showFilters,
              onPressed: () => setState(() => _showFilters = !_showFilters)),
        ],
      ),
      body: _loadingStaff
          ? const Center(child: CircularProgressIndicator())
          : AppPageContent(
              maxWidth: 960,
              child: Column(children: [
              // ── Staff picker field ──────────────────────────────────
              PageFilterPanel(
                  expanded: _showFilters,
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    GestureDetector(
                      onTap: _pickStaff,
                      child: Container(
                        margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 11),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border:
                              Border.all(color: AppColors.primary, width: 1.4),
                          boxShadow: [
                            BoxShadow(
                                color: Colors.black.withValues(alpha: 0.04),
                                blurRadius: 6)
                          ],
                        ),
                        child: Row(children: [
                          const Icon(Icons.person_outline,
                              size: 20, color: AppColors.primary),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              _staffDisplayName.isEmpty
                                  ? 'Select Staff'
                                  : _staffDisplayName,
                              style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.text),
                            ),
                          ),
                          const Icon(Icons.keyboard_arrow_down,
                              color: AppColors.primary),
                        ]),
                      ),
                    ),

                    // ── Date navigation bar ─────────────────────────────────
                    Container(
                      color: Colors.white,
                      margin: const EdgeInsets.only(top: 10),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 8),
                      child: Row(children: [
                        IconButton(
                          icon: const Icon(Icons.chevron_left,
                              color: AppColors.primary),
                          onPressed: _goPrev,
                        ),
                        Expanded(
                          child: GestureDetector(
                            onTap: () async {
                              final p = await showDatePicker(
                                  context: context,
                                  initialDate: _selectedDate,
                                  firstDate: DateTime(2020),
                                  lastDate: DateTime.now());
                              if (p != null) {
                                setState(() => _selectedDate = p);
                                _load();
                              }
                            },
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(Icons.calendar_today,
                                    size: 16, color: AppColors.primary),
                                const SizedBox(width: 6),
                                Text(_dateLabel,
                                    style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.text)),
                              ],
                            ),
                          ),
                        ),
                        IconButton(
                          icon: Icon(Icons.chevron_right,
                              color: _isToday
                                  ? Colors.grey.shade300
                                  : AppColors.primary),
                          onPressed: _isToday ? null : _goNext,
                        ),
                      ]),
                    ),

                    // ── Session / stats card ────────────────────────────────
                  ])),
              if (_session != null || _dayStats != null) _buildHeaderCard(),

              // ── Last / Current location card ────────────────────────
              if (_isToday &&
                  _lastLocation != null &&
                  _session?['punch_out_time'] == null)
                _buildLastLocationCard(),

              // ── Route map ───────────────────────────────────────────
              if (_showMap) _buildRouteMap(),

              // ── Timeline entries ────────────────────────────────────
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : _selectedStaff == null
                        ? const Center(
                            child: Text('Choose a staff member using Filters',
                                style: TextStyle(
                                    color: AppColors.textSecondary,
                                    fontSize: 14)))
                        : _entries.isEmpty
                            ? Center(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    const Icon(Icons.calendar_today_outlined,
                                        size: 48, color: AppColors.gray),
                                    const SizedBox(height: 12),
                                    Text(
                                      'No activity for $_staffDisplayName on this day',
                                      style: const TextStyle(
                                          color: AppColors.textSecondary,
                                          fontSize: 14),
                                      textAlign: TextAlign.center,
                                    ),
                                  ],
                                ),
                              )
                            : RefreshIndicator(
                                onRefresh: _load,
                                child: ListView.builder(
                                  padding: EdgeInsets.fromLTRB(
                                      16,
                                      16,
                                      16,
                                      MediaQuery.of(context).padding.bottom +
                                          24),
                                  itemCount: _entries.length,
                                  itemBuilder: (_, i) => _buildTimelineItem(i),
                                ),
                              ),
              ),
            ]),
            ),
    );
  }

  // ─── Header card ──────────────────────────────────────────────────────────

  Widget _buildHeaderCard() {
    final s = _session;
    final ds = _dayStats;
    final outageKm = (ds?['outage_km'] as num?)?.toDouble() ?? 0;
    final outageText = outageKm % 1 == 0
        ? outageKm.toStringAsFixed(0)
        : outageKm.toStringAsFixed(2);
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          boxShadow: [
            BoxShadow(
                color: Colors.black.withValues(alpha: 0.05),
                blurRadius: 8,
                offset: const Offset(0, 2))
          ]),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (s != null) ...[
            Row(children: [
              const Icon(Icons.access_time, size: 16, color: AppColors.primary),
              const SizedBox(width: 6),
              Text(formatTime(s['punch_in_time'] as String?),
                  style: const TextStyle(
                      fontWeight: FontWeight.w700, color: AppColors.punchIn)),
              if (s['punch_out_time'] != null) ...[
                const Text(' → ',
                    style: TextStyle(color: AppColors.textSecondary)),
                Text(formatTime(s['punch_out_time'] as String?),
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, color: AppColors.danger)),
              ] else ...[
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                      color: AppColors.punchIn.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(6)),
                  child: const Text('Active',
                      style: TextStyle(
                          color: AppColors.punchIn,
                          fontSize: 11,
                          fontWeight: FontWeight.bold)),
                ),
              ],
            ]),
            const SizedBox(height: 10),
          ],
          if (ds != null)
            Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                    'Total: ${ds['total_km'] ?? 0} km${ds['has_gps_gaps'] == true ? ' (includes estimated GPS gaps)' : ''}')),
          if (ds != null)
            Row(children: [
              _statBubble('${ds['walking_km'] ?? 0} km', 'Walk',
                  const Color(0xFF059669), const Color(0xFFECFDF5)),
              const SizedBox(width: 6),
              _statBubble('${ds['vehicle_km'] ?? 0} km', 'Drive',
                  const Color(0xFF2563EB), const Color(0xFFEFF6FF)),
              const SizedBox(width: 6),
              _statBubble(() {
                final totalMins = ds['total_waiting_minutes'] != null
                    ? (ds['total_waiting_minutes'] as num).toInt()
                    : 0;
                final h = totalMins ~/ 60;
                final m = totalMins % 60;
                return '${h.toString().padLeft(2, '0')}h ${m.toString().padLeft(2, '0')}m';
              }(), 'Wait', const Color(0xFFD97706), const Color(0xFFFFFBEB)),
              const SizedBox(width: 6),
              _statBubble(() {
                final totalHours =
                    (ds['total_hours'] as num?)?.toDouble() ?? 0.0;
                final h = totalHours.floor();
                final m = ((totalHours - h) * 60).round();
                return '${h.toString().padLeft(2, '0')}h ${m.toString().padLeft(2, '0')}m';
              }(), 'Active', const Color(0xFF7C3AED), const Color(0xFFF5F3FF)),
            ]),
          const SizedBox(height: 10),
          Row(children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                  color: AppColors.primaryLight,
                  borderRadius: BorderRadius.circular(8)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.people, size: 14, color: AppColors.primary),
                const SizedBox(width: 4),
                Text(
                    '${_entries.where((e) => (e as Map)['type'] == 'visit').length}',
                    style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primary)),
                const SizedBox(width: 4),
                const Text('Visits',
                    style: TextStyle(fontSize: 11, color: AppColors.primary)),
              ]),
            ),
            if (outageKm > 0) ...[
              const SizedBox(width: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                    color: const Color(0xFFFEE2E2),
                    borderRadius: BorderRadius.circular(8)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.warning_amber_rounded,
                      size: 14, color: Color(0xFFDC2626)),
                  const SizedBox(width: 4),
                  Text(
                    '$outageText km',
                    style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFFDC2626)),
                  ),
                  const SizedBox(width: 4),
                  const Text('Outage',
                      style: TextStyle(fontSize: 11, color: Color(0xFFDC2626))),
                ]),
              ),
            ],
            const Spacer(),
            GestureDetector(
              onTap: _toggleMap,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: _showMap
                      ? AppColors.danger.withValues(alpha: 0.1)
                      : AppColors.primary,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(
                    _showMap ? Icons.close : Icons.map,
                    size: 16,
                    color: _showMap ? AppColors.danger : Colors.white,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    _showMap ? 'Hide Route' : 'Route Map',
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: _showMap ? AppColors.danger : Colors.white),
                  ),
                ]),
              ),
            ),
          ]),
        ],
      ),
    );
  }

  Widget _statBubble(String value, String label, Color color, Color bg) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration:
            BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10)),
        child: Column(children: [
          Text(value,
              style: TextStyle(
                  fontSize: 13, fontWeight: FontWeight.w800, color: color)),
          Text(label, style: TextStyle(fontSize: 10, color: color)),
        ]),
      ),
    );
  }

  // ─── Route map ────────────────────────────────────────────────────────────

  Widget _buildRouteMap() {
    if (_mapLoading) {
      return Container(
        margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        height: 250,
        decoration: BoxDecoration(
            color: Colors.white, borderRadius: BorderRadius.circular(14)),
        child: const Center(child: CircularProgressIndicator()),
      );
    }
    if (_mapData == null) {
      return Container(
        margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        height: 120,
        decoration: BoxDecoration(
            color: Colors.white, borderRadius: BorderRadius.circular(14)),
        child: const Center(
          child: Text('No route data',
              style: TextStyle(color: AppColors.textSecondary, fontSize: 14)),
        ),
      );
    }

    final path = (_mapData!['path'] as List?) ?? [];
    final visits = (_mapData!['visits'] as List?) ?? [];
    final punchIn = _mapData!['punch_in'] as Map<String, dynamic>?;
    final punchOut = _mapData!['punch_out'] as Map<String, dynamic>?;

    double parseLat(dynamic v) =>
        v is num ? v.toDouble() : double.tryParse('$v') ?? 0;

    final polyPoints = <LatLng>[];
    final polylines = <Polyline>[];

    for (final p in path) {
      final lat = parseLat(p['latitude']);
      final lng = parseLat(p['longitude']);
      if (lat != 0 && lng != 0) polyPoints.add(LatLng(lat, lng));
    }

    final roadSegments = _mapData!['road_segments'] as List?;
    if (roadSegments != null && roadSegments.isNotEmpty) {
      for (final seg in roadSegments) {
        final state = seg['state'] as String?;
        final pointsRaw = seg['route'] as List?;
        if (pointsRaw == null || pointsRaw.isEmpty) continue;
        final segPoints = <LatLng>[];
        for (final coord in pointsRaw) {
          if (coord is List && coord.length >= 2) {
            segPoints.add(LatLng(parseLat(coord[0]), parseLat(coord[1])));
          }
        }
        if (segPoints.length < 2) continue;
        final strokeColor = state == 'outage'
            ? const Color(0xFFDC2626)
            : (state == 'drive'
                ? const Color(0xFF2563EB)
                : const Color(0xFF059669));
        polylines.insert(
            0,
            Polyline(
                points: segPoints,
                strokeWidth: 8,
                color: strokeColor.withValues(alpha: 0.15)));
        polylines.add(Polyline(
          points: segPoints,
          strokeWidth: 3,
          color: strokeColor.withValues(alpha: 0.95),
          pattern: state == 'outage'
              ? StrokePattern.dashed(segments: const [6.0, 4.0])
              : const StrokePattern.solid(),
        ));
      }
    } else if (polyPoints.isNotEmpty) {
      polylines.add(Polyline(
          points: polyPoints, strokeWidth: 3, color: AppColors.primary));
    }

    final markers = <Marker>[];

    if (punchIn != null && punchIn['latitude'] != null) {
      markers.add(Marker(
        point: LatLng(
            parseLat(punchIn['latitude']), parseLat(punchIn['longitude'])),
        width: 34,
        height: 34,
        child: Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
              color: const Color(0xFF34A853),
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 3),
              boxShadow: [
                BoxShadow(
                    color: const Color(0xFF34A853).withValues(alpha: 0.4),
                    blurRadius: 8)
              ]),
          child: const Center(
              child: Text('IN',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w800))),
        ),
      ));
    }

    if (punchOut != null && punchOut['latitude'] != null) {
      markers.add(Marker(
        point: LatLng(
            parseLat(punchOut['latitude']), parseLat(punchOut['longitude'])),
        width: 34,
        height: 34,
        child: Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
              color: const Color(0xFFEA4335),
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 3),
              boxShadow: [
                BoxShadow(
                    color: const Color(0xFFEA4335).withValues(alpha: 0.4),
                    blurRadius: 8)
              ]),
          child: const Center(
              child: Text('OUT',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      fontWeight: FontWeight.w800))),
        ),
      ));
    }

    for (var i = 0; i < visits.length; i++) {
      final v = visits[i] as Map<String, dynamic>;
      final lat = parseLat(v['latitude']);
      final lng = parseLat(v['longitude']);
      if (lat == 0 || lng == 0) continue;
      markers.add(Marker(
        point: LatLng(lat, lng),
        width: 30,
        height: 30,
        child: Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
              color: const Color(0xFF4285F4),
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 3),
              boxShadow: [
                BoxShadow(
                    color: const Color(0xFF4285F4).withValues(alpha: 0.4),
                    blurRadius: 8)
              ]),
          child: Center(
              child: Text('${i + 1}',
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w700))),
        ),
      ));
    }

    if (_isToday &&
        _lastLocation != null &&
        _session?['punch_out_time'] == null) {
      final llat = parseLat(_lastLocation!['latitude']);
      final llng = parseLat(_lastLocation!['longitude']);
      if (llat != 0 && llng != 0) {
        markers.add(Marker(
          point: LatLng(llat, llng),
          width: 40,
          height: 40,
          child: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
                color: Colors.blueAccent,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 3),
                boxShadow: [
                  BoxShadow(
                      color: Colors.blueAccent.withValues(alpha: 0.5),
                      blurRadius: 10,
                      spreadRadius: 2)
                ]),
            child: const Center(
                child: Icon(Icons.navigation, color: Colors.white, size: 20)),
          ),
        ));
      }
    }

    LatLng center = const LatLng(20.5937, 78.9629);
    double zoom = 5;
    for (var i = 0; i < _activityFocus.length; i++) {
      markers.add(Marker(
          point: _activityFocus[i],
          width: 72,
          height: 72,
          child: PulsingLocationMarker(
              label:
                  i == 0 ? 'Selected activity start' : 'Selected activity end',
              color: i == 0 ? Colors.purple : Colors.deepOrange)));
    }
    LatLngBounds? bounds;

    if (polyPoints.isNotEmpty) {
      center = polyPoints.first;
      zoom = 13;
      if (polyPoints.length > 1) {
        double minLat = polyPoints.first.latitude;
        double maxLat = polyPoints.first.latitude;
        double minLng = polyPoints.first.longitude;
        double maxLng = polyPoints.first.longitude;
        for (final p in polyPoints) {
          if (p.latitude < minLat) minLat = p.latitude;
          if (p.latitude > maxLat) maxLat = p.latitude;
          if (p.longitude < minLng) minLng = p.longitude;
          if (p.longitude > maxLng) maxLng = p.longitude;
        }
        final latPad = (maxLat - minLat) * 0.15;
        final lngPad = (maxLng - minLng) * 0.15;
        bounds = LatLngBounds(
          LatLng(minLat - latPad, minLng - lngPad),
          LatLng(maxLat + latPad, maxLng + lngPad),
        );
      }
    } else if (punchIn != null && punchIn['latitude'] != null) {
      center =
          LatLng(parseLat(punchIn['latitude']), parseLat(punchIn['longitude']));
      zoom = 13;
    }

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      height: 280,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
              color: Colors.black.withValues(alpha: 0.06),
              blurRadius: 8,
              offset: const Offset(0, 2))
        ],
      ),
      child: FlutterMap(
        key: ValueKey(
            'map_${_selectedStaff?['id']}_${_dateStr}_$_focusRevision'),
        options: MapOptions(
          initialCameraFit: _activityFocus.isNotEmpty
              ? CameraFit.bounds(
                  bounds: LatLngBounds.fromPoints(_activityFocus),
                  padding: const EdgeInsets.all(48),
                  maxZoom: 17)
              : null,
          initialCenter: bounds != null
              ? LatLng((bounds.south + bounds.north) / 2,
                  (bounds.west + bounds.east) / 2)
              : center,
          initialZoom: bounds != null ? _zoomForBounds(bounds) : zoom,
        ),
        children: [
          TileLayer(
            urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
            userAgentPackageName: kTileUserAgent,
            maxZoom: 20,
            errorImage: const AssetImage('assets/tile_error.png'),
            evictErrorTileStrategy:
                EvictErrorTileStrategy.notVisibleRespectMargin,
          ),
          RichAttributionWidget(
            attributions: [
              TextSourceAttribution('© OpenStreetMap contributors'),
            ],
          ),
          if (polylines.isNotEmpty) PolylineLayer(polylines: polylines),
          MarkerLayer(markers: markers),
          if (_activityFocus.isNotEmpty)
            Align(
                alignment: Alignment.topRight,
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: ElevatedButton.icon(
                    onPressed: () => setState(() {
                      _activityFocus = [];
                      _focusRevision++;
                    }),
                    icon: const Icon(Icons.route, size: 18),
                    label: const Text('Full route'),
                  ),
                )),
        ],
      ),
    );
  }

  double _zoomForBounds(LatLngBounds bounds) {
    final latDiff = (bounds.north - bounds.south).abs();
    final lngDiff = (bounds.east - bounds.west).abs();
    final maxDiff = latDiff > lngDiff ? latDiff : lngDiff;
    if (maxDiff < 0.002) return 17;
    if (maxDiff < 0.005) return 16;
    if (maxDiff < 0.01) return 15;
    if (maxDiff < 0.02) return 14;
    if (maxDiff < 0.05) return 13;
    if (maxDiff < 0.1) return 12;
    if (maxDiff < 0.3) return 11;
    if (maxDiff < 0.5) return 10;
    return 9;
  }

  // ─── Timeline item ────────────────────────────────────────────────────────

  Widget _buildTimelineItem(int i) {
    final e = _entries[i] as Map<String, dynamic>;
    if (TimelineActivityCard.supports(e['type'])) {
      return TimelineActivityCard(
          entry: e,
          isLast: i == _entries.length - 1,
          onLocate: () => _locateActivity(e));
    }
    final type = e['type'] as String?;
    final color = _colorFor(type);
    final isLast = i == _entries.length - 1;
    final isExpanded = _expandedIdx == i;
    final isVisit = type == 'visit';

    void maybeGeocode(int idx) {
      final entry = _entries[idx] as Map<String, dynamic>;
      final lat = double.tryParse(entry['latitude']?.toString() ?? '');
      final lng = double.tryParse(entry['longitude']?.toString() ?? '');
      if (lat == null || lng == null) return;
      if (_geocodeCache.containsKey(idx) || _geocodeLoading.contains(idx))
        return;
      _geocodeLoading.add(idx);
      LocationUtils.reverseGeocode(lat, lng).then((name) {
        if (mounted) {
          setState(() {
            _geocodeCache[idx] = name;
            _geocodeLoading.remove(idx);
          });
        }
      });
    }

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Column(children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.15), shape: BoxShape.circle),
              child: Icon(_iconFor(type), color: color, size: 18),
            ),
            if (!isLast)
              Expanded(
                  child: Container(width: 2, color: const Color(0xFFE5E7EB))),
          ]),
          const SizedBox(width: 12),
          Expanded(
            child: GestureDetector(
              onTap: isVisit
                  ? () {
                      final next = isExpanded ? -1 : i;
                      setState(() => _expandedIdx = next);
                      if (next != -1) maybeGeocode(next);
                    }
                  : null,
              child: Container(
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border(left: BorderSide(color: color, width: 3)),
                    boxShadow: [
                      BoxShadow(
                          color: Colors.black.withValues(alpha: 0.04),
                          blurRadius: 4)
                    ]),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(formatTime(e['time'] as String?),
                                  style: TextStyle(
                                      fontSize: 11,
                                      color: color,
                                      fontWeight: FontWeight.w600)),
                              const SizedBox(height: 2),
                              Text(_titleFor(e),
                                  style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.text)),
                              if (isVisit && e['hospital_name'] != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 3),
                                  child: Row(children: [
                                    const Icon(Icons.business,
                                        size: 12, color: AppColors.primary),
                                    const SizedBox(width: 4),
                                    Expanded(
                                      child: Text(e['hospital_name'] as String,
                                          style: const TextStyle(
                                              fontSize: 12,
                                              color: AppColors.primary)),
                                    ),
                                  ]),
                                ),
                              if (isVisit && e['product_name'] != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 3),
                                  child: Row(children: [
                                    const Icon(Icons.medical_services,
                                        size: 12, color: AppColors.secondary),
                                    const SizedBox(width: 4),
                                    Expanded(
                                      child: Text(e['product_name'] as String,
                                          style: const TextStyle(
                                              fontSize: 12,
                                              color: AppColors.secondary)),
                                    ),
                                  ]),
                                ),
                            ],
                          ),
                        ),
                        if (isVisit)
                          Icon(
                              isExpanded
                                  ? Icons.keyboard_arrow_up
                                  : Icons.keyboard_arrow_down,
                              color: AppColors.gray),
                      ]),
                    ),

                    // Expanded visit details
                    if (isVisit && isExpanded) ...[
                      const Divider(height: 1, thickness: 1),
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if ((e['products_shown'] as List?)?.isNotEmpty ==
                                true) ...[
                              const Text('Products Shown:',
                                  style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      color: AppColors.text)),
                              const SizedBox(height: 4),
                              ...((e['products_shown'] as List)
                                  .map((p) => Padding(
                                        padding:
                                            const EdgeInsets.only(bottom: 2),
                                        child: Row(children: [
                                          const Icon(Icons.visibility,
                                              size: 12,
                                              color: AppColors.secondary),
                                          const SizedBox(width: 4),
                                          Text(p['name'] as String? ?? '',
                                              style: const TextStyle(
                                                  fontSize: 12,
                                                  color: AppColors.text)),
                                        ]),
                                      ))),
                              const SizedBox(height: 8),
                            ],
                            Wrap(spacing: 6, runSpacing: 4, children: [
                              if (e['sample_asked'] == true)
                                _flag('Sample Asked', const Color(0xFF7C3AED),
                                    const Color(0xFFEDE9FE)),
                              if (e['sample_given'] == true)
                                _flag('Sample Given', const Color(0xFF16A34A),
                                    const Color(0xFFDCFCE7)),
                              if (e['activated_asked'] == true)
                                _flag('Activity Asked', const Color(0xFF059669),
                                    const Color(0xFFD1FAE5)),
                            ]),
                            if (e['notes'] != null &&
                                (e['notes'] as String).isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Text(e['notes'] as String,
                                  style: const TextStyle(
                                      fontSize: 12,
                                      color: AppColors.textSecondary)),
                            ],
                            // View Visit Details button
                            if (e['visit_id'] != null) ...[
                              const SizedBox(height: 10),
                              GestureDetector(
                                onTap: () =>
                                    context.push('/visit/${e['visit_id']}'),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 7),
                                  decoration: BoxDecoration(
                                    color: AppColors.primaryLight,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.open_in_new,
                                          size: 14, color: AppColors.primary),
                                      SizedBox(width: 6),
                                      Text('View Visit Details',
                                          style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w700,
                                              color: AppColors.primary)),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                            if (e['latitude'] != null &&
                                e['longitude'] != null) ...[
                              const SizedBox(height: 8),
                              Row(children: [
                                const Icon(Icons.location_on_outlined,
                                    size: 13, color: AppColors.gray),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    _geocodeLoading.contains(i)
                                        ? 'Locating...'
                                        : (_geocodeCache[i] ??
                                            '${(double.tryParse(e["latitude"].toString()) ?? 0).toStringAsFixed(4)}°, '
                                                '${(double.tryParse(e["longitude"].toString()) ?? 0).toStringAsFixed(4)}°'),
                                    style: const TextStyle(
                                        fontSize: 11,
                                        color: AppColors.textSecondary),
                                  ),
                                ),
                              ]),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _flag(String label, Color color, Color bg) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration:
            BoxDecoration(color: bg, borderRadius: BorderRadius.circular(8)),
        child: Text(label,
            style: TextStyle(
                fontSize: 11, fontWeight: FontWeight.w600, color: color)),
      );

  // ─── Last / Current Location Card ───
  Widget _buildLastLocationCard() {
    final loc = _lastLocation!;
    final lat = loc['latitude'] is num
        ? (loc['latitude'] as num).toDouble()
        : double.tryParse(loc['latitude']?.toString() ?? '');
    final lng = loc['longitude'] is num
        ? (loc['longitude'] as num).toDouble()
        : double.tryParse(loc['longitude']?.toString() ?? '');
    final battery = loc['battery_level'] as int?;
    final tsRaw = loc['timestamp'] as String?;
    String timeAgo = '';
    if (tsRaw != null) {
      try {
        final ts = DateTime.parse(tsRaw).toLocal();
        final diff = DateTime.now().difference(ts);
        if (diff.inMinutes < 1) {
          timeAgo = 'just now';
        } else if (diff.inMinutes < 60) {
          timeAgo = '${diff.inMinutes} min ago';
        } else {
          timeAgo = '${diff.inHours}h ${diff.inMinutes % 60}m ago';
        }
      } catch (_) {}
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Card(
        elevation: 2,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              const _PulsingDot(),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Text('Live Location',
                            style: TextStyle(
                                fontWeight: FontWeight.bold, fontSize: 13)),
                        const SizedBox(width: 6),
                        if (timeAgo.isNotEmpty)
                          Text(timeAgo,
                              style: TextStyle(
                                  fontSize: 11, color: Colors.grey[600])),
                      ],
                    ),
                    if (lat != null && lng != null)
                      Text(
                        '${lat.toStringAsFixed(5)}, ${lng.toStringAsFixed(5)}',
                        style: const TextStyle(
                            fontSize: 11,
                            color: Colors.blueGrey,
                            fontFamily: 'monospace'),
                      ),
                  ],
                ),
              ),
              if (battery != null) ...[
                const SizedBox(width: 8),
                Column(
                  children: [
                    Icon(
                      battery > 80
                          ? Icons.battery_full
                          : battery > 40
                              ? Icons.battery_5_bar
                              : battery > 20
                                  ? Icons.battery_2_bar
                                  : Icons.battery_alert,
                      size: 20,
                      color: battery > 20 ? Colors.green[700] : Colors.red,
                    ),
                    Text('$battery%',
                        style: TextStyle(
                            fontSize: 10,
                            color:
                                battery > 20 ? Colors.green[700] : Colors.red)),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// ─── Pulsing dot indicator for live location ───────────────────────────────
class _PulsingDot extends StatefulWidget {
  const _PulsingDot();
  @override
  State<_PulsingDot> createState() => _PulsingDotState();
}

class _PulsingDotState extends State<_PulsingDot>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _anim;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 900))
      ..repeat(reverse: true);
    _anim = Tween<double>(begin: 0.4, end: 1.0)
        .animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut));
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _anim,
        builder: (_, __) => Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.green.withOpacity(_anim.value),
            boxShadow: [
              BoxShadow(
                  color: Colors.green.withOpacity(_anim.value * 0.6),
                  blurRadius: 6,
                  spreadRadius: 2),
            ],
          ),
        ),
      );
}
