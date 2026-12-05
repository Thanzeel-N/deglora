import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/connectivity_provider.dart';
import '../providers/punch_provider.dart';

/// Wraps any widget with an offline banner at the top when there is no connection.
/// Usage: wrap your Scaffold body or Column with OfflineBanner(child: ...)
class OfflineBanner extends ConsumerWidget {
  final Widget child;
  const OfflineBanner({super.key, required this.child});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isOnline = ref.watch(isOnlineProvider);
    final punch = ref.watch(punchProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (punch.pendingSyncCount > 0 || punch.syncMessage != null)
          Container(
              color: const Color(0xFFFEF3C7),
              child: SafeArea(
                  bottom: false,
                  child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Text(
                          punch.syncMessage ??
                              '${punch.pendingSyncCount} saved items waiting to upload.',
                          style: const TextStyle(fontSize: 12))))),
        AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          height: isOnline ? 0 : 34,
          color: const Color(0xFFDC2626),
          child: isOnline
              ? const SizedBox.shrink()
              : const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.wifi_off, color: Colors.white, size: 14),
                    SizedBox(width: 8),
                    Text(
                      'You are offline — visits will be saved as drafts',
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
        ),
        Expanded(child: child),
      ],
    );
  }
}

/// Small badge showing pending offline draft count.
/// Shows nothing when count is 0.
class OfflineDraftBadge extends ConsumerWidget {
  final int count;
  final VoidCallback? onTap;
  const OfflineDraftBadge({super.key, required this.count, this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (count == 0) return const SizedBox.shrink();
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        margin: const EdgeInsets.only(bottom: 8),
        decoration: BoxDecoration(
          color: const Color(0xFFFEF3C7),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0xFFF59E0B)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_upload_outlined,
                size: 16, color: Color(0xFFD97706)),
            const SizedBox(width: 6),
            Text(
              '$count pending visit${count > 1 ? 's' : ''} will sync when online',
              style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFFD97706)),
            ),
          ],
        ),
      ),
    );
  }
}
