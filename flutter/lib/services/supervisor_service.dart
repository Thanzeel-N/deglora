import 'package:dio/dio.dart';
import '../core/network/api_client.dart';

class SupervisorService {
  final Dio _dio = ApiClient.instance;

  Future<dynamic> dashboard() async {
    final res = await _dio.get('/supervisor-dashboard/');
    return res.data;
  }

  // Alias for screens
  Future<dynamic> getStats() async {
    final res = await _dio.get('/supervisor-dashboard/');
    return res.data;
  }

  Future<dynamic> staffList({bool includeInactive = false}) async {
    final res = await _dio.get(
      '/staff/',
      queryParameters: {
        'page_size': 1000,
        if (!includeInactive) 'active': true,
      },
    );
    return res.data['results'] ?? res.data;
  }

  // Alias for screens
  Future<dynamic> getStaff() async {
    final res = await _dio.get('/staff/', queryParameters: {'page_size': 1000});
    return res.data['results'] ?? res.data;
  }

  Future<void> setStaffActive(int id, bool isActive) async {
    await _dio.post('/staff/$id/set-active/', data: {'is_active': isActive});
  }

  Future<dynamic> getPendingStaff() async {
    final res = await _dio.get('/pending-staff/');
    return res.data;
  }

  Future<void> approveStaff(int staffId) async {
    await _dio.post('/approve-staff/$staffId/', data: {'action': 'approve'});
  }

  Future<dynamic> getStaffTimeline({required int staffId, String? date}) async {
    final today = DateTime.now().toIso8601String().split('T')[0];
    final targetDate = date ?? today;
    final res = await _dio.get('/timeline/$staffId/$targetDate/');
    return res.data;
  }

  Future<dynamic> getStaffRoute({required int staffId, String? date}) async {
    final today = DateTime.now().toIso8601String().split('T')[0];
    final targetDate = date ?? today;
    final res = await _dio.get('/map-timeline/$staffId/$targetDate/');
    return res.data;
  }

  Future<dynamic> subordinates() async {
    final res = await _dio.get('/staff/subordinates/');
    return res.data;
  }

  Future<dynamic> getStaffById(int id) async {
    final res = await _dio.get('/staff/$id/');
    return res.data;
  }

  Future<dynamic> createStaff(Map<String, dynamic> data) async {
    final res = await _dio.post('/staff/', data: data);
    return res.data;
  }

  Future<dynamic> updateStaff(int id, Map<String, dynamic> data) async {
    final res = await _dio.patch('/staff/$id/', data: data);
    return res.data;
  }

  Future<void> deleteStaff(int id) async {
    await _dio.delete('/staff/$id/');
  }

  Future<void> setStaffPassword(int id, String newPassword) async {
    await _dio
        .post('/staff/$id/set-password/', data: {'new_password': newPassword});
  }

  /// Updates supervisor visibility permission flags (owner only).
  Future<dynamic> updateSupervisorPermissions(
      int id, Map<String, dynamic> perms) async {
    final res = await _dio.patch('/staff/$id/update/', data: perms);
    return res.data;
  }
}

class ProfileService {
  final Dio _dio = ApiClient.instance;

  Future<dynamic> getProfile() async {
    final res = await _dio.get('/me/');
    return res.data;
  }

  Future<dynamic> updateProfile(Map<String, dynamic> data) async {
    final res = await _dio.patch('/update-profile/', data: data);
    return res.data;
  }

  Future<dynamic> updateSelf(FormData formData) async {
    final res = await _dio.patch('/update-profile/', data: formData);
    return res.data;
  }

  Future<dynamic> updateStaff(int staffId, Map<String, dynamic> data) async {
    final res = await _dio.patch('/staff/$staffId/update/', data: data);
    return res.data;
  }
}

class SampleService {
  final Dio _dio = ApiClient.instance;

  Future<dynamic> list({Map<String, dynamic>? params}) async {
    final res = await _dio.get('/sample-requests/', queryParameters: params);
    if (res.data is List) return res.data;
    if (res.data is Map) return res.data['results'] ?? res.data;
    return [];
  }

  Future<dynamic> create(Map<String, dynamic> data) async {
    final res = await _dio.post('/sample-requests/', data: data);
    return res.data;
  }

  Future<dynamic> action(int id, Map<String, dynamic> data) async {
    final res = await _dio.post('/sample-requests/$id/action/', data: data);
    return res.data;
  }

  Future<dynamic> approve(int id) async {
    return action(id, {'action': 'approve'});
  }

  Future<dynamic> inventory() async {
    final res = await _dio.get('/sample-inventory/');
    if (res.data is List) return res.data;
    if (res.data is Map) return res.data['results'] ?? res.data;
    return [];
  }

  Future<dynamic> inventorySummary() async {
    final res = await _dio.get('/sample-inventory/summary/');
    if (res.data is List) return res.data;
    return [];
  }

  Future<dynamic> summary() async {
    final res = await _dio.get('/sample-requests/summary/');
    if (res.data is List) return res.data;
    return [];
  }

  Future<dynamic> productGivenLog(int productId, {int? staffId}) async {
    final res = await _dio.get(
        '/sample-inventory/product-given-log/$productId/',
        queryParameters: staffId != null ? {'staff_id': staffId} : null);
    if (res.data is List) return res.data;
    if (res.data is Map) return res.data['results'] ?? res.data;
    return [];
  }

  Future<dynamic> allGivenLogs({Map<String, dynamic>? params}) async {
    final res = await _dio.get('/sample-inventory/all-given-logs/',
        queryParameters: params);
    if (res.data is List) return res.data;
    if (res.data is Map) return res.data['results'] ?? res.data;
    return [];
  }

  Future<dynamic> assignStock(Map<String, dynamic> data) async {
    final res = await _dio.post('/sample-inventory/', data: data);
    return res.data;
  }

  Future<Map<String, dynamic>> weeklyDraft() async {
    final res = await _dio.get('/sample-requests/weekly-draft/');
    if (res.data is Map<String, dynamic>) return res.data;
    if (res.data is Map) return Map<String, dynamic>.from(res.data);
    return {'items': []};
  }

  Future<dynamic> submitBatchOwnerRequest(
      List<Map<String, dynamic>> items) async {
    final res = await _dio
        .post('/sample-requests/batch-owner-request/', data: {'items': items});
    return res.data;
  }
}
