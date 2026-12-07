import 'package:battery_plus/battery_plus.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../core/network/api_client.dart';
import 'fieldwork_store.dart';
import 'offline_sync_service.dart';

class DashboardService {
  Dio get _dio => ApiClient.instance;

  Future<Map<String, dynamic>?> stats() async {
    final response = await _dio.get('/dashboard-stats/');
    final data = response.data;
    if (data is Map<String, dynamic>) return data;
    if (data is Map) return Map<String, dynamic>.from(data);
    return null;
  }
}

class TimelineService {
  Dio get _dio => ApiClient.instance;

  Future<Map<String, dynamic>> get(int staffId, String dateStr) async {
    debugPrint("Timeline Request");
    final url = '/timeline/$staffId/$dateStr/';
    debugPrint(url);
    debugPrint("StaffId: $staffId, Date: $dateStr");

    try {
      final response = await _dio.get(
        url,
        options: Options(
          receiveTimeout: const Duration(seconds: 45),
          sendTimeout: const Duration(seconds: 45),
        ),
      );
      debugPrint(response.statusCode.toString());
      return response.data as Map<String, dynamic>;
    } catch (e) {
      debugPrint("Timeline Exception: $e");
      rethrow;
    }
  }
}

class LocationService {
  Dio get _dio => ApiClient.instance;

  Future<List> getLiveLocations() async {
    final response = await _dio.get('/live-locations/');
    final data = response.data;
    return data is List ? data : [];
  }

  Future<Map<String, dynamic>> mapTimeline(int staffId, String dateStr) async {
    final response = await _dio.get(
      '/map-timeline/$staffId/$dateStr/',
      options: Options(receiveTimeout: const Duration(seconds: 30)),
    );
    return response.data as Map<String, dynamic>;
  }

  Future<void> logLocation({
    required double latitude,
    required double longitude,
    String? activityType,
    int? batteryLevel,
  }) async {
    await _dio.post('/location-log/', data: {
      'latitude': latitude,
      'longitude': longitude,
      if (activityType != null) 'activity_type': activityType,
      if (batteryLevel != null) 'battery_level': batteryLevel,
    });
  }
}

class PunchService {
  Dio get _dio => ApiClient.instance;

  Future<Map<String, dynamic>> punchIn({
    required double? latitude,
    required double? longitude,
  }) async {
    final owner = await FieldworkStore.requireOwner();
    // Collect device info and battery in parallel, ignoring failures
    String deviceBrand = '';
    String deviceModel = '';
    int? batteryLevel;

    try {
      final results = await Future.wait([
        _getDeviceInfo().timeout(const Duration(seconds: 3),
            onTimeout: () => <String, String>{}),
        _getBatteryLevel()
            .timeout(const Duration(seconds: 3), onTimeout: () => null),
      ]);
      final info = results[0] as Map<String, String>;
      deviceBrand = info['brand'] ?? '';
      deviceModel = info['model'] ?? '';
      batteryLevel = results[1] as int?;
    } catch (_) {}

    final response = await _dio.post('/punch-in/',
        data: {
          if (latitude != null) 'latitude': latitude,
          if (longitude != null) 'longitude': longitude,
          if (deviceBrand.isNotEmpty) 'device_brand': deviceBrand,
          if (deviceModel.isNotEmpty) 'device_model': deviceModel,
          if (batteryLevel != null) 'battery_level': batteryLevel,
        },
        options: fieldworkOptions(owner));
    return response.data as Map<String, dynamic>;
  }

  static Future<Map<String, String>> _getDeviceInfo() async {
    if (kIsWeb) return {};
    final plugin = DeviceInfoPlugin();
    if (defaultTargetPlatform == TargetPlatform.android) {
      final info = await plugin.androidInfo;
      return {'brand': info.brand, 'model': info.model};
    } else if (defaultTargetPlatform == TargetPlatform.iOS) {
      final info = await plugin.iosInfo;
      return {'brand': 'Apple', 'model': info.utsname.machine};
    }
    return {};
  }

  static Future<int?> _getBatteryLevel() async {
    if (kIsWeb) return null;
    try {
      final level = await Battery().batteryLevel;
      return level;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>> punchOut({
    double? latitude,
    double? longitude,
  }) async {
    final response = await _dio.post('/punch-out/', data: {
      'force': true,
      if (latitude != null) 'latitude': latitude,
      if (longitude != null) 'longitude': longitude,
    });
    return response.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>?> activeSession() async {
    final owner = await FieldworkStore.requireOwner();
    final response =
        await _dio.get('/active-session/', options: fieldworkOptions(owner));
    // DRF's Response(None) can be delivered as an empty HTTP response body.
    if (response.data == null || response.data == '') return null;
    return response.data as Map<String, dynamic>?;
  }
}
