import 'dart:async';
import 'package:dio/dio.dart';
import '../core/network/api_client.dart';
import 'offline_cache_service.dart';

class DoctorService {
  Dio get _dio => ApiClient.instance;
  final _cache = OfflineCacheService.instance;
  Future<List> listCached({Map<String, dynamic>? params}) async {
    final key = 'doctors_offline_${params.toString()}';
    final cached = await _cache.get(key);
    if (cached is List) {
      unawaited(list(params: params).then((fresh) => _cache.put(key, fresh)).catchError((_) {}));
      return cached;
    }
    try {
      final result = await list(params: params);
      await _cache.put(key, result);
      return result;
    } catch (_) {
      if (params != null && params.isNotEmpty) rethrow;
      final fallback = await _cache.get('doctors_list_all_true');
      if (fallback is Map && fallback['results'] is List) return fallback['results'] as List;
      rethrow;
    }
  }

  Future<List> list({Map<String, dynamic>? params}) async {
    final response = await _dio.get('/doctors/', queryParameters: params);
    final data = response.data;
    return data is List ? data : (data['results'] ?? []) as List;
  }

  Future<Map<String, dynamic>> search({
    String? q,
    int? page,
    int pageSize = 30,
    bool mine = false,
    int? staffId,
    String? isActive,
    bool isDue = false,
  }) async {
    final response = await _dio.get('/doctors/', queryParameters: {
      if (q != null && q.isNotEmpty) 'search': q,
      if (page != null) 'page': page,
      'page_size': pageSize,
      if (mine) 'mine': 'true',
      if (staffId != null) 'created_by': staffId,
      if (isActive != null) 'is_active': isActive,
      if (isDue) 'due': 'true',
    });
    return response.data as Map<String, dynamic>;
  }

  /// Returns cached search results or fetches from network.
  /// Caches the first page of results, keyed by whether it's 'mine' or 'all'.
  Future<void> _clearDoctorListCaches() async {
    try {
      await _cache.remove('doctors_list_mine_true');
      await _cache.remove('doctors_list_mine_false');
      await _cache.remove('doctors_list_mine_all');
      await _cache.remove('doctors_list_all_true');
      await _cache.remove('doctors_list_all_false');
      await _cache.remove('doctors_list_all_all');
      await _cache.remove('doctors_list_mine');
      await _cache.remove('doctors_list_all');
    } catch (_) {}
  }

  /// Returns cached search results or fetches from network.
  /// Caches the first page of results, keyed by whether it's 'mine' or 'all' and status filter.
  Future<Map<String, dynamic>> searchCached({
    String? q,
    int? page,
    int pageSize = 30,
    bool mine = false,
    int? staffId,
    String? isActive,
    bool isDue = false,
  }) async {
    // Cache is only used for default active list (not due)
    final isDefaultActiveList = (q == null || q.isEmpty) && (page == null || page == 1) && staffId == null && (isActive == null || isActive == 'true') && !isDue;
    final cacheKey = mine ? 'doctors_list_mine_true' : 'doctors_list_all_true';

    // For non-active status (e.g. 'false' or 'all'), due filter, or searches/staff filters, bypass cache and fetch direct live server data
    if (!isDefaultActiveList) {
      return await search(q: q, page: page, pageSize: pageSize, mine: mine, staffId: staffId, isActive: isActive, isDue: isDue);
    }

    try {
      final result = await search(q: q, page: page, pageSize: pageSize, mine: mine, staffId: staffId, isActive: isActive, isDue: isDue);
      await _cache.put(cacheKey, result);
      return result;
    } catch (_) {
      final cached = await _cache.get(cacheKey);
      if (cached is Map) {
        return Map<String, dynamic>.from(cached);
      }
      rethrow;
    }
  }

  Future<Map<String, dynamic>> toggleActive(int id) async {
    final response = await _dio.post('/doctors/$id/toggle-active/');
    await _clearDoctorListCaches();
    return response.data as Map<String, dynamic>;
  }

  Future<void> setActiveForStaff(int id, List<int> staffIds, bool active) async {
    await _dio.post('/doctors/$id/toggle-active/',
        data: {'staff_ids': staffIds, 'is_active': active});
    await _clearDoctorListCaches();
  }

