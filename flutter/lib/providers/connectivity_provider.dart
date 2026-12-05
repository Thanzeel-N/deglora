import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Provides a live stream of whether the device is connected to the internet.
final connectivityProvider = StreamProvider<bool>((ref) {
  final connectivity = Connectivity();

  // Map the connectivity result list to a bool
  bool isOnline(List<ConnectivityResult> results) {
    return results.any((r) =>
        r == ConnectivityResult.mobile ||
        r == ConnectivityResult.wifi ||
        r == ConnectivityResult.ethernet);
  }

  return connectivity.onConnectivityChanged
      .map((results) => isOnline(results));
});

/// Simple bool provider — true = online, false = offline.
/// Starts by assuming online and updates when connectivity changes.
final isOnlineProvider = Provider<bool>((ref) {
  final result = ref.watch(connectivityProvider);
  return result.when(
    data: (v) => v,
    loading: () => true,
    error: (_, __) => true,
  );
});
