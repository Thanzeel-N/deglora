import 'package:fieldwork_app/core/config/app_config.dart';
// import 'dart:async';
// import 'package:flutter/material.dart';
// import 'package:flutter_map/flutter_map.dart';
// import 'package:go_router/go_router.dart';
// import 'package:latlong2/latlong.dart';
// import '../../core/constants/app_colors.dart';
// import '../../services/punch_service.dart';
// import '../../services/websocket_service.dart';

// class LiveMapScreen extends StatefulWidget {
//   const LiveMapScreen({super.key});

//   @override
//   State<LiveMapScreen> createState() => _LiveMapScreenState();
// }

// class _LiveMapScreenState extends State<LiveMapScreen> {
//   final _locationService = LocationService();
//   final _mapController = MapController();
//   late StreamSubscription<List<dynamic>> _wsSubscription;
//   List<dynamic> _locations = [];
//   bool _loading = true;
//   Timer? _fallbackTimer;

//   @override
//   void initState() {
//     super.initState();
//     WidgetsBinding.instance.addPostFrameCallback((_) {
//       if (mounted) {
//         _connectWebSocket();
//         // Always poll REST every 5s — ensures updates even when WebSocket
//         // is blocked (common on web) or server uses InMemoryChannelLayer.
//         _fallbackTimer = Timer.periodic(
//             const Duration(seconds: 5), (_) => _loadFallback());
//       }
//     });
//   }

//   @override
//   void dispose() {
//     _wsSubscription.cancel();
//     _fallbackTimer?.cancel();
//     webSocketService.disconnectAll();
//     _mapController.dispose();
//     super.dispose();
//   }

//   void _connectWebSocket() {
//     webSocketService.connectLiveMap();
//     _wsSubscription = webSocketService.liveMapStream.listen(
//       (data) {
//         if (mounted) {
//           setState(() {
//             _locations = data;
//             _loading = false;
//           });
//         }
//       },
//       onError: (_) {
//         if (mounted) setState(() => _loading = false);
//       },
//     );
//   }

//   Future<void> _loadFallback() async {
//     try {
//       final data = await _locationService.getLiveLocations();
//       if (mounted) {
//         setState(() {
//           _locations = data is List ? data : [];
//           _loading = false;
//         });
//       }
//     } catch (_) {}
//   }

//   int get _activeCount =>
//       _locations.where((s) => s['is_active'] != false).length;

//   @override
//   Widget build(BuildContext context) {
//     if (_loading) {
//       return Scaffold(
//         appBar: AppBar(title: const Text('Live Map')),
//         body: const Center(
//           child: Column(mainAxisSize: MainAxisSize.min, children: [
//             CircularProgressIndicator(),
//             SizedBox(height: 12),
//             Text('Loading live locations…',
//                 style: TextStyle(color: AppColors.textSecondary)),
//           ]),
//         ),
//       );
//     }

//     if (_locations.isEmpty) {
//       return Scaffold(
//         appBar: AppBar(title: const Text('Live Map')),
//         body: Center(
//           child: Column(mainAxisSize: MainAxisSize.min, children: [
//             Container(
//               width: 80,
//               height: 80,
//               decoration: const BoxDecoration(
//                   color: AppColors.grayLight, shape: BoxShape.circle),
//               child: const Icon(Icons.location_off,
//                   size: 40, color: AppColors.grayMedium),
//             ),
//             const SizedBox(height: 16),
//             const Text('No Staff Activity',
//                 style: TextStyle(
//                     fontSize: 18,
//                     fontWeight: FontWeight.w700,
//                     color: AppColors.text)),
//             const SizedBox(height: 6),
//             const Text('No staff members have punched in today',
//                 style: TextStyle(
//                     fontSize: 14, color: AppColors.textSecondary)),
//             const SizedBox(height: 20),
//             ElevatedButton.icon(
//               onPressed: () {
//                 setState(() => _loading = true);
//                 _loadFallback();
//               },
//               icon: const Icon(Icons.refresh, color: Colors.white),
//               label: const Text('Refresh',
//                   style: TextStyle(
//                       fontWeight: FontWeight.w700, color: Colors.white)),
//               style: ElevatedButton.styleFrom(
//                   backgroundColor: AppColors.primary,
//                   shape: RoundedRectangleBorder(
//                       borderRadius: BorderRadius.circular(10))),
//             ),
//           ]),
//         ),
//       );
//     }

