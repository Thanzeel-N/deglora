import 'dart:async';
import 'package:dio/dio.dart';
import '../core/network/api_client.dart';
import 'offline_cache_service.dart';

class ProductService {
  Dio get _dio => ApiClient.instance;
  final _cache = OfflineCacheService.instance;

  Future<List> list({Map<String, dynamic>? params}) async {
    final response = await _dio.get('/products/', queryParameters: params);
    final data = response.data;
    return data is List ? data : (data['results'] ?? []) as List;
  }

  Future<Map<String, dynamic>> search({String? q, int? page, int pageSize = 30}) async {
    final response = await _dio.get('/products/', queryParameters: {
      if (q != null && q.isNotEmpty) 'search': q,
      if (page != null) 'page': page,
      'page_size': pageSize,
    });
    return response.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> get(int id) async {
    final response = await _dio.get('/products/$id/');
    return response.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> create(FormData data) async {
    final response = await _dio.post('/products/', data: data);
    return response.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> update(int id, FormData data) async {
    final response = await _dio.patch('/products/$id/', data: data);
    return response.data as Map<String, dynamic>;
  }

  Future<void> delete(int id) async {
    await _dio.delete('/products/$id/');
  }

  // ── Visual Aids ────────────────────────────────────────────────────────────

  Future<List> listVisualAids(int productId) async {
    final response = await _dio.get('/product-visual-aids/', queryParameters: {'product': productId});
    final data = response.data;
    return data is List ? data : (data['results'] ?? []) as List;
  }

  Future<Map<String, dynamic>> addVisualAid(int productId, FormData data) async {
    final response = await _dio.post('/product-visual-aids/', data: data);
    return response.data as Map<String, dynamic>;
  }

  Future<void> deleteVisualAid(int aidId) async {
    await _dio.delete('/product-visual-aids/$aidId/');
  }

  // ── Cache-aware methods ───────────────────────────────────────────────────

  /// Returns cached product list immediately, or fetches from network.
  /// On success, updates cache. On failure, returns cached data if available.
  Future<List> listCached({Map<String, dynamic>? params}) async {
    final saved = await _cache.get(CacheKeys.productsAll);
    if (saved is List) {
      unawaited(list(params: params).then((fresh) => _cache.put(CacheKeys.productsAll, fresh)).catchError((_) {}));
      return saved;
    }
    try {
      final result = await list(params: params);
      // Cache the full product list for offline use
      await _cache.put(CacheKeys.productsAll, result);
      return result;
    } catch (_) {
      // Network failed — return cached data if available
      final cached = await _cache.get(CacheKeys.productsAll);
      if (cached is List) return cached;
      rethrow;
    }
  }

  /// Returns cached search results or fetches from network.
  /// Only caches the first page with no search query (the default list).
  Future<Map<String, dynamic>> searchCached(
      {String? q, int? page, int pageSize = 30}) async {
    final isDefaultList =
        (q == null || q.isEmpty) && (page == null || page == 1);
    try {
      final result = await search(q: q, page: page, pageSize: pageSize);
      if (isDefaultList) {
        await _cache.put(CacheKeys.productsList, result);
      }
      return result;
    } catch (_) {
      final cached = await _cache.get(CacheKeys.productsList);
      if (cached is Map) {
        final cachedMap = Map<String, dynamic>.from(cached);
        if (!isDefaultList && q != null && q.isNotEmpty) {
           final results = (cachedMap['results'] as List?) ?? [];
           final qLower = q.toLowerCase();
           final filtered = results.where((item) {
              final d = item as Map;
              final name = (d['name'] as String?)?.toLowerCase() ?? '';
              final desc = (d['description'] as String?)?.toLowerCase() ?? '';
              return name.contains(qLower) || desc.contains(qLower);
           }).toList();
           cachedMap['results'] = filtered;
        }
        return cachedMap;
      }
      rethrow;
    }
  }

  /// Returns cached product detail or fetches from network.
  Future<Map<String, dynamic>> getCached(int id) async {
    try {
      final result = await get(id);
      await _cache.put(CacheKeys.product(id), result);
      return result;
    } catch (_) {
      final cached = await _cache.get(CacheKeys.product(id));
      if (cached is Map) return Map<String, dynamic>.from(cached);
      rethrow;
    }
  }

  /// Returns the locally cached product list without making any network call.
  /// Returns `null` if nothing is cached.
  Future<List?> getCachedProductList() async {
    final cached = await _cache.get(CacheKeys.productsAll);
    return cached is List ? cached : null;
  }

  /// Returns the locally cached search results without making any network call.
  Future<Map<String, dynamic>?> getCachedSearchResults() async {
    final cached = await _cache.get(CacheKeys.productsList);
    return cached is Map ? Map<String, dynamic>.from(cached) : null;
  }
}
