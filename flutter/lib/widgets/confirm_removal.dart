import 'package:flutter/material.dart';

final _openConfirmations = <BuildContext>{};

/// No change is authorized by cancellation, back, or dismissing the dialog.
Future<bool> confirmRemoval(
  BuildContext context, {
  required String title,
  required String message,
  String actionLabel = 'Remove',
}) async {
  if (!context.mounted || !_openConfirmations.add(context)) return false;
  void releaseConfirmation() => _openConfirmations.remove(context);
  try {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
              autofocus: true,
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel')),
          TextButton(
              style: TextButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  foregroundColor: Theme.of(dialogContext).colorScheme.error),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(actionLabel)),
        ],
      ),
    );
    return context.mounted && confirmed == true;
  } finally {
    releaseConfirmation();
  }
}
