import 'package:dio/dio.dart';
import '../core/network/api_client.dart';
import 'dart:async';
import 'dart:convert';
import 'offline_draft_service.dart';
import 'offline_sync_service.dart';
import 'offline_cache_service.dart';
import 'fieldwork_store.dart';

class VisitService {
  bool lastListFromCache = false;
  Dio get _dio => ApiClient.instance;

  Future<List> scheduledToday() async {
    final response = await _dio.get('/scheduled-visits/today/');
    final data = response.data;
    return data is List ? data : (data['results'] ?? []) as List;
  }

  Future<void> completeScheduled(int id) async {
    await _dio.patch('/scheduled-visits/$id/', data: {'is_completed': true});
  }

  Future<List> scheduledList({String? date, int? staffId}) async {
    final params = <String, dynamic>{};
    if (date != null) params['date'] = date;
    if (staffId != null) params['staff_id'] = staffId;
    final response =
        await _dio.get('/scheduled-visits/', queryParameters: params);
    final data = response.data;
    return data is List ? data : (data['results'] ?? []) as List;
  }

  Future<Map<String, dynamic>> createScheduled(
      Map<String, dynamic> payload) async {
    final response = await _dio.post('/scheduled-visits/', data: payload);
    return response.data as Map<String, dynamic>;
  }

  Future<void> updateScheduled(int id, Map<String, dynamic> payload) async {
    await _dio.patch('/scheduled-visits/$id/', data: payload);
  }

  Future<void> deleteScheduled(int id) async {
    await _dio.delete('/scheduled-visits/$id/');
  }

  Future<List> list(
      {Map<String, dynamic>? params,
      CancelToken? cancelToken,
      void Function(List records)? onCached,
      void Function(List records)? onPage}) async {
    final owner = await FieldworkStore.requireOwner();
    final cacheKey = 'visit_report_${jsonEncode(params ?? {})}';
    lastListFromCache = false;
    try {
      if (onCached != null) {
        dynamic cached;
        try {
          cached = await OfflineCacheService.instance.get(cacheKey)
              .timeout(const Duration(seconds: 1));
        } catch (_) {
          // A cache failure must not prevent loading the server report.
        }
        if (await FieldworkStore.ownerId() != owner) {
          throw StateError('Account changed');
        }
        if (cancelToken?.isCancelled == true) throw cancelToken!.cancelError!;
        if (cached is List) onCached(cached);
      }
      final records = <dynamic>[];
      var page = 1;
      while (true) {
        final response = await _dio.get('/visits/',
            queryParameters: {
              ...?params,
              'page_size': params?['page_size'] ?? 100,
              'page': page,
            },
            options: fieldworkOptions(owner),
            cancelToken: cancelToken);
        final data = response.data;
        if (data is List) {
          records.addAll(data);
          if (await FieldworkStore.ownerId() != owner)
            throw StateError('Account changed');
          onPage?.call(List.of(records));
          break;
        }
        records.addAll(data['results'] as List? ?? []);
        if (await FieldworkStore.ownerId() != owner)
          throw StateError('Account changed');
        onPage?.call(List.of(records));
        if (data['next'] == null) break;
        page++;
      }
      if (await FieldworkStore.ownerId() != owner)
        throw StateError('Account changed');
      try {
        await OfflineCacheService.instance.put(cacheKey, records)
            .timeout(const Duration(seconds: 1));
      } catch (_) {
        // Successfully fetched visits remain usable if local storage is full.
      }
      return records;
    } catch (e) {
      if (e is DioException && CancelToken.isCancel(e)) rethrow;
      if (await FieldworkStore.ownerId() != owner) rethrow;
      final cached = await OfflineCacheService.instance.get(cacheKey);
      if (cached is List) {
        lastListFromCache = true;
        return cached;
      }
      rethrow;
    }
  }

  Future<Map<String, dynamic>> staffReport(
    int staffId, {
    Map<String, dynamic>? params,
  }) async {
    final response = await _dio.get(
      '/staff/$staffId/visit-report/',
      queryParameters: params,
    );
    return response.data as Map<String, dynamic>;
  }

  Future<dynamic> byDoctor(int id, {Map<String, dynamic>? extra}) async {
    final response = await _dio.get(
      '/visits/',
      queryParameters: {'doctor': id, ...?extra},
    );
    return response.data;
  }

  Future<List<dynamic>> previousVisits(int visitId) async {
    final response = await _dio.get('/visits/$visitId/previous-visits/');
    return response.data as List<dynamic>;
  }

  Future<bool> create(FormData formData) async {
    final owner = await FieldworkStore.requireOwner();
    final id = await OfflineDraftService.instance.saveForm(formData);
    await OfflineSyncService.instance.syncPendingDrafts().timeout(
        const Duration(seconds: 2),
        onTimeout: () => const SyncResult(synced: 0, failed: 0));
    return await FieldworkStore.storage.get(owner, 'visit', id) == null;
  }

  Future<void> update(int id, FormData formData) async {
    await _dio.patch('/visits/$id/', data: formData);
  }

  Future<Map<String, dynamic>> getById(int id) async {
    final response = await _dio.get('/visits/$id/');
    return response.data as Map<String, dynamic>;
  }

  Future<void> delete(int id) async {
    await _dio.delete('/visits/$id/');
  }
}
