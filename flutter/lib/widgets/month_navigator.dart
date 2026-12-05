import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

/// Direct month/year selection, with shortcuts for adjacent and current months.
class MonthNavigator extends StatelessWidget {
  final int month;
  final int year;
  final ValueChanged<DateTime> onChanged;
  final bool enabled;

  const MonthNavigator({
    super.key,
    required this.month,
    required this.year,
    required this.onChanged,
    this.enabled = true,
  });

  Future<void> _pick(BuildContext context) async {
    var pickedMonth = month;
    var pickedYear = year;
    final now = DateTime.now();
    final firstYear = year < now.year - 20 ? year : now.year - 20;
    final lastYear = year > now.year + 5 ? year : now.year + 5;
    final picked = await showDialog<DateTime>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: const Text('Choose month'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<int>(
                isExpanded: true,
                initialValue: pickedYear,
                decoration: const InputDecoration(labelText: 'Year'),
                items: [
                  for (var y = lastYear; y >= firstYear; y--)
                    DropdownMenuItem(value: y, child: Text('$y')),
                ],
                onChanged: (value) => setLocal(() => pickedYear = value!),
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<int>(
                isExpanded: true,
                initialValue: pickedMonth,
                decoration: const InputDecoration(labelText: 'Month'),
                items: [
                  for (var m = 1; m <= 12; m++)
                    DropdownMenuItem(
                      value: m,
                      child: Text(DateFormat.MMMM().format(DateTime(2000, m))),
                    ),
                ],
                onChanged: (value) => setLocal(() => pickedMonth = value!),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.pop(context, DateTime(pickedYear, pickedMonth)),
              child: const Text('Apply'),
            ),
          ],
        ),
      ),
    );
    if (picked != null) onChanged(picked);
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      child: Column(
        children: [
          Row(
            children: [
              IconButton(
                tooltip: 'Previous month',
                onPressed:
                    enabled ? () => onChanged(DateTime(year, month - 1)) : null,
                icon: const Icon(Icons.chevron_left),
              ),
              Expanded(
                child: TextButton.icon(
                  onPressed: enabled ? () => _pick(context) : null,
                  icon: const Icon(Icons.calendar_month),
                  label: Text(DateFormat.yMMMM().format(DateTime(year, month))),
                ),
              ),
              IconButton(
                tooltip: 'Next month',
                onPressed:
                    enabled ? () => onChanged(DateTime(year, month + 1)) : null,
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
          TextButton(
            onPressed: enabled ? () => onChanged(DateTime.now()) : null,
            child: const Text('This month'),
          ),
        ],
      ),
    );
  }
}
