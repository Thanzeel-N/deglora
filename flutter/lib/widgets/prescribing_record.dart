import 'package:flutter/material.dart';
import '../core/constants/app_colors.dart';

/// A compact product ledger entry with secondary attribution and clear actions.
class PrescribingRecord extends StatelessWidget {
  final Map<String, dynamic> record;
  final bool showDoctor;
  final VoidCallback? onEdit, onRemove;
  const PrescribingRecord({super.key, required this.record, this.showDoctor = false,
    this.onEdit, this.onRemove});

  @override
  Widget build(BuildContext context) {
    final active = record['is_active'] == true;
    final statusColor = active ? const Color(0xFF047857) : const Color(0xFF9A3412);
    final notes = (record['notes'] ?? '').toString().trim();
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border)),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(height: 3, color: active ? AppColors.primary : AppColors.gray),
        Padding(padding: const EdgeInsets.all(16), child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: AppColors.primaryLight, borderRadius: BorderRadius.circular(10)),
                child: const Icon(Icons.medication_outlined, size: 22, color: AppColors.primary)),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(record['product_name']?.toString() ?? 'Product',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.text)),
                const SizedBox(height: 6),
                Text(active ? 'Prescribing' : 'Stopped', style: TextStyle(
                  color: statusColor, fontWeight: FontWeight.w600, fontSize: 12)),
              ])),
            ]),
            if (showDoctor) ...[
              const SizedBox(height: 12),
              Text(record['doctor_name']?.toString() ?? 'Doctor', style: const TextStyle(fontWeight: FontWeight.w600)),
              if ((record['hospital_name'] ?? '').toString().isNotEmpty)
                Text(record['hospital_name'].toString(), style: const TextStyle(color: AppColors.textSecondary, fontSize: 12)),
            ],
            const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Divider(height: 1)),
            Wrap(spacing: 20, runSpacing: 10, children: [
              _meta('REPORTED ON', record['reported_on']?.toString() ?? '—'),
              _meta('RECORDED BY', record['staff_name']?.toString() ?? '—'),
            ]),
            if (notes.isNotEmpty) ...[
              const SizedBox(height: 14),
              Container(width: double.infinity, padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: AppColors.background, borderRadius: BorderRadius.circular(8)),
                child: Text(notes, style: const TextStyle(fontSize: 13, height: 1.4, color: AppColors.text))),
            ],
            if (onEdit != null || onRemove != null) ...[
              const SizedBox(height: 8),
              Wrap(spacing: 8, children: [
                if (onEdit != null) TextButton.icon(onPressed: onEdit,
                  icon: const Icon(Icons.edit_outlined, size: 18), label: const Text('Edit')),
                if (onRemove != null) Tooltip(message: 'Remove prescribed product', child: TextButton.icon(onPressed: onRemove,
                  style: TextButton.styleFrom(foregroundColor: AppColors.danger),
                  icon: const Icon(Icons.remove_circle_outline, size: 18), label: const Text('Remove'))),
              ]),
            ],
          ])),
      ]),
    );
  }

  Widget _meta(String label, String value) => Column(
    crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text(label, style: const TextStyle(fontSize: 10, letterSpacing: .6, color: AppColors.textSecondary, fontWeight: FontWeight.w600)),
      const SizedBox(height: 4),
      Text(value, style: const TextStyle(fontSize: 13, color: AppColors.text)),
    ]);
}
