import '../core/network/api_client.dart';
import 'fieldwork_store.dart';
import 'offline_sync_service.dart';

class LocationQueue {
  static final instance = LocationQueue();
  bool _syncing = false;
  Future<void> capture(
      {required int owner,
      required int sessionId,
      required double latitude,
      required double longitude,
      required DateTime capturedAt,
      double? accuracy,
      double? speed,
      int? battery}) async {
    final session = await FieldworkStore.session(owner);
    if (await FieldworkStore.ownerId() != owner ||
        session?['id'] != sessionId ||
        session?['punch_out_time'] != null ||
        session == null ||
        FieldworkStore.sessionExpired(session, now: capturedAt)) {
      return;
    }
    final id = FieldworkStore.newId();
    await FieldworkStore.storage.put(owner, 'location', id, {
      'client_id': id,
      'punch_session': sessionId,
      'latitude': latitude,
      'longitude': longitude,
      'timestamp': capturedAt.toUtc().toIso8601String(),
      if (accuracy != null && accuracy >= 0) 'accuracy': accuracy,
      if (speed != null && speed >= 0) 'speed': speed,
      if (battery != null) 'battery_level': battery,
    });
  }

  Future<void> sync() async {
    if (_syncing) return;
    _syncing = true;
    try {
      final owner = await FieldworkStore.ownerId();
      if (owner == null) return;
      final records = await FieldworkStore.storage.list(owner, 'location');
      records.sort((a, b) =>
          (a['timestamp'] as String).compareTo(b['timestamp'] as String));
      final ready =
          records.where((r) => r['_syncError'] == null).take(300).toList();
      for (var i = 0; i < ready.length; i += 100) {
        if (await FieldworkStore.ownerId() != owner) break;
        final batch = ready.skip(i).take(100).toList();
        final response = await ApiClient.instance.post('/location-log/batch/',
            data: {'points': batch}, options: fieldworkOptions(owner));
        final sent = {for (final p in batch) p['client_id'] as String: p};
        for (final id in response.data['accepted_ids'] as List? ?? []) {
          if (sent.containsKey(id))
            await FieldworkStore.storage
                .remove(owner, 'location', id as String);
        }
        for (final rejected in response.data['rejected'] as List? ?? []) {
          final record = sent[rejected['client_id']];
          if (record != null) {
            record['_syncError'] = rejected['error'].toString();
            await FieldworkStore.storage
                .put(owner, 'location', record['client_id'] as String, record);
          }
        }
      }
    } finally {
      _syncing = false;
    }
  }
}
