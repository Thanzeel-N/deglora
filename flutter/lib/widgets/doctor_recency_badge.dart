import 'package:flutter/material.dart';

class DoctorRecencyBadge extends StatelessWidget {
  final int? days;
  final bool overdue, active;
  const DoctorRecencyBadge(
      {super.key,
      required this.days,
      required this.overdue,
      this.active = true});

  @override
  Widget build(BuildContext context) {
    final label = !active
        ? 'Deactivated'
        : days == null
            ? 'Not visited yet'
            : days == 0
                ? 'Visited today'
                : '${overdue ? 'Due ·' : 'Visited'} $days ${days == 1 ? 'day' : 'days'}${overdue ? '' : ' ago'}';
    final color =
        !active || overdue ? const Color(0xFF92400E) : const Color(0xFF166534);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
          color: !active || overdue
              ? const Color(0xFFFEF3C7)
              : const Color(0xFFDCFCE7),
          borderRadius: BorderRadius.circular(8)),
      child: Text(label,
          style: TextStyle(
              fontSize: 12, fontWeight: FontWeight.w600, color: color)),
    );
  }
}
