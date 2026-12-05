import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'web_store.dart' if (dart.library.html) 'web_store_web.dart';

/// Wraps [FlutterSecureStorage] with simple typed helpers.
/// On web, uses window.localStorage directly (avoids Web Crypto OperationError).
/// On Android/iOS, uses encrypted secure storage.
class SecureStorageService {
  SecureStorageService._();

  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(
      // Set to false for better stability during Hot Restart and re-installs.
      // Uses the standard Keystore mechanism instead, which doesn't deadlock.
      encryptedSharedPreferences: false,
    ),
  );

  static Future<void> write(String key, String value) async {
    if (kIsWeb) {
      webWrite(key, value);
      return;
    }
    try {
      await _storage.write(key: key, value: value);
    } catch (_) {}
  }

  static Future<String?> read(String key) async {
    if (kIsWeb) return webRead(key);
    try {
      return await _storage.read(key: key);
    } catch (_) {
      return null;
    }
  }

  static Future<void> delete(String key) async {
    if (kIsWeb) {
      webDelete(key);
      return;
    }
    try {
      await _storage.delete(key: key);
    } catch (_) {}
  }

  static Future<void> deleteAll() async {
    if (kIsWeb) {
      webClear();
      return;
    }
    try {
      await _storage.deleteAll();
    } catch (_) {}
  }

  static Future<void> deleteMultiple(List<String> keys) async {
    await Future.wait(keys.map((k) => delete(k)));
  }
}
