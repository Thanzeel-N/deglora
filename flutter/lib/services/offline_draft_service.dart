import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'fieldwork_store.dart';

/// Account-scoped visits, removed only after server acknowledgement.
class OfflineDraftService {
  static final instance = OfflineDraftService();
  Future<List<Map<String, dynamic>>> getDrafts() async {
    final owner = await FieldworkStore.ownerId();
    if (owner == null) return <Map<String, dynamic>>[];
    return FieldworkStore.storage.list(owner, 'visit');
  }

  Future<void> saveDraft(Map<String, dynamic> draft) async {
    final owner = await FieldworkStore.requireOwner();
    final session = await FieldworkStore.requireActiveSession(owner);
    draft['_localId'] ??= FieldworkStore.newId();
    draft['_savedAt'] ??= DateTime.now().toUtc().toIso8601String();
    draft['visit_time'] ??= draft['_savedAt'];
    draft['punch_session'] = session['id'];
    draft['_ownerId'] = owner;
    await FieldworkStore.storage
        .put(owner, 'visit', draft['_localId'] as String, draft);
  }

  Future<String> saveForm(FormData form) async {
    final draft = <String, dynamic>{};
    for (final field in form.fields) {
      if (field.key == 'products_shown_ids') {
        (draft.putIfAbsent(field.key, () => <String>[]) as List)
            .add(field.value);
      } else {
        draft[field.key] = field.value;
      }
    }
    for (final field in [
      'meeting_done_with',
      'sample_asked_items',
      'sample_given_items',
      'fulfill_request_ids'
    ]) {
      if (draft[field] is String)
        draft[field] = jsonDecode(draft[field] as String);
    }
    for (final file in form.files) {
      if (file.key == 'image_proof') {
        final bytes = await file.value
            .finalize()
            .fold<List<int>>([], (a, b) => a..addAll(b));
        draft['_imageBase64'] = base64Encode(bytes);
        draft['_imageName'] = file.value.filename ?? 'visit_proof.jpg';
      }
    }
    await saveDraft(draft);
    return draft['_localId'] as String;
  }

  Future<void> removeDraft(String localId) async => FieldworkStore.storage
      .remove(await FieldworkStore.requireOwner(), 'visit', localId);
  Future<void> clearAll() async {
    for (final draft in await getDrafts()) {
      await removeDraft(draft['_localId'] as String);
    }
  }

  Future<int> pendingCount() async => (await getDrafts()).length;
  // Old drafts have no owner. Preserve them for explicit recovery, never auto-assign.
  Future<int> legacyCount() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList('offline_visit_drafts') ?? []).length;
  }

  /// Only called after the signed-in staff member explicitly claims these drafts.
  Future<void> recoverLegacyForCurrentUser() async {
    final owner = await FieldworkStore.requireOwner();
    final prefs = await SharedPreferences.getInstance();
    final remaining =
        List<String>.from(prefs.getStringList('offline_visit_drafts') ?? []);
    for (final raw in List<String>.from(remaining)) {
      if (await FieldworkStore.ownerId() != owner)
        throw StateError('Account changed');
      final draft = Map<String, dynamic>.from(jsonDecode(raw));
      draft['_localId'] ??= FieldworkStore.newId();
      draft['_ownerId'] = owner;
      // Legacy records have no trustworthy session ID; the server resolves the
      // owned shift covering the original visit time, including closed shifts.
      draft.remove('punch_session');
      draft['visit_time'] = DateTime.parse(draft['visit_time'] as String)
          .toUtc()
          .toIso8601String();
      if (draft['image_path'] != null && draft['_imageBase64'] == null) {
        final file =
            await MultipartFile.fromFile(draft['image_path'] as String);
        final bytes =
            await file.finalize().fold<List<int>>([], (a, b) => a..addAll(b));
        draft['_imageBase64'] = base64Encode(bytes);
        draft['_imageName'] = 'visit_proof.jpg';
      }
      await FieldworkStore.storage
          .put(owner, 'visit', draft['_localId'] as String, draft);
      remaining.remove(raw);
      await prefs.setStringList('offline_visit_drafts', remaining);
    }
  }
}