//     double _parseSafe(dynamic v) {
//       if (v is num) return v.toDouble();
//       if (v == null) return double.nan;
//       final s = '$v'.trim();
//       if (s.isEmpty || s == 'null') return double.nan;
//       return double.tryParse(s) ?? double.nan;
//     }

//     final validLocations = _locations.where((l) {
//       final lat = _parseSafe(l['latitude']);
//       final lng = _parseSafe(l['longitude']);
//       return lat.isFinite && lng.isFinite && (lat != 0 || lng != 0);
//     }).toList();

//     final markers = validLocations.map((l) {
//       final lat = _parseSafe(l['latitude']);
//       final lng = _parseSafe(l['longitude']);
//       final isActive = l['is_active'] != false;
//       final activity = l['activity_type'] as String? ?? 'idle';

//       Color pinColor = const Color(0xFFEA4335); // Out
//       IconData pinIcon = Icons.person;
//       if (isActive) {
//         if (activity == 'walk') {
//           pinColor = const Color(0xFF059669); // Green
//           pinIcon = Icons.directions_walk;
//         } else if (activity == 'drive') {
//           pinColor = const Color(0xFF2563EB); // Blue
//           pinIcon = Icons.directions_car;
//         } else {
//           pinColor = const Color(0xFF4285F4); // Default Blue
//           pinIcon = Icons.person; // Idle
//         }
//       }

//       return Marker(
//         point: LatLng(lat, lng),
//         width: 36,
//         height: 36,
//         child: GestureDetector(
//           onTap: () => _showStaffInfo(l as Map<String, dynamic>),
//           child: Container(
//             width: 36,
//             height: 36,
//             decoration: BoxDecoration(
//               color: pinColor,
//               shape: BoxShape.circle,
//               border: Border.all(color: Colors.white, width: 3),
//               boxShadow: [
//                 BoxShadow(
//                     color: Colors.black.withValues(alpha: 0.3),
//                     blurRadius: 8)
//               ],
//             ),
//             child: Center(
//               child: isActive
//                   ? Icon(pinIcon, color: Colors.white, size: 18)
//                   : const Text('OUT',
//                       style: TextStyle(
//                           color: Colors.white,
//                           fontSize: 9,
//                           fontWeight: FontWeight.w800)),
//             ),
//           ),
//         ),
//       );
//     }).toList();

//     // Calculate bounds
//     final centerLat = validLocations.isNotEmpty
//         ? _parseSafe(validLocations.first['latitude'])
//         : 20.5;
//     final centerLng = validLocations.isNotEmpty
//         ? _parseSafe(validLocations.first['longitude'])
//         : 78.9;

//     return Scaffold(
//       body: Column(children: [
//         // ── Top Bar ──
//         Container(
//           padding: EdgeInsets.fromLTRB(
//               16, MediaQuery.of(context).padding.top + 8, 16, 8),
//           color: Colors.white,
//           child: Row(children: [
//             IconButton(
//               icon: const Icon(Icons.arrow_back),
//               onPressed: () => context.pop(),
//             ),
//             Container(
//               width: 10,
//               height: 10,
//               decoration: const BoxDecoration(
//                   color: AppColors.success, shape: BoxShape.circle),
//             ),
//             const SizedBox(width: 8),
//             const Text('Live Tracking',
//                 style: TextStyle(
//                     fontSize: 16,
//                     fontWeight: FontWeight.w700,
//                     color: AppColors.text)),
//             const Spacer(),
//             Container(
//               padding: const EdgeInsets.symmetric(
//                   horizontal: 12, vertical: 4),
//               decoration: BoxDecoration(
//                   color: AppColors.primaryLight,
//                   borderRadius: BorderRadius.circular(10)),
//               child: Text(
//                   '$_activeCount Active / ${_locations.length} Total',
//                   style: const TextStyle(
//                       fontSize: 12,
//                       fontWeight: FontWeight.w700,
//                       color: AppColors.primary)),
//             ),
//           ]),
//         ),

