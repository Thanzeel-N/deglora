import '../core/network/api_client.dart';
import 'fieldwork_store.dart';
import 'offline_sync_service.dart';

class PendingPunchService {
  static final instance = PendingPunchService();
  bool _syncing = false;
  Future<void> savePunchOut(int owner,
      {double? latitude, double? longitude}) async {
    final session = await FieldworkStore.requireActiveSession(owner);
    final time = DateTime.now().toUtc().toIso8601String();
    final payload = {
      'punch_session': session['id'],
      'captured_at': time,
      'force': true,
      if (latitude != null) 'latitude': latitude,
      if (longitude != null) 'longitude': longitude
    };
    // Persist the event first. On restart it overrides any cached open session.
    await FieldworkStore.storage
        .put(owner, 'punchout', '${session['id']}', payload);
    await FieldworkStore.saveSession(
        owner, {...session, 'punch_out_time': time});
  }

  Future<void> sync() async {
    if (_syncing) return;
    _syncing = true;
    try {
      final owner = await FieldworkStore.ownerId();
      if (owner == null) return;
      for (final event
          in await FieldworkStore.storage.list(owner, 'punchout')) {
        if (await FieldworkStore.ownerId() != owner) return;
        try {
          final response = await ApiClient.instance.post('/punch-out/',
              data: {
                for (final entry in event.entries)
                  if (!entry.key.startsWith('_')) entry.key: entry.value,
              },
              options: fieldworkOptions(owner));
          if (response.data is! Map || response.data['punch_out_time'] == null)
            throw StateError('Missing punch-out acknowledgement');
          final current = await FieldworkStore.session(owner);
          if (current?['id'] == response.data['id']) {
            await FieldworkStore.saveSession(
                owner, Map<String, dynamic>.from(response.data));
          }
          await FieldworkStore.storage
              .remove(owner, 'punchout', '${event['punch_session']}');
        } catch (e) {
          event['_syncError'] = syncErrorMessage(e);
          await FieldworkStore.storage
              .put(owner, 'punchout', '${event['punch_session']}', event);
          rethrow;
        }
      }
    } finally {
      _syncing = false;
    }
  }
}
