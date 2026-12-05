import 'package:flutter/foundation.dart';
import 'package:device_info_plus/device_info_plus.dart';

bool isAndroidPlatform() {
  if (kIsWeb) return false;
  return defaultTargetPlatform == TargetPlatform.android;
}

bool isIOSPlatform() {
  if (kIsWeb) return false;
  return defaultTargetPlatform == TargetPlatform.iOS;
}

/// Returns true if running on an Android emulator or iOS simulator.
Future<bool> isEmulator() async {
  if (kIsWeb) return false;
  final info = DeviceInfoPlugin();
  if (isAndroidPlatform()) {
    final android = await info.androidInfo;
    return !android.isPhysicalDevice;
  }
  if (isIOSPlatform()) {
    final ios = await info.iosInfo;
    return !ios.isPhysicalDevice;
  }
  return false;
}