//         // ── Legend ──
//         Container(
//           padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
//           color: Colors.white,
//           child: Row(children: [
//             Container(
//               width: 10,
//               height: 10,
//               decoration: const BoxDecoration(
//                   color: Color(0xFF2563EB), shape: BoxShape.circle),
//             ),
//             const SizedBox(width: 5),
//             const Text('Active',
//                 style: TextStyle(
//                     fontSize: 11,
//                     fontWeight: FontWeight.w600,
//                     color: AppColors.textSecondary)),
//             const SizedBox(width: 16),
//             Container(
//               width: 10,
//               height: 10,
//               decoration: const BoxDecoration(
//                   color: Color(0xFF9CA3AF), shape: BoxShape.circle),
//             ),
//             const SizedBox(width: 5),
//             const Text('Punched Out',
//                 style: TextStyle(
//                     fontSize: 11,
//                     fontWeight: FontWeight.w600,
//                     color: AppColors.textSecondary)),
//             const Spacer(),
//             GestureDetector(
//               onTap: _loadFallback,
//               child: Container(
//                 padding: const EdgeInsets.symmetric(
//                     horizontal: 10, vertical: 4),
//                 decoration: BoxDecoration(
//                     color: AppColors.primaryLight,
//                     borderRadius: BorderRadius.circular(12)),
//                 child: const Row(
//                     mainAxisSize: MainAxisSize.min,
//                     children: [
//                       Icon(Icons.refresh,
//                           size: 14, color: AppColors.primary),
//                       SizedBox(width: 4),
//                       Text('Refresh',
//                           style: TextStyle(
//                               fontSize: 11,
//                               fontWeight: FontWeight.w700,
//                               color: AppColors.primary)),
//                     ]),
//               ),
//             ),
//           ]),
//         ),
//         const Divider(height: 1),

//         // ── Staff Strip ──
//         Container(
//           padding: const EdgeInsets.symmetric(
//               horizontal: 12, vertical: 8),
//           color: Colors.white,
//           child: SingleChildScrollView(
//             scrollDirection: Axis.horizontal,
//             child: Row(
//               children: _locations.map((s) {
//                 final isActive = s['is_active'] != false;
//                 final battery = s['battery_level'];
//                 final visits = s['visits_today'] ?? 0;
//                 return GestureDetector(
//                   onTap: () {
//                     final lat = _parseSafe(s['latitude']);
//                     final lng = _parseSafe(s['longitude']);
//                     if (lat.isFinite && lng.isFinite) {
//                       _mapController.move(LatLng(lat, lng), 15);
//                     }
//                   },
//                   child: Container(
//                     margin: const EdgeInsets.only(right: 8),
//                     padding: const EdgeInsets.symmetric(
//                         horizontal: 10, vertical: 6),
//                     decoration: BoxDecoration(
//                       color: isActive
//                           ? AppColors.primaryLight
//                           : AppColors.grayLight,
//                       borderRadius: BorderRadius.circular(20),
//                       border: Border.all(
//                           color: isActive
//                               ? AppColors.primary
//                               : AppColors.border),
//                     ),
//                     child: Row(
//                       mainAxisSize: MainAxisSize.min,
//                       children: [
//                         Icon(Icons.person_outline,
//                             size: 18,
//                             color: isActive
//                                 ? AppColors.primary
//                                 : AppColors.grayMedium),
//                         const SizedBox(width: 4),
//                         Text(
//                           (s['staff_name'] as String? ?? 'Staff')
//                               .split(' ')
//                               .first,
//                           style: TextStyle(
//                               fontSize: 12,
//                               fontWeight: FontWeight.w600,
//                               color: isActive
//                                   ? AppColors.text
//                                   : AppColors.textSecondary),
//                         ),
//                         if (battery != null) ...[
//                           const SizedBox(width: 4),
//                           Icon(
//                             (battery as num) > 75
//                                 ? Icons.battery_full
//                                 : (battery > 25
//                                     ? Icons.battery_3_bar
//                                     : Icons.battery_1_bar),
//                             size: 14,
//                             color: battery > 50
//                                 ? const Color(0xFF10B981)
//                                 : battery > 25
//                                     ? const Color(0xFFF59E0B)
//                                     : const Color(0xFFEF4444),
//                           ),
//                           Text('$battery%',
//                               style: TextStyle(
//                                   fontSize: 10,
//                                   fontWeight: FontWeight.w700,
//                                   color: battery > 50
//                                       ? const Color(0xFF10B981)
//                                       : battery > 25
//                                           ? const Color(0xFFF59E0B)
//                                           : const Color(0xFFEF4444))),
//                         ],
//                         const SizedBox(width: 4),
//                         Container(
//                           padding: const EdgeInsets.symmetric(
//                               horizontal: 5, vertical: 1),
//                           decoration: BoxDecoration(
//                               color: isActive
//                                   ? AppColors.primary
//                                   : AppColors.border,
//                               borderRadius: BorderRadius.circular(8)),
//                           child: Text('$visits',
//                               style: TextStyle(
//                                   fontSize: 10,
//                                   fontWeight: FontWeight.w800,
//                                   color: isActive
//                                       ? Colors.white
//                                       : AppColors.textSecondary)),
//                         ),
//                       ],
//                     ),
//                   ),
//                 );
//               }).toList(),
//             ),
//           ),
//         ),
//         const Divider(height: 1),

