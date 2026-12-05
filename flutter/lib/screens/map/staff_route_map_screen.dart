import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import '../../core/constants/app_colors.dart';
import '../../services/supervisor_service.dart';
// Fix (Issue 1b): import the shared tile user-agent constant so all map
// screens use the same value.
import '../map/live_map_screen.dart' show kTileUserAgent;

class StaffRouteMapScreen extends StatefulWidget {
  final int staffId;
  final String date;
  const StaffRouteMapScreen({super.key, required this.staffId, this.date = ''});

  @override
  State<StaffRouteMapScreen> createState() => _StaffRouteMapScreenState();
}

class _StaffRouteMapScreenState extends State<StaffRouteMapScreen> {
  final _service = SupervisorService();
  final _mapController = MapController();

  Map<String, dynamic>? _data;
  bool _loading = true;
  late DateTime _date;

  // Fix (Issue 5b): generation counter prevents a slow response from an old
  // date overwriting the current date's data when the user navigates fast.
  int _loadGeneration = 0;

  // Playback
  int _playbackIndex = 0;
  bool _isPlaying = false;
  Timer? _playbackTimer;

  @override
  void initState() {
    super.initState();
    _date = widget.date.isNotEmpty
        ? DateTime.tryParse(widget.date) ?? DateTime.now()
        : DateTime.now();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  @override
  void dispose() {
    _playbackTimer?.cancel();
    _mapController.dispose();
    super.dispose();
  }

  String get _dateStr =>
      '${_date.year}-${_date.month.toString().padLeft(2, '0')}-${_date.day.toString().padLeft(2, '0')}';

  Future<void> _load() async {
    _playbackTimer?.cancel();
    // Fix (Issue 5b): increment generation so stale responses are discarded.
    final gen = ++_loadGeneration;
    setState(() {
      _loading = true;
      _isPlaying = false;
      _playbackIndex = 0;
    });
    try {
      final data = await _service.getStaffRoute(
          staffId: widget.staffId, date: _dateStr);
      // Fix (Issue 5b): discard response if a newer load was triggered.
      if (gen != _loadGeneration) return;
      if (mounted) setState(() { _data = data as Map<String, dynamic>?; _loading = false; });
    } catch (e) {
      // Fix (Issue 8): log the error instead of silently swallowing.
      debugPrint('StaffRouteMapScreen._load failed: $e');
      if (gen != _loadGeneration) return;
      if (mounted) setState(() { _data = null; _loading = false; });
    }
  }

  Future<void> _pickDate() async {
    final p = await showDatePicker(
        context: context,
        initialDate: _date,
        firstDate: DateTime(2020),
        lastDate: DateTime.now());
    if (p != null) {
      setState(() => _date = p);
      _load();
    }
  }

  // ── Data helpers ──────────────────────────────────────────────────────────
  List<dynamic> get _path => (_data?['path'] as List?) ?? [];
  List<dynamic> get _visits => (_data?['visits'] as List?) ?? [];
  dynamic get _punchIn => _data?['punch_in'];
  dynamic get _punchOut => _data?['punch_out'];
  List<dynamic>? get _roadRoute => _data?['road_route'] as List?;

  double _haversineKm(double lat1, double lng1, double lat2, double lng2) {
    const R = 6371.0;
    final dLat = (lat2 - lat1) * math.pi / 180;
    final dLng = (lng2 - lng1) * math.pi / 180;
    final a = math.pow(math.sin(dLat / 2), 2) +
        math.cos(lat1 * math.pi / 180) *
            math.cos(lat2 * math.pi / 180) *
            math.pow(math.sin(dLng / 2), 2);
    final c = a.toDouble();
    return R * 2 * math.atan2(math.sqrt(c), math.sqrt(1 - c));
  }

  double get _totalKm {
    final stats = _data?['day_stats'];
    if (stats is Map && stats['total_km'] is num) return (stats['total_km'] as num).toDouble();
    final rr = _roadRoute;
    if (rr != null && rr.length >= 2) {
      double total = 0;
      for (int i = 1; i < rr.length; i++) {
        final p1 = rr[i - 1] as List;
        final p2 = rr[i] as List;
        total += _haversineKm(
          (p1[0] as num).toDouble(), (p1[1] as num).toDouble(),
          (p2[0] as num).toDouble(), (p2[1] as num).toDouble(),
        );
      }
      return total;
    }
    final path = _path;
    if (path.length < 2) return 0;
    double total = 0;
    for (int i = 1; i < path.length; i++) {
      final lat1 = double.tryParse(path[i - 1]['latitude']?.toString() ?? '') ?? 0;
      final lng1 = double.tryParse(path[i - 1]['longitude']?.toString() ?? '') ?? 0;
      final lat2 = double.tryParse(path[i]['latitude']?.toString() ?? '') ?? 0;
      final lng2 = double.tryParse(path[i]['longitude']?.toString() ?? '') ?? 0;
      total += _haversineKm(lat1, lng1, lat2, lng2);
    }
    return total;
  }

  Color _timeColor(String? timestamp) {
    if (timestamp == null) return const Color(0xFF4ECDC4);
    final hour = DateTime.tryParse(timestamp)?.toLocal().hour ?? 12;
    if (hour < 10) return const Color(0xFFFF6B6B);
    if (hour < 12) return const Color(0xFF4ECDC4);
    if (hour < 14) return const Color(0xFF95E1D3);
    if (hour < 17) return const Color(0xFFF9D56E);
    return const Color(0xFFA8DADC);
  }

  LatLng get _mapCenter {
    final pi = _punchIn;
    if (pi != null) {
      final lat = double.tryParse(pi['latitude']?.toString() ?? '');
      final lng = double.tryParse(pi['longitude']?.toString() ?? '');
      if (lat != null && lng != null) return LatLng(lat, lng);
    }
    if (_path.isNotEmpty) {
      final lat = double.tryParse(_path[0]['latitude']?.toString() ?? '');
      final lng = double.tryParse(_path[0]['longitude']?.toString() ?? '');
      if (lat != null && lng != null) return LatLng(lat, lng);
    }
    return const LatLng(20.5937, 78.9629);
  }

  // ── Playback ──────────────────────────────────────────────────────────────
  void _togglePlayback() {
    if (_isPlaying) {
      _playbackTimer?.cancel();
      setState(() => _isPlaying = false);
    } else {
      setState(() => _isPlaying = true);
      _playbackTimer = Timer.periodic(const Duration(milliseconds: 300), (_) {
        final max = math.max(1, _path.length - 1);
        if (_playbackIndex >= max) {
          _playbackTimer?.cancel();
          if (mounted) setState(() { _isPlaying = false; _playbackIndex = max; });
        } else {
          final next = _playbackIndex + 1;
          final p = _path[next];
          final lat = double.tryParse(p['latitude']?.toString() ?? '');
          final lng = double.tryParse(p['longitude']?.toString() ?? '');
          if (mounted) {
            setState(() => _playbackIndex = next);
            if (lat != null && lng != null) {
              _mapController.move(LatLng(lat, lng), _mapController.camera.zoom);
            }
          }
        }
      });
    }
  }

  // ── Build ─────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final hasData = _data != null && (_path.isNotEmpty || _punchIn != null);
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Staff Route Map'),
        backgroundColor: AppColors.white,
        foregroundColor: AppColors.text,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        actions: [
          TextButton.icon(
            onPressed: _pickDate,
            icon: const Icon(Icons.calendar_today_outlined, size: 16),
            label: Text(_dateStr,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : !hasData
              ? _buildEmpty()
              : Column(children: [
                  _buildHeaderCard(),
                  Expanded(child: _buildMap()),
                ]),
    );
  }

  // ── Empty state ───────────────────────────────────────────────────────────
  Widget _buildEmpty() {
    return Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 80, height: 80,
          decoration: const BoxDecoration(
              color: AppColors.grayLight, shape: BoxShape.circle),
          child: const Icon(Icons.map_outlined, size: 40, color: AppColors.grayMedium),
        ),
        const SizedBox(height: 16),
        const Text('No Location Data',
            style: TextStyle(
                fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.text)),
        const SizedBox(height: 6),
        const Text('No route information available for this date',
            style: TextStyle(fontSize: 14, color: AppColors.textSecondary)),
      ]),
    );
  }

  // ── Header card ───────────────────────────────────────────────────────────
  Widget _buildHeaderCard() {
    final maxIdx = math.max(1, _path.length - 1);
    final currentPoint =
        _path.isNotEmpty && _playbackIndex < _path.length ? _path[_playbackIndex] : null;
    String currentTime = '--:--';
    if (currentPoint?['timestamp'] != null) {
      final dt = DateTime.tryParse(currentPoint!['timestamp'].toString())?.toLocal();
      if (dt != null) {
        currentTime =
            '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
      }
    }
    final km = _totalKm;
    final isRoad = (_roadRoute?.length ?? 0) >= 2;

    return Container(
      color: AppColors.white,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(children: [
        // ── Stats row ────────────────────────────────────────────────────
        Row(children: [
          _StatChip(
              icon: Icons.route_outlined,
              value: '${km.toStringAsFixed(1)} km',
              label: isRoad ? 'Road Dist.' : 'Distance',
              color: AppColors.primary),
          const SizedBox(width: 8),
          _StatChip(
              icon: Icons.gps_fixed,
              value: '${_path.length}',
              label: 'GPS Points',
              color: AppColors.secondary),
          const SizedBox(width: 8),
          _StatChip(
              icon: Icons.medical_services_outlined,
              value: '${_visits.length}',
              label: 'Visits',
              color: const Color(0xFF0891B2)),
        ]),
        const SizedBox(height: 10),
        // ── Legend ───────────────────────────────────────────────────────
        Row(children: [
          _LegendDot(color: AppColors.success, label: 'Punch In'),
          const SizedBox(width: 14),
          _LegendDot(color: AppColors.primary, label: 'Visit'),
          const SizedBox(width: 14),
          _LegendDot(color: AppColors.danger, label: 'Punch Out'),
          const Spacer(),
          if (isRoad)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                  color: const Color(0xFFD1FAE5),
                  borderRadius: BorderRadius.circular(20)),
              child: const Text('🛣️ Road-snapped',
                  style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF059669))),
            ),
        ]),
        if (_path.isNotEmpty) ...[
          const SizedBox(height: 10),
          // ── Playback controls ─────────────────────────────────────────
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
                color: AppColors.grayLight,
                borderRadius: BorderRadius.circular(10)),
            child: Column(children: [
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                const Text('Timeline Playback',
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.text)),
                Text(currentTime,
                    style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primary)),
              ]),
              const SizedBox(height: 8),
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                _PlayBtn(
                    icon: Icons.skip_previous_rounded,
                    onTap: () {
                      _playbackTimer?.cancel();
                      setState(() { _isPlaying = false; _playbackIndex = 0; });
                    }),
                const SizedBox(width: 10),
                _PlayBtn(
                    icon: _isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    primary: true,
                    onTap: _togglePlayback),
                const SizedBox(width: 10),
                _PlayBtn(
                    icon: Icons.skip_next_rounded,
                    onTap: () {
                      _playbackTimer?.cancel();
                      setState(() { _isPlaying = false; _playbackIndex = maxIdx; });
                    }),
              ]),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: maxIdx > 0 ? _playbackIndex / maxIdx : 0,
                  backgroundColor: AppColors.grayMedium,
                  valueColor: const AlwaysStoppedAnimation(AppColors.primary),
                  minHeight: 6,
                ),
              ),
              const SizedBox(height: 4),
              Text('$_playbackIndex / $maxIdx points',
                  style: const TextStyle(
                      fontSize: 10, color: AppColors.textSecondary)),
            ]),
          ),
        ],
      ]),
    );
  }

  // ── Map ───────────────────────────────────────────────────────────────────
  Widget _buildMap() {
    final rr = _roadRoute;
    final hasRoad = rr != null && rr.length >= 2;

    final polylines = <Polyline>[];
    if (hasRoad) {
      // Shadow
      polylines.add(Polyline(
        points: rr!
            .map((p) =>
                LatLng((p[0] as num).toDouble(), (p[1] as num).toDouble()))
            .toList(),
        color: const Color(0x261E3A5F),
        strokeWidth: 8,
      ));
      // 5 progress colour segments
      const segColors = [
        Color(0xFFFF6B6B),
        Color(0xFF4ECDC4),
        Color(0xFF95E1D3),
        Color(0xFFF9D56E),
        Color(0xFFA8DADC),
      ];
      final segSize = (rr.length / 5).ceil();
      for (int s = 0; s < 5; s++) {
        final start = s * segSize;
        final end = math.min((s + 1) * segSize + 1, rr.length);
        if (start >= rr.length) break;
        final seg = rr.sublist(start, end);
        if (seg.length < 2) continue;
        polylines.add(Polyline(
          points: seg
              .map((p) =>
                  LatLng((p[0] as num).toDouble(), (p[1] as num).toDouble()))
              .toList(),
          color: segColors[s],
          strokeWidth: 5,
        ));
      }
    } else if (_path.length > 1) {
      // Time-based coloured segments from raw GPS
      for (int i = 1; i < _path.length; i++) {
        final lat1 = double.tryParse(_path[i - 1]['latitude']?.toString() ?? '') ?? 0;
        final lng1 = double.tryParse(_path[i - 1]['longitude']?.toString() ?? '') ?? 0;
        final lat2 = double.tryParse(_path[i]['latitude']?.toString() ?? '') ?? 0;
        final lng2 = double.tryParse(_path[i]['longitude']?.toString() ?? '') ?? 0;
        polylines.add(Polyline(
          points: [LatLng(lat1, lng1), LatLng(lat2, lng2)],
          color: _timeColor(_path[i]['timestamp']?.toString()),
          strokeWidth: 5,
        ));
      }
    }

    // Playback head marker
    final playbackMarkers = <Marker>[];
    if (_path.isNotEmpty && _playbackIndex < _path.length) {
      final p = _path[_playbackIndex];
      final lat = double.tryParse(p['latitude']?.toString() ?? '');
      final lng = double.tryParse(p['longitude']?.toString() ?? '');
      if (lat != null && lng != null) {
        playbackMarkers.add(Marker(
          point: LatLng(lat, lng),
          child: Container(
            width: 18, height: 18,
            decoration: BoxDecoration(
              color: AppColors.primary,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 3),
              boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 4)],
            ),
          ),
        ));
      }
    }

    // Visit markers
    final visitMarkers = _visits
        .where((v) => v['latitude'] != null && v['longitude'] != null)
        .map((v) {
          final lat = double.tryParse(v['latitude']?.toString() ?? '') ?? 0;
          final lng = double.tryParse(v['longitude']?.toString() ?? '') ?? 0;
          return Marker(
            point: LatLng(lat, lng),
            child: GestureDetector(
              onTap: () => _showVisitPopup(v),
              child: Container(
                width: 30, height: 30,
                decoration: const BoxDecoration(
                  color: AppColors.primary,
                  shape: BoxShape.circle,
                  boxShadow: [BoxShadow(color: Colors.black26, blurRadius: 4)],
                ),
                child: const Icon(Icons.medical_services,
                    color: Colors.white, size: 16),
              ),
            ),
          );
        })
        .toList();

    // Punch In / Out
    final piData = _punchIn;
    final poData = _punchOut;
    final piLat = double.tryParse(piData?['latitude']?.toString() ?? '');
    final piLng = double.tryParse(piData?['longitude']?.toString() ?? '');
    final poLat = double.tryParse(poData?['latitude']?.toString() ?? '');
    final poLng = double.tryParse(poData?['longitude']?.toString() ?? '');

    return FlutterMap(
      mapController: _mapController,
      options: MapOptions(initialCenter: _mapCenter, initialZoom: 13),
      children: [
        TileLayer(
          urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
          userAgentPackageName: kTileUserAgent,
          errorImage: const AssetImage('assets/tile_error.png'),
          evictErrorTileStrategy: EvictErrorTileStrategy.notVisibleRespectMargin,
        ),
        RichAttributionWidget(
          attributions: [
            TextSourceAttribution('© OpenStreetMap contributors'),
          ],
        ),
        if (polylines.isNotEmpty) PolylineLayer(polylines: polylines),
        MarkerLayer(markers: [
          ...visitMarkers,
          ...playbackMarkers,
          if (piLat != null && piLng != null)
            Marker(
                point: LatLng(piLat, piLng),
                child: _PunchMarker(label: 'IN', color: AppColors.success)),
          if (poLat != null && poLng != null)
            Marker(
                point: LatLng(poLat, poLng),
                child: _PunchMarker(label: 'OUT', color: AppColors.danger)),
        ]),
      ],
    );
  }

  // ── Visit popup ───────────────────────────────────────────────────────────
  void _showVisitPopup(dynamic v) {
    final doctor = v['doctor_name'] ?? '—';
    final hospital = (v['hospital_name'] ?? '') as String;
    final product = (v['product_name'] ?? '') as String;
    final dt = v['visit_time'] != null
        ? DateTime.tryParse(v['visit_time'].toString())?.toLocal()
        : null;
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Text('Dr. $doctor',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (hospital.isNotEmpty)
                _PopupRow(Icons.local_hospital_outlined, hospital, AppColors.primary),
              if (product.isNotEmpty)
                _PopupRow(Icons.medication_outlined, product, const Color(0xFF10B981)),
              if (dt != null)
                _PopupRow(
                  Icons.access_time,
                  '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}',
                  AppColors.textSecondary,
                ),
            ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close')),
        ],
      ),
    );
  }
}

