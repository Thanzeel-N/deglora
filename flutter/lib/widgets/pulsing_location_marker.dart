import 'package:flutter/material.dart';

/// Highlights the selected timeline location without hiding route context.
class PulsingLocationMarker extends StatefulWidget {
  final Color color;
  final String label;
  const PulsingLocationMarker({super.key, required this.color, required this.label});

  @override
  State<PulsingLocationMarker> createState() => _PulsingLocationMarkerState();
}

class _PulsingLocationMarkerState extends State<PulsingLocationMarker>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1200));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _pulse.stop();
      _pulse.value = 0;
    } else {
      _pulse.repeat();
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Tooltip(
    message: widget.label,
    child: Semantics(label: widget.label, child: AnimatedBuilder(
      animation: _pulse,
      builder: (context, child) => Stack(alignment: Alignment.center, children: [
        Container(
          width: 28 + 36 * _pulse.value,
          height: 28 + 36 * _pulse.value,
          decoration: BoxDecoration(shape: BoxShape.circle,
            color: widget.color.withValues(alpha: .3 * (1 - _pulse.value)),
            border: Border.all(color: widget.color.withValues(alpha: 1 - _pulse.value), width: 2)),
        ),
        child!,
      ]),
      child: Container(width: 30, height: 30,
        decoration: BoxDecoration(shape: BoxShape.circle, color: widget.color,
          border: Border.all(color: Colors.white, width: 3),
          boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 4)]),
        child: const Icon(Icons.location_on, color: Colors.white, size: 20)),
    )),
  );
}