//         // ── Map ──
//         Expanded(
//           child: FlutterMap(
//             mapController: _mapController,
//             options: MapOptions(
//               initialCenter: LatLng(centerLat, centerLng),
//               initialZoom: validLocations.length > 1 ? 10 : 14,
//             ),
//             children: [
//               TileLayer(
//                 urlTemplate:
//                     'https://{s}.basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}{r}.png',
//                 subdomains: const ['a', 'b', 'c', 'd'],
//                 userAgentPackageName: AppConfig.applicationId,
//               ),
//               MarkerLayer(markers: markers),
//             ],
//           ),
//         ),
//       ]),
//     );
//   }

//   void _showStaffInfo(Map<String, dynamic> loc) {
//     final isActive = loc['is_active'] != false;
//     final battery = loc['battery_level'];
//     final visits = loc['visits_today'] ?? 0;
//     final device =
//         '${loc['device_brand'] ?? ''} ${loc['device_model'] ?? ''}'.trim();
//     final ts = loc['timestamp'] as String?;

//     showModalBottomSheet(
//       context: context,
//       shape: const RoundedRectangleBorder(
//           borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
//       builder: (_) => Padding(
//         padding: const EdgeInsets.all(20),
//         child: Column(mainAxisSize: MainAxisSize.min, children: [
//           Row(children: [
//             Container(
//               width: 48,
//               height: 48,
//               decoration: BoxDecoration(
//                 color: isActive
//                     ? const Color(0xFFDBEAFE)
//                     : const Color(0xFFFEE2E2),
//                 shape: BoxShape.circle,
//               ),
//               child: Icon(Icons.person,
//                   color: isActive
//                       ? AppColors.primary
//                       : AppColors.danger),
//             ),
//             const SizedBox(width: 12),
//             Expanded(
//               child: Column(
//                   crossAxisAlignment: CrossAxisAlignment.start,
//                   children: [
//                     Text(loc['staff_name'] as String? ?? 'Staff',
//                         style: const TextStyle(
//                             fontWeight: FontWeight.w700,
//                             fontSize: 16)),
//                     Row(children: [
//                       Container(
//                         width: 8,
//                         height: 8,
//                         decoration: BoxDecoration(
//                             color: isActive
//                                 ? AppColors.success
//                                 : AppColors.danger,
//                             shape: BoxShape.circle),
//                       ),
//                       const SizedBox(width: 4),
//                       Text(isActive ? 'Active' : 'Punched Out',
//                           style: TextStyle(
//                               fontSize: 12,
//                               color: isActive
//                                   ? AppColors.success
//                                   : AppColors.danger)),
//                     ]),
//                   ]),
//             ),
//           ]),
//           const SizedBox(height: 16),
//           if (device.isNotEmpty)
//             _infoRow(Icons.phone_android, device),
//           if (battery != null)
//             _infoRow(
//                 Icons.battery_std,
//                 '$battery%',
//                 (battery as num) > 50
//                     ? AppColors.success
//                     : (battery > 25
//                         ? AppColors.warning
//                         : AppColors.danger)),
//           _infoRow(Icons.check_circle, '$visits visits today',
//               AppColors.success),
//           if (ts != null)
//             _infoRow(Icons.access_time, 'Last update: $ts',
//                 AppColors.textSecondary),
//         ]),
//       ),
//     );
//   }