  Future<Map<String, dynamic>> get(int id, {int? staffId}) async {
    final response = await _dio.get('/doctors/$id/',
        queryParameters: {if (staffId != null) 'staff_id': staffId});
    return response.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> create(Map<String, dynamic> data) async {
    final response = await _dio.post('/doctors/', data: data);
    await _clearDoctorListCaches();
    try {
      final freshMine = await search(page: 1, pageSize: 500, mine: true, isActive: 'true');
      await _cache.put('doctors_list_mine_true', freshMine);
      final freshAll = await search(page: 1, pageSize: 500, mine: false, isActive: 'true');
      await _cache.put('doctors_list_all_true', freshAll);
    } catch (_) {}
    return response.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> update(int id, Map<String, dynamic> data) async {
    final response = await _dio.patch('/doctors/$id/', data: data);
    await _clearDoctorListCaches();
    try {
      final freshMine = await search(page: 1, pageSize: 500, mine: true, isActive: 'true');
      await _cache.put('doctors_list_mine_true', freshMine);
      final freshAll = await search(page: 1, pageSize: 500, mine: false, isActive: 'true');
      await _cache.put('doctors_list_all_true', freshAll);
    } catch (_) {}
    return response.data as Map<String, dynamic>;
  }

  Future<void> delete(int id) async {
    await _dio.delete('/doctors/$id/');
    await _clearDoctorListCaches();
  }

  Future<void> addPreferredProduct(int doctorId, int productId, {int? staffId}) async {
    await _dio.post('/doctors/$doctorId/preferred_products/',
        queryParameters: {if (staffId != null) 'staff_id': staffId},
        data: {'product_id': productId});
  }

  Future<void> removePreferredProduct(int doctorId, int productId, {int? staffId}) async {
    await _dio.delete('/doctors/$doctorId/preferred_products/',
        queryParameters: {if (staffId != null) 'staff_id': staffId},
        data: {'product_id': productId});
  }

  Future<Map<String, dynamic>> overdueList({int? staffId}) async {
    final response = await _dio.get('/overdue-doctors/', queryParameters: {
      if (staffId != null) 'staff_id': staffId,
    });
    return response.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> bulkUploadCsv({
    String? filePath,
    List<int>? fileBytes,
    required String fileName,
  }) async {
    final MultipartFile multipartFile;
    if (fileBytes != null) {
      multipartFile = MultipartFile.fromBytes(fileBytes, filename: fileName);
    } else if (filePath != null) {
      multipartFile = await MultipartFile.fromFile(filePath, filename: fileName);
    } else {
      throw ArgumentError('Either fileBytes or filePath must be provided');
    }
    final formData = FormData.fromMap({
      'file': multipartFile,
    });
    final response = await _dio.post('/doctors/upload/', data: formData);
    return response.data as Map<String, dynamic>;
  }

  Future<List> uploadsList() async {
    final response = await _dio.get('/doctors/uploads/');
    return response.data as List;
  }

  Future<Map<String, dynamic>> deleteUpload(int pk, {bool deleteDoctors = false}) async {
    final response = await _dio.delete('/doctors/uploads/$pk/', data: {'delete_doctors': deleteDoctors});
    return response.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> bulkDelete(List<int> ids) async {
    final response = await _dio.delete('/doctors/bulk-delete/', data: {'doctor_ids': ids});
    return response.data as Map<String, dynamic>;
  }

  // ── Cache-aware methods ───────────────────────────────────────────────────

  /// Returns cached doctor detail or fetches from network.
  /// On success, updates cache. On failure, returns cached data if available.
  Future<Map<String, dynamic>> getCached(int id) async {
    try {
      final result = await get(id);
      await _cache.put(CacheKeys.doctor(id), result);
      return result;
    } catch (_) {
      final cached = await _cache.get(CacheKeys.doctor(id));
      if (cached is Map) return Map<String, dynamic>.from(cached);
      rethrow;
    }
  }

  /// Returns the locally cached doctor detail without making any network call.
  /// Returns `null` if nothing is cached.
  Future<Map<String, dynamic>?> getCachedDoctor(int id) async {
    final cached = await _cache.get(CacheKeys.doctor(id));
    return cached is Map ? Map<String, dynamic>.from(cached) : null;
  }
}
