import 'package:fieldwork_app/core/config/app_config.dart';
import 'dart:async';
import 'dart:ui';
import '../core/network/api_client.dart';
import 'fieldwork_store.dart';
import 'location_queue.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'package:geolocator/geolocator.dart';
import 'package:battery_plus/battery_plus.dart';
import 'package:permission_handler/permission_handler.dart';

bool _capturing = false;

// ─── Background isolate entry point ──────────────────────────────────────────

@pragma('vm:entry-point')
void onBackgroundStart(ServiceInstance service) async {
  DartPluginRegistrant.ensureInitialized();
  // On Android, call setAsForegroundService immediately (awaited) so Android 12+
  // doesn't throw ForegroundServiceDidNotStartInTimeException.
  if (service is AndroidServiceInstance) {
    await service.setAsForegroundService();
    await service.setForegroundNotificationInfo(
      title: AppConfig.appName,
      content: 'Location tracking active',
    );
  }

  // Stop command from main isolate
  Timer? trackingTimer;
  service.on('stopService').listen((_) {
    trackingTimer?.cancel();
    service.stopSelf();
  });

  // Track every 15 seconds for smoother live movement
  trackingTimer = Timer.periodic(const Duration(seconds: 15), (_) async {
    if (!await _trackAndPost()) {
      trackingTimer?.cancel();
      await service.stopSelf();
    }
  });

  // Post immediately on start
  if (!await _trackAndPost()) {
    trackingTimer.cancel();
    await service.stopSelf();
  }
}

Future<bool> _trackAndPost() async {
  if (_capturing) return true;
  _capturing = true;
  try {
    final owner = await FieldworkStore.ownerId();
    if (owner == null) return false;
    final session = await FieldworkStore.session(owner);
    if (session == null ||
        session['punch_out_time'] != null ||
        FieldworkStore.sessionExpired(session)) {
      return false;
    }
    if ((await FieldworkStore.storage.list(owner, 'punchout'))
        .any((p) => p['punch_session'] == session['id'])) {
      return false;
    }
    final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 12)));
    int? battery;
    try {
      battery = await Battery().batteryLevel;
    } catch (_) {}
    await LocationQueue.instance.capture(
        owner: owner,
        sessionId: session['id'] as int,
        latitude: pos.latitude,
        longitude: pos.longitude,
        capturedAt: pos.timestamp,
        accuracy: pos.accuracy,
        speed: pos.speed,
        battery: battery);
    await ApiClient.init();
    unawaited(LocationQueue.instance.sync().catchError((_) {}));
  } catch (e) {
    debugPrint('Location capture pending: $e');
  } finally {
    _capturing = false;
  }
  return true;
}

@pragma('vm:entry-point')
Future<bool> onIosBackground(ServiceInstance service) async {
  DartPluginRegistrant.ensureInitialized();
  await _trackAndPost();
  return true;
}

// ─── Public API ───────────────────────────────────────────────────────────────

class BackgroundTrackingService {
  static final _service = FlutterBackgroundService();

  /// Call once at app start (main.dart).
  static Future<void> initialize() async {
    if (kIsWeb) return; // No background service on web

    // Pre-create the notification channel so Android's startForeground()
    // doesn't throw CannotPostForegroundServiceNotificationException.
    const channel = AndroidNotificationChannel(
      'fieldwork_location',
      '${AppConfig.appName} Location',
      description: 'Background location tracking for ${AppConfig.appName}',
      importance: Importance.low,
      playSound: false,
    );
    await FlutterLocalNotificationsPlugin()
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(channel);

    await _service.configure(
      androidConfiguration: AndroidConfiguration(
        onStart: onBackgroundStart,
        autoStart: false,
        isForegroundMode: true,
        notificationChannelId: 'fieldwork_location',
        initialNotificationTitle: AppConfig.appName,
        initialNotificationContent: 'Location tracking active',
        foregroundServiceNotificationId: 8899,
      ),
      iosConfiguration: IosConfiguration(
        autoStart: false,
        onForeground: onBackgroundStart,
        onBackground: onIosBackground,
      ),
    );
  }

  /// Start background location tracking (call on punch-in).
  static Future<void> start() async {
    if (kIsWeb) return;

    // Request fine location first (required before asking for background)
    var status = await Permission.locationWhenInUse.request();
    if (status.isDenied || status.isPermanentlyDenied)
      throw StateError('Location permission required');

    // Request "Allow all the time" (background) location on Android
    final bgStatus = await Permission.locationAlways.request();
    if (bgStatus.isPermanentlyDenied) {
      // User denied permanently — open settings so they can enable it
      await openAppSettings();
      return;
    }

    await _service.startService();
  }

  /// Stop background location tracking (call on punch-out).
  static Future<void> stop() async {
    if (kIsWeb) return;
    _service.invoke('stopService');
  }

  static Future<bool> get isRunning async {
    if (kIsWeb) return false;
    return _service.isRunning();
  }
}
