import 'dart:convert';
import 'package:dio/dio.dart';
import '../core/network/api_client.dart';
import 'fieldwork_store.dart';
import 'product_service.dart';
import 'doctor_service.dart';
import '../utils/visit_report_location.dart';

Options fieldworkOptions(int owner) => Options(
    sendTimeout: const Duration(seconds: 12),
    receiveTimeout: const Duration(seconds: 12),
    extra: {'owner_id': owner, 'no_retry': true});

class OfflineSyncService {
  static final instance = OfflineSyncService();
  bool _syncing = false;
  Future<SyncResult> syncPendingDrafts() async {
    if (_syncing) return const SyncResult(synced: 0, failed: 0);
    _syncing = true;
    var synced = 0, failed = 0;
    try {
      final owner = await FieldworkStore.ownerId();
      if (owner == null) return const SyncResult(synced: 0, failed: 0);
      for (final draft in await FieldworkStore.storage.list(owner, 'visit')) {
        if (await FieldworkStore.ownerId() != owner) break;
        final id = draft['_localId'] as String;
        try {
          if ((draft['location_name'] ?? '').toString().trim().isEmpty &&
              draft['latitude'] != null && draft['longitude'] != null) {
            final place = await visitReportLocation(draft)
                .timeout(const Duration(seconds: 3), onTimeout: () => 'Address unavailable');
            if (place != 'Address unavailable' && place != 'Location not recorded') {
              draft['location_name'] = place;
              // Keep the resolved name through upload retries and app restarts.
              await FieldworkStore.storage.put(owner, 'visit', id, draft);
            }
          }
          if (await FieldworkStore.ownerId() != owner) break;
          final form = FormData();
          form.fields.add(MapEntry('client_id', id));
          for (final field in [
            'doctor',
            'visit_time',
            'punch_session',
            'notes',
            'product_promoted',
            'latitude',
            'longitude',
            'location_name',
            'activated_asked',
            'sample_asked',
            'sample_given'
          ]) {
            if (draft[field] != null)
              form.fields.add(MapEntry(field, '${draft[field]}'));
          }
          for (final product in (draft['products_shown_ids'] as List? ?? [])) {
            form.fields.add(MapEntry('products_shown_ids', '$product'));
          }
          for (final field in [
            'meeting_done_with',
            'sample_asked_items',
            'sample_given_items',
            'fulfill_request_ids'
          ]) {
            if (draft[field] != null)
              form.fields.add(MapEntry(field, jsonEncode(draft[field])));
          }
          if (draft['_imageBase64'] != null) {
            form.files.add(MapEntry(
                'image_proof',
                MultipartFile.fromBytes(
                    base64Decode(draft['_imageBase64'] as String),
                    filename:
                        draft['_imageName'] as String? ?? 'visit_proof.jpg')));
          }
          final response = await ApiClient.instance
              .post('/visits/', data: form, options: fieldworkOptions(owner));
          if (response.data is! Map || response.data['id'] == null)
            throw StateError('Missing visit acknowledgement');
          await FieldworkStore.storage.remove(owner, 'visit', id);
          synced++;
        } catch (e) {
          draft['_syncError'] = syncErrorMessage(e);
          await FieldworkStore.storage.put(owner, 'visit', id, draft);
          failed++;
          if (isConnectionFailure(e)) break;
        }
      }
    } finally {
      _syncing = false;
    }
    return SyncResult(synced: synced, failed: failed);
  }

  Future<void> refreshCaches() async {
    try {
      await DoctorService().listCached();
      await DoctorService()
          .searchCached(page: 1, pageSize: 500, mine: true, isActive: 'true');
      await ProductService().listCached(params: {'page_size': 1000});
    } catch (_) {}
  }
}

bool isConnectionFailure(Object e) =>
    e is DioException &&
    (e.response == null ||
        e.response!.statusCode == 401 ||
        e.response!.statusCode == 429 ||
        (e.response!.statusCode ?? 0) >= 500);
String syncErrorMessage(Object e) {
  if (e is DioException && e.response?.statusCode == 401) {
    return 'Sign in again to upload. Your saved work is retained on this device.';
  }
  if (e is DioException && e.response?.data != null)
    return e.response!.data.toString();
  return 'Waiting for connection. Saved on this device.';
}

class SyncResult {
  final int synced, failed;
  const SyncResult({required this.synced, required this.failed});
}
