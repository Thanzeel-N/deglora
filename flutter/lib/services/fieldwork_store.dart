import 'dart:convert';
import 'dart:math';
import '../core/constants/app_constants.dart';
import '../core/storage/secure_storage.dart';
import 'work_storage_contract.dart';
import 'work_storage_web.dart' if (dart.library.io) 'work_storage_io.dart';

class FieldworkStore {
  static WorkStorage storage = createWorkStorage();
  static String newId() {
    final random = Random.secure();
    return List.generate(
            16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'))
        .join();
  }

  static Future<int?> ownerId() async {
    final raw = await SecureStorageService.read(AppConstants.userKey);
    if (raw == null) return null;
    return (jsonDecode(raw) as Map)['id'] as int?;
  }

  static Future<int> requireOwner() async {
    final owner = await ownerId();
    if (owner == null) throw StateError('Sign in before saving field work.');
    return owner;
  }

  static Future<Map<String, dynamic>?> session(int owner) =>
      storage.get(owner, 'session', 'active');
  static Future<void> saveSession(int owner, Map<String, dynamic> data) =>
      storage.put(owner, 'session', 'active', data);

  /// Business day is India time, independent of the phone's timezone.
  static DateTime midnightFor(Map<String, dynamic> data) {
    const offset = Duration(hours: 5, minutes: 30);
    final start =
        DateTime.parse(data['punch_in_time'] as String).toUtc().add(offset);
    final day =
        data['date'] == null ? start : DateTime.parse(data['date'] as String);
    return DateTime.utc(day.year, day.month, day.day + 1).subtract(offset);
  }

  static bool sessionExpired(Map<String, dynamic> data, {DateTime? now}) =>
      !(now ?? DateTime.now()).toUtc().isBefore(midnightFor(data));

  static Future<Map<String, dynamic>> requireActiveSession(int owner) async {
    final data = await session(owner);
    if (data == null || data['punch_out_time'] != null) {
      throw StateError('Punch in while online before recording field work.');
    }
    if (sessionExpired(data)) {
      throw StateError(
          'Your shift ended automatically at 12:00 AM. Punch in online to start today’s work.');
    }
    return data;
  }
}
