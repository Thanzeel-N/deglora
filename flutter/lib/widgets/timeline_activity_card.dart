import 'package:flutter/material.dart';

import 'package:latlong2/latlong.dart';
import '../utils/helpers.dart';
import '../core/constants/app_colors.dart';

/// GPS-derived intervals shared by staff and supervisor timelines.
class TimelineActivityCard extends StatelessWidget {
  final Map<String, dynamic> entry;
  final bool isLast;
  final VoidCallback onLocate;
  const TimelineActivityCard({super.key, required this.entry, required this.onLocate, this.isLast = false});

  static bool supports(dynamic type) =>
      type == 'stop' || type == 'travel' || type == 'tracking_gap';

  LatLng? point(String prefix) {
    final lat = double.tryParse('${entry['${prefix}latitude']}');
    final lng = double.tryParse('${entry['${prefix}longitude']}');
    return lat == null || lng == null ? null : LatLng(lat, lng);
  }

  String get title {
    final minutes = ((entry['duration_seconds'] as num? ?? 0) / 60).toStringAsFixed(1);
    final name = entry['type'] == 'stop' ? 'Estimated stop / wait'
        : entry['type'] == 'travel' ? 'Recorded movement' : 'Tracking gap';
    return '$name · $minutes min';
  }

  String get period => '${formatTime(entry['time'] as String?)} – ${formatTime(entry['end_time'] as String?)}';

  @override
  Widget build(BuildContext context) {
    final hasLocation = point('') != null || point('end_') != null;
    final gap = entry['type'] == 'tracking_gap';
    final color = gap ? Colors.orange.shade800 : AppColors.primary;
    final icon = gap ? Icons.location_off_outlined
        : entry['type'] == 'stop' ? Icons.pause_circle_outline : Icons.directions_walk;
    final description = gap ? 'No reliable GPS recorded'
        : entry['type'] == 'stop' ? 'Estimated time near one location'
        : 'Movement between recorded locations';
    return IntrinsicHeight(child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Column(children: [
          Container(width: 36, height: 36,
            decoration: BoxDecoration(color: color.withValues(alpha: .15), shape: BoxShape.circle),
            child: Icon(icon, color: color, size: 18)),
          if (!isLast) Expanded(child: Container(width: 2, color: const Color(0xFFE5E7EB))),
        ]),
        const SizedBox(width: 12),
        Expanded(child: Container(
          margin: const EdgeInsets.only(bottom: 12),
          decoration: BoxDecoration(color: Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border(left: BorderSide(color: color, width: 3)),
            boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .04), blurRadius: 4)]),
          child: Material(color: Colors.transparent,
            child: InkWell(borderRadius: BorderRadius.circular(10),
              onTap: hasLocation ? onLocate : null,
              child: Padding(padding: const EdgeInsets.all(12),
                child: Row(children: [
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(period, style: TextStyle(fontSize: 11, color: color, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text(title, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.text)),
                    const SizedBox(height: 4),
                    Text(description, style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                    const SizedBox(height: 6),
                    Text(hasLocation ? 'View location on map' : 'Location unavailable',
                      style: TextStyle(fontSize: 12, color: hasLocation ? color : AppColors.textSecondary)),
                  ])),
                  if (hasLocation) ...[
                    const SizedBox(width: 8),
                    Icon(Icons.map_outlined, color: color, size: 20),
                  ],
                ]),
              ),
            ),
          ),
        )),
      ],
    ));
  }
}