//   Widget _infoRow(IconData icon, String text, [Color? color]) => Padding(
//         padding: const EdgeInsets.symmetric(vertical: 4),
//         child: Row(children: [
//           Icon(icon,
//               size: 16,
//               color: color ?? AppColors.textSecondary),
//           const SizedBox(width: 8),
//           Text(text,
//               style: TextStyle(
//                   fontSize: 13,
//                   color: color ?? AppColors.text)),
//         ]),
//       );
// }

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';
import '../../core/constants/app_colors.dart';
import '../../services/punch_service.dart';
import '../../services/websocket_service.dart';

// Fix: single shared constant so all map screens send the same
// userAgentPackageName to the tile provider (was inconsistent across files).
const String kTileUserAgent = AppConfig.applicationId;

class LiveMapScreen extends StatefulWidget {
  const LiveMapScreen({super.key});

  @override
  State<LiveMapScreen> createState() => _LiveMapScreenState();
}

class _LiveMapScreenState extends State<LiveMapScreen> {
  final _locationService = LocationService();
  final _mapController = MapController();

  // Fix (Issue 7d): was `late StreamSubscription<...>`, which threw
  // LateInitializationError in dispose() if the WebSocket never connected
  // (e.g. connect failed before listen() ran). Now nullable + null-safe cancel.
  StreamSubscription<List<dynamic>>? _wsSubscription;

  List<dynamic> _locations = [];
  bool _loading = true;
  Timer? _fallbackTimer;

