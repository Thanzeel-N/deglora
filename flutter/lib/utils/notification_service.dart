import 'package:fieldwork_app/core/config/app_config.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

class NotificationService {
  NotificationService._();

  static final _plugin = FlutterLocalNotificationsPlugin();
  static const _punchOutReminderId = 1001;
  static const _punchedInOngoingId = 1002;
  static const _backgroundWarningId = 1003;
  static const _weeklySampleRequisitionId = 1004;

  static Future<void> initialize() async {
    if (kIsWeb) return;
    tz.initializeTimeZones();
    const android = AndroidInitializationSettings('@mipmap/ic_launcher');
    const ios = DarwinInitializationSettings();
    await _plugin.initialize(
      const InitializationSettings(android: android, iOS: ios),
    );
    // Request notification permission (Android 13+)
    await _plugin
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.requestNotificationsPermission();
  }

  // ── Ongoing "you are punched in" notification ──────────────────────────

  /// Show a persistent notification visible even after the app is closed.
  /// Call this after a successful punch-in.
  static Future<void> showPunchedInNotification() async {
    if (kIsWeb) return;
    await _plugin.show(
      _punchedInOngoingId,
      '🟢 You are Punched In (${AppConfig.appName})',
      'Active work session in progress. Tap to open app — clears automatically when you Punch Out.',
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'punch_ongoing_channel',
          'Punch Status',
          channelDescription: 'Shows your active punch-in status',
          importance: Importance.high,
          priority: Priority.high,
          ongoing: true,
          autoCancel: false,
          showWhen: true,
        ),
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: false,
        ),
      ),
    );
  }

  /// Cancel the persistent punch-in notification. Call after punch-out.
  static Future<void> clearPunchedInNotification() async {
    if (kIsWeb) return;
    await _plugin.cancel(_punchedInOngoingId);
    await _plugin.cancel(_backgroundWarningId);
  }

  // ── Background / app-kill warning ─────────────────────────────────────

  /// Fire this immediately when the app goes to background while punched in.
  /// It fires after a 5-minute delay so it doesn't bother users who just
  /// briefly switch apps, but warns if they forgot to punch out.
  static Future<void> scheduleBackgroundPunchOutWarning() async {
    if (kIsWeb) return;
    await _plugin.zonedSchedule(
      _backgroundWarningId,
      '⚠️ Still Punched In!',
      'You left the app without punching out. Open ${AppConfig.appName} to punch out.',
      tz.TZDateTime.now(tz.local).add(const Duration(minutes: 5)),
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'punch_warning_channel',
          'Punch Out Warning',
          channelDescription: 'Warns if you leave the app without punching out',
          importance: Importance.high,
          priority: Priority.high,
          autoCancel: false,
        ),
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
        ),
      ),
      androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
      uiLocalNotificationDateInterpretation:
          UILocalNotificationDateInterpretation.absoluteTime,
    );
  }

  /// Cancel the background warning (call when app returns to foreground).
  static Future<void> cancelBackgroundPunchOutWarning() async {
    if (kIsWeb) return;
    await _plugin.cancel(_backgroundWarningId);
  }

  // ── Scheduled 8-hour reminder ──────────────────────────────────────────

  static Future<void> schedulePunchOutReminder() async {
    if (kIsWeb) return;
    await _plugin.zonedSchedule(
      _punchOutReminderId,
      'Punch Out Reminder',
      'You have been punched in for 8 hours. Remember to punch out.',
      tz.TZDateTime.now(tz.local).add(const Duration(hours: 8)),
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'punch_channel',
          'Punch Reminders',
          importance: Importance.high,
          priority: Priority.high,
        ),
        iOS: DarwinNotificationDetails(),
      ),
      androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
      uiLocalNotificationDateInterpretation:
          UILocalNotificationDateInterpretation.absoluteTime,
    );
  }

  static Future<void> cancelPunchOutReminder() async {
    if (kIsWeb) return;
    await _plugin.cancel(_punchOutReminderId);
  }

  // ── Weekly Sample Requisition Review Notification ────────────────────────
  static Future<void> showWeeklySampleRequisitionNotification(String content) async {
    if (kIsWeb) return;
    await _plugin.show(
      _weeklySampleRequisitionId,
      '📦 Weekly Sample Requisition Ready',
      content,
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'sample_requisition_channel',
          'Sample Requisitions',
          channelDescription: 'Reminds staff to review and submit weekly sample requests',
          importance: Importance.high,
          priority: Priority.high,
          styleInformation: BigTextStyleInformation(''),
        ),
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
        ),
      ),
    );
  }

  static Future<void> clearWeeklySampleRequisitionNotification() async {
    if (kIsWeb) return;
    await _plugin.cancel(_weeklySampleRequisitionId);
  }
}