// ── Sub-widgets ──────────────────────────────────────────────────────────────

class _StatChip extends StatelessWidget {
  final IconData icon;
  final String value;
  final String label;
  final Color color;
  const _StatChip(
      {required this.icon,
      required this.value,
      required this.label,
      required this.color});

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
        decoration: BoxDecoration(
            color: color.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(10)),
        child: Row(children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 6),
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(value,
                style: TextStyle(
                    fontSize: 14, fontWeight: FontWeight.w800, color: color)),
            Text(label,
                style: const TextStyle(
                    fontSize: 10, color: AppColors.textSecondary)),
          ]),
        ]),
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  final Color color;
  final String label;
  const _LegendDot({required this.color, required this.label});

  @override
  Widget build(BuildContext context) => Row(children: [
        Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 4),
        Text(label,
            style: const TextStyle(
                fontSize: 11,
                color: AppColors.textSecondary,
                fontWeight: FontWeight.w500)),
      ]);
}

class _PlayBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;
  final bool primary;
  const _PlayBtn({required this.icon, this.onTap, this.primary = false});

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onTap,
        child: Container(
          width: primary ? 44 : 36,
          height: primary ? 44 : 36,
          decoration: BoxDecoration(
            color: primary ? AppColors.primary : AppColors.white,
            shape: BoxShape.circle,
            border: Border.all(color: AppColors.primary),
            boxShadow: primary
                ? const [BoxShadow(color: Colors.black12, blurRadius: 4)]
                : null,
          ),
          child: Icon(icon,
              size: primary ? 22 : 18,
              color: primary ? Colors.white : AppColors.primary),
        ),
      );
}

class _PunchMarker extends StatelessWidget {
  final String label;
  final Color color;
  const _PunchMarker({required this.label, required this.color});

  @override
  Widget build(BuildContext context) => Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 3),
          boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 4)],
        ),
        child: Center(
          child: Text(label,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 9,
                  fontWeight: FontWeight.w800)),
        ),
      );
}

class _PopupRow extends StatelessWidget {
  final IconData icon;
  final String text;
  final Color color;
  const _PopupRow(this.icon, this.text, this.color);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 6),
          Flexible(
              child: Text(text,
                  style: TextStyle(fontSize: 13, color: color))),
        ]),
      );
}