  // Fix (Issue 5a): race condition between WebSocket pushes and the 5s REST
  // fallback poll. WebSocket data is authoritative; REST is only accepted if
  // no WebSocket update has arrived recently, so a slightly-stale REST
  // response can't overwrite a fresher WebSocket one.
  DateTime _lastWsUpdate = DateTime.fromMillisecondsSinceEpoch(0);
  static const _wsFreshnessWindow = Duration(seconds: 3);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _connectWebSocket();
        _loadFallback();
        // Always poll REST every 5s — ensures updates even when WebSocket
        // is blocked (common on web) or server uses InMemoryChannelLayer.
        _fallbackTimer = Timer.periodic(
            const Duration(seconds: 5), (_) => _loadFallback());
      }
    });
  }

  @override
  void dispose() {
    _wsSubscription?.cancel();
    _fallbackTimer?.cancel();
    webSocketService.disconnectAll();
    _mapController.dispose();
    super.dispose();
  }

  void _connectWebSocket() {
    webSocketService.connectLiveMap();
    _wsSubscription = webSocketService.liveMapStream.listen(
      (data) {
        if (mounted) {
          _lastWsUpdate = DateTime.now();
          setState(() {
            _locations = data;
            _loading = false;
          });
        }
      },
      onError: (e) {
        // Fix (Issue 8c-style): log instead of silently swallowing.
        debugPrint('Live map WebSocket error: $e');
        if (mounted) setState(() => _loading = false);
      },
    );
  }

  Future<void> _loadFallback() async {
    // Fix (Issue 5a): if a WebSocket update landed within the freshness
    // window, skip this REST result — it's likely stale relative to WS.
    if (DateTime.now().difference(_lastWsUpdate) < _wsFreshnessWindow) {
      return;
    }
    try {
      final data = await _locationService.getLiveLocations();
      if (mounted) {
        setState(() {
          _locations = data;
          _loading = false;
        });
      }
    } catch (e) {
      // Fix (Issue 8c): was `catch (_) {}` — silently hid network/auth/parse
      // errors (e.g. expired token → 401) leaving user on stale data with
      // zero feedback. Now at least logged so it's diagnosable.
      debugPrint('Live locations fallback failed: $e');
      if (mounted && _loading) {
        setState(() => _loading = false);
      }
    }
  }

  // Fix (Issue 4b): was defined inside build(), re-created on every rebuild.
  // Moved to instance method so it's only allocated once.
  double _parseSafe(dynamic v) {
    if (v is num) return v.toDouble();
    if (v == null) return double.nan;
    final s = '$v'.trim();
    if (s.isEmpty || s == 'null') return double.nan;
    return double.tryParse(s) ?? double.nan;
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Scaffold(
        appBar: AppBar(title: const Text('Live Map')),
        body: const Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            CircularProgressIndicator(),
            SizedBox(height: 12),
            Text('Loading live locations…',
                style: TextStyle(color: AppColors.textSecondary)),
          ]),
        ),
      );
    }

    final validLocations = _locations.where((l) {
      final lat = _parseSafe(l['latitude']);
      final lng = _parseSafe(l['longitude']);
      return lat.isFinite && lng.isFinite && (lat != 0 || lng != 0);
    }).toList();

    if (validLocations.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('Live Map')),
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 80,
              height: 80,
              decoration: const BoxDecoration(
                  color: AppColors.grayLight, shape: BoxShape.circle),
              child: const Icon(Icons.location_off,
                  size: 40, color: AppColors.grayMedium),
            ),
            const SizedBox(height: 16),
            const Text('No Staff Activity',
                style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: AppColors.text)),
            const SizedBox(height: 6),
            const Text('No staff location activity recorded yet',
                style: TextStyle(
                    fontSize: 14, color: AppColors.textSecondary)),
            const SizedBox(height: 20),
            ElevatedButton.icon(
              onPressed: () {
                setState(() => _loading = true);
                _loadFallback();
              },
              icon: const Icon(Icons.refresh, color: Colors.white),
              label: const Text('Refresh',
                  style: TextStyle(
                      fontWeight: FontWeight.w700, color: Colors.white)),
              style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10))),
            ),
          ]),
        ),
      );
    }

    final validActiveCount =
        validLocations.where((s) => s['is_active'] != false).length;

    final markers = validLocations.map((l) {
      final lat = _parseSafe(l['latitude']);
      final lng = _parseSafe(l['longitude']);
      final isActive = l['is_active'] != false;
      final activity = l['activity_type'] as String? ?? 'idle';

      Color pinColor = const Color(0xFFEA4335); // Out
      IconData pinIcon = Icons.person;
      if (isActive) {
        if (activity == 'walk') {
          pinColor = const Color(0xFF059669); // Green
          pinIcon = Icons.directions_walk;
        } else if (activity == 'drive') {
          pinColor = const Color(0xFF2563EB); // Blue
          pinIcon = Icons.directions_car;
        } else {
          pinColor = const Color(0xFF4285F4); // Default Blue
          pinIcon = Icons.person; // Idle
        }
      }

      return Marker(
        point: LatLng(lat, lng),
        width: 36,
        height: 36,
        child: GestureDetector(
          onTap: () => _showStaffInfo(l as Map<String, dynamic>),
          child: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: pinColor,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 3),
              boxShadow: [
                BoxShadow(
                    color: Colors.black.withValues(alpha: 0.3),
                    blurRadius: 8)
              ],
            ),
            child: Center(
              child: isActive
                  ? Icon(pinIcon, color: Colors.white, size: 18)
                  : const Text('OUT',
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: 9,
                          fontWeight: FontWeight.w800)),
            ),
          ),
        ),
      );
    }).toList();

    // Calculate center and bounds across all active and punched-out pins
    final points = validLocations
        .map((l) => LatLng(_parseSafe(l['latitude']), _parseSafe(l['longitude'])))
        .toList();
    final centerLat =
        points.fold<double>(0, (sum, p) => sum + p.latitude) / points.length;
    final centerLng =
        points.fold<double>(0, (sum, p) => sum + p.longitude) / points.length;
    final bounds = points.length > 1 ? LatLngBounds.fromPoints(points) : null;
    final hasSpreadBounds = bounds != null &&
        (bounds.south != bounds.north || bounds.west != bounds.east);

    return Scaffold(
      body: Column(children: [
        // ── Top Bar ──
        Container(
          padding: EdgeInsets.fromLTRB(
              16, MediaQuery.of(context).padding.top + 8, 16, 8),
          color: Colors.white,
          child: Row(children: [
            IconButton(
              icon: const Icon(Icons.arrow_back),
              onPressed: () => context.pop(),
            ),
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                  color: validActiveCount > 0
                      ? AppColors.success
                      : const Color(0xFFEA4335),
                  shape: BoxShape.circle),
            ),
            const SizedBox(width: 8),
            Text(
                validActiveCount > 0
                    ? 'Live Tracking'
                    : 'Last Out Locations',
                style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: AppColors.text)),
            const Spacer(),
            Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: 12, vertical: 4),
              decoration: BoxDecoration(
                  color: validActiveCount > 0
                      ? AppColors.primaryLight
                      : const Color(0xFFFEE2E2),
                  borderRadius: BorderRadius.circular(10)),
              child: Text(
                  validActiveCount > 0
                      ? '$validActiveCount Active / ${validLocations.length} Total'
                      : '0 Active / ${validLocations.length} Out',
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: validActiveCount > 0
                          ? AppColors.primary
                          : const Color(0xFFB91C1C))),
            ),
          ]),
        ),

        // ── Legend ──
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          color: Colors.white,
          child: Row(children: [
            Container(
              width: 10,
              height: 10,
              decoration: const BoxDecoration(
                  color: Color(0xFF2563EB), shape: BoxShape.circle),
            ),
            const SizedBox(width: 5),
            const Text('Active',
                style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textSecondary)),
            const SizedBox(width: 16),
            Container(
              width: 10,
              height: 10,
              decoration: const BoxDecoration(
                  color: Color(0xFFEA4335), shape: BoxShape.circle),
            ),
            const SizedBox(width: 5),
            const Text('Punched Out',
                style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textSecondary)),
            const Spacer(),
            GestureDetector(
              onTap: _loadFallback,
              child: Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                    color: AppColors.primaryLight,
                    borderRadius: BorderRadius.circular(12)),
                child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.refresh,
                          size: 14, color: AppColors.primary),
                      SizedBox(width: 4),
                      Text('Refresh',
                          style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: AppColors.primary)),
                    ]),
              ),
            ),
          ]),
        ),
        const Divider(height: 1),

        // ── Staff Strip ──
        Container(
          padding: const EdgeInsets.symmetric(
              horizontal: 12, vertical: 8),
          color: Colors.white,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: validLocations.map((s) {
                final isActive = s['is_active'] != false;
                final battery = s['battery_level'];
                final visits = s['visits_today'] ?? 0;
                return GestureDetector(
                  onTap: () {
                    final lat = _parseSafe(s['latitude']);
                    final lng = _parseSafe(s['longitude']);
                    if (lat.isFinite && lng.isFinite) {
                      _mapController.move(LatLng(lat, lng), 15);
                    }
                  },
                  child: Container(
                    margin: const EdgeInsets.only(right: 8),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: isActive
                          ? AppColors.primaryLight
                          : AppColors.grayLight,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                          color: isActive
                              ? AppColors.primary
                              : AppColors.border),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.person_outline,
                            size: 18,
                            color: isActive
                                ? AppColors.primary
                                : AppColors.grayMedium),
                        const SizedBox(width: 4),
                        Text(
                          (s['staff_name'] as String? ?? 'Staff')
                              .split(' ')
                              .first,
                          style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: isActive
                                  ? AppColors.text
                                  : AppColors.textSecondary),
                        ),
                        if (battery != null) ...[
                          const SizedBox(width: 4),
                          Icon(
                            (battery as num) > 75
                                ? Icons.battery_full
                                : (battery > 25
                                    ? Icons.battery_3_bar
                                    : Icons.battery_1_bar),
                            size: 14,
                            color: battery > 50
                                ? const Color(0xFF10B981)
                                : battery > 25
                                    ? const Color(0xFFF59E0B)
                                    : const Color(0xFFEF4444),
                          ),
                          Text('$battery%',
                              style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: battery > 50
                                      ? const Color(0xFF10B981)
                                      : battery > 25
                                          ? const Color(0xFFF59E0B)
                                          : const Color(0xFFEF4444))),
                        ],
                        const SizedBox(width: 4),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 5, vertical: 1),
                          decoration: BoxDecoration(
                              color: isActive
                                  ? AppColors.primary
                                  : AppColors.border,
                              borderRadius: BorderRadius.circular(8)),
                          child: Text('$visits',
                              style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  color: isActive
                                      ? Colors.white
                                      : AppColors.textSecondary)),
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ),
        const Divider(height: 1),

        // ── Map ──
        Expanded(
          child: FlutterMap(
            mapController: _mapController,
            options: MapOptions(
              initialCameraFit: hasSpreadBounds
                  ? CameraFit.bounds(
                      bounds: bounds,
                      padding: const EdgeInsets.all(56),
                      maxZoom: 15,
                    )
                  : null,
              initialCenter: LatLng(centerLat, centerLng),
              initialZoom: 14,
            ),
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
              MarkerLayer(markers: markers),
            ],
          ),
        ),
      ]),
    );
  }

  void _showStaffInfo(Map<String, dynamic> loc) {
    final isActive = loc['is_active'] != false;
    final battery = loc['battery_level'];
    final visits = loc['visits_today'] ?? 0;
    final device =
        '${loc['device_brand'] ?? ''} ${loc['device_model'] ?? ''}'.trim();
    final ts = loc['timestamp'] as String?;

    // Format ISO timestamp into local HH:mm (with date if from a previous day)
    String? formattedTs;
    if (ts != null) {
      final dt = DateTime.tryParse(ts)?.toLocal();
      if (dt != null) {
        final now = DateTime.now();
        final isSameDay = dt.year == now.year &&
            dt.month == now.month &&
            dt.day == now.day;
        formattedTs = isSameDay
            ? DateFormat('HH:mm').format(dt)
            : DateFormat('dd MMM, HH:mm').format(dt);
      } else {
        formattedTs = ts;
      }
    }

    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: isActive
                    ? const Color(0xFFDBEAFE)
                    : const Color(0xFFFEE2E2),
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.person,
                  color: isActive
                      ? AppColors.primary
                      : AppColors.danger),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(loc['staff_name'] as String? ?? 'Staff',
                        style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 16)),
                    Row(children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                            color: isActive
                                ? AppColors.success
                                : AppColors.danger,
                            shape: BoxShape.circle),
                      ),
                      const SizedBox(width: 4),
                      Text(isActive ? 'Active' : 'Punched Out',
                          style: TextStyle(
                              fontSize: 12,
                              color: isActive
                                  ? AppColors.success
                                  : AppColors.danger)),
                    ]),
                  ]),
            ),
          ]),
          const SizedBox(height: 16),
          if (device.isNotEmpty)
            _infoRow(Icons.phone_android, device),
          if (battery != null)
            _infoRow(
                Icons.battery_std,
                '$battery%',
                (battery as num) > 50
                    ? AppColors.success
                    : (battery > 25
                        ? AppColors.warning
                        : AppColors.danger)),
          _infoRow(Icons.check_circle, '$visits visits today',
              AppColors.success),
          if (formattedTs != null)
            _infoRow(
                Icons.access_time,
                isActive
                    ? 'Last update: $formattedTs'
                    : 'Punched out: $formattedTs',
                AppColors.textSecondary),
        ]),
      ),
    );
  }

  Widget _infoRow(IconData icon, String text, [Color? color]) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          Icon(icon,
              size: 16,
              color: color ?? AppColors.textSecondary),
          const SizedBox(width: 8),
          Text(text,
              style: TextStyle(
                  fontSize: 13,
                  color: color ?? AppColors.text)),
        ]),
      );
}