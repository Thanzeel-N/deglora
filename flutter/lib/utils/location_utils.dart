import 'package:fieldwork_app/core/config/app_config.dart';
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:battery_plus/battery_plus.dart';
import 'package:dio/dio.dart';

class LocationUtils {
  LocationUtils._();

  static final _dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 5),
    receiveTimeout: const Duration(seconds: 5),
    headers: {'User-Agent': '${AppConfig.appName}/1.0 (flutter app)'},
  ));

  // LRU-style geocode cache — keyed by "lat,lng" rounded to 4dp
  static final Map<String, String> _cache = {};

  // Fix (Issue 2b): cap cache at 200 entries to prevent unbounded memory
  // growth over a long-running session with many distinct locations.
  static const _maxCacheSize = 200;

  // Fix (Issue 2a): Nominatim rate-limit queue — max 1 request/second.
  // Requests are enqueued and processed sequentially with a 1-second gap,
  // so we never exceed Nominatim's usage policy even if many timeline
  // entries trigger geocoding at once.
  static final List<Completer<String>> _queueCompleters = [];
  static final List<Future<String> Function()> _queueTasks = [];
  static bool _processing = false;

  /// Returns `{'latitude': double, 'longitude': double}` or null if unavailable.
  static Future<Map<String, dynamic>?> safeGetPosition() async {
    try {
      if (kIsWeb) {
        LocationPermission permission = await Geolocator.checkPermission();
        if (permission == LocationPermission.denied) {
          permission = await Geolocator.requestPermission();
          if (permission == LocationPermission.denied) return null;
        }
        if (permission == LocationPermission.deniedForever) return null;

        final pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.medium,
            timeLimit: Duration(seconds: 15),
          ),
        );
        return {'latitude': pos.latitude, 'longitude': pos.longitude};
      }

      bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        final last = await Geolocator.getLastKnownPosition();
        if (last != null) return {'latitude': last.latitude, 'longitude': last.longitude};
        return null;
      }

      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) {
          final last = await Geolocator.getLastKnownPosition();
          if (last != null) return {'latitude': last.latitude, 'longitude': last.longitude};
          return null;
        }
      }
      if (permission == LocationPermission.deniedForever) {
        final last = await Geolocator.getLastKnownPosition();
        if (last != null) return {'latitude': last.latitude, 'longitude': last.longitude};
        return null;
      }

      try {
        final pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.medium,
            timeLimit: Duration(seconds: 10),
          ),
        );
        return {'latitude': pos.latitude, 'longitude': pos.longitude};
      } catch (e) {
        debugPrint('getCurrentPosition timed out/failed, trying getLastKnownPosition: $e');
        final last = await Geolocator.getLastKnownPosition();
        if (last != null) {
          return {'latitude': last.latitude, 'longitude': last.longitude};
        }
        return null;
      }
    } catch (e) {
      debugPrint('LocationUtils.safeGetPosition failed: $e');
      try {
        final last = await Geolocator.getLastKnownPosition();
        if (last != null) {
          return {'latitude': last.latitude, 'longitude': last.longitude};
        }
      } catch (_) {}
      return null;
    }
  }

  /// Returns battery level as an integer (0–100), or null on failure/web.
  static Future<int?> getBatteryLevel() async {
    if (kIsWeb) return null;
    try {
      final battery = Battery();
      final level = await battery.batteryLevel;
      return level;
    } catch (e) {
      // Fix (Issue 8): log instead of silently swallowing.
      debugPrint('LocationUtils.getBatteryLevel failed: $e');
      return null;
    }
  }

  /// Reverse geocodes a lat/lng to a short human-readable place name.
  /// Uses Nominatim (OpenStreetMap). Falls back to coordinates on error.
  ///
  /// Fix (Issue 2a): requests are now enqueued and rate-limited at 1 req/sec
  /// to respect Nominatim's usage policy. Callers can fire many geocode
  /// requests concurrently; they will be serialised internally.
  static Future<String> reverseGeocode(double lat, double lng) async {
    final key =
        '${lat.toStringAsFixed(4)},${lng.toStringAsFixed(4)}';
    if (_cache.containsKey(key)) return _cache[key]!;

    final completer = Completer<String>();
    _queueCompleters.add(completer);
    _queueTasks.add(() => _doReverseGeocode(lat, lng, key));
    _processQueue();
    return completer.future;
  }

  /// Internal queue processor — runs tasks one-at-a-time with a 1-second
  /// gap between each to stay within Nominatim's rate limit.
  static Future<void> _processQueue() async {
    if (_processing) return;
    _processing = true;
    while (_queueTasks.isNotEmpty) {
      final task = _queueTasks.removeAt(0);
      final completer = _queueCompleters.removeAt(0);
      try {
        final result = await task();
        completer.complete(result);
      } catch (e) {
        // Fix (Issue 8 / 2c): log the error so it's diagnosable instead of
        // returning raw coordinates silently.
        debugPrint('LocationUtils.reverseGeocode queue error: $e');
        completer.complete('📍 unknown');
      }
      // Fix (Issue 2a): enforce the 1-second Nominatim rate limit between
      // successive HTTP requests.
      await Future.delayed(const Duration(seconds: 1));
    }
    _processing = false;
  }

  /// The actual Nominatim HTTP call, extracted from the old reverseGeocode
  /// so the public method can route through the rate-limiting queue.
  static Future<String> _doReverseGeocode(
      double lat, double lng, String key) async {
    // Cache may have been populated by an earlier queued request for the
    // same key while this one was waiting.
    if (_cache.containsKey(key)) return _cache[key]!;

    try {
      final resp = await _dio.get(
        'https://nominatim.openstreetmap.org/reverse',
        queryParameters: {
          'lat': lat,
          'lon': lng,
          'format': 'json',
          'zoom': 16,
          'addressdetails': 1,
        },
      );
      final data = resp.data as Map<String, dynamic>?;
      if (data != null) {
        final addr = data['address'] as Map<String, dynamic>?;
        String name = '';
        if (addr != null) {
          // Build a short label: road/area, city/town
          final road = addr['road'] as String? ??
              addr['pedestrian'] as String? ??
              addr['neighbourhood'] as String? ??
              addr['suburb'] as String? ??
              '';
          final city = addr['city'] as String? ??
              addr['town'] as String? ??
              addr['village'] as String? ??
              addr['county'] as String? ??
              '';
          if (road.isNotEmpty && city.isNotEmpty) {
            name = '$road, $city';
          } else if (road.isNotEmpty) {
            name = road;
          } else if (city.isNotEmpty) {
            name = city;
          } else {
            name = (data['display_name'] as String?)?.split(',').take(2).join(',').trim() ?? key;
          }
        } else {
          name = (data['display_name'] as String?)?.split(',').take(2).join(',').trim() ?? key;
        }

        // Fix (Issue 2b): evict oldest cache entry when at capacity (LRU).
        if (_cache.length >= _maxCacheSize) {
          _cache.remove(_cache.keys.first);
        }
        _cache[key] = name;
        return name;
      }
    } catch (e) {
      // Fix (Issue 2c): log geocode failure so it's diagnosable.
      // Previously this was `catch (_) {}` which silently hid rate-limit
      // blocks, network errors, and parse failures.
      debugPrint('Nominatim reverse geocode failed for $key: $e');
    }

    // Fix (Issue 2c): prefix fallback with 📍 so users can visually
    // distinguish "real place name" from "geocoding failed, showing coords".
    return '📍 $key';
  }
}
