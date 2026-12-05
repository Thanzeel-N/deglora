import 'package:flutter/material.dart';

class DoctorStatusSelection {
  final List<int> staffIds;
  final bool isActive;
  const DoctorStatusSelection(this.staffIds, this.isActive);
}

Future<DoctorStatusSelection?> selectDoctorStatus(
  BuildContext context, {
  required String doctorName,
  required List<Map<String, dynamic>> options,
  required bool activate,
}) {
  final selected = <int>{};
  var active = activate;
  return showDialog<DoctorStatusSelection>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, update) {
        final verb = active ? 'Reactivate' : 'Deactivate';
        return AlertDialog(
          scrollable: true,
          title: Text('Update Dr. $doctorName'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Choose whose doctor list to update. Past visits and sample history are kept.',
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<bool>(
                  initialValue: active,
                  decoration: const InputDecoration(labelText: 'Action'),
                  items: const [
                    DropdownMenuItem(value: false, child: Text('Deactivate')),
                    DropdownMenuItem(value: true, child: Text('Reactivate')),
                  ],
                  onChanged: (value) => update(() => active = value!),
                ),
                CheckboxListTile(
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('Select all'),
                  value:
                      selected.length == options.length && options.isNotEmpty,
                  onChanged: (value) => update(() {
                    selected.clear();
                    if (value == true)
                      selected.addAll(options.map((o) => o['id'] as int));
                  }),
                ),
                for (final option in options)
                  CheckboxListTile(
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(option['name'] as String),
                    subtitle: Text(
                      '${option['is_original'] == true ? 'Original staff' : 'Handover recipient'} - ${option['is_active'] == true ? 'Active' : 'Inactive'}',
                    ),
                    value: selected.contains(option['id']),
                    onChanged: (value) => update(() {
                      if (value == true) {
                        selected.add(option['id'] as int);
                      } else {
                        selected.remove(option['id']);
                      }
                    }),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: active
                  ? null
                  : FilledButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.error,
                      foregroundColor: Theme.of(context).colorScheme.onError,
                    ),
              onPressed: selected.isEmpty
                  ? null
                  : () => Navigator.pop(
                      dialogContext,
                      DoctorStatusSelection(selected.toList(), active),
                    ),
              child: Text('$verb selected (${selected.length})'),
            ),
          ],
        );
      },
    ),
  );
}
