import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'work_storage_contract.dart';

WorkStorage createWorkStorage() => BrowserWorkStorage();

class BrowserWorkStorage implements WorkStorage {
  final _prefs = SharedPreferencesAsync();
  String _key(int owner, String kind, String id) =>
      'fieldwork.$owner.$kind.$id';
  @override
  Future<void> put(
          int owner, String kind, String id, Map<String, dynamic> data) =>
      _prefs.setString(_key(owner, kind, id), jsonEncode(data));
  @override
  Future<Map<String, dynamic>?> get(int owner, String kind, String id) async {
    final raw = await _prefs.getString(_key(owner, kind, id));
    return raw == null ? null : Map<String, dynamic>.from(jsonDecode(raw));
  }

  @override
  Future<List<Map<String, dynamic>>> list(int owner, String kind) async {
    final prefix = _key(owner, kind, '');
    final keys = (await _prefs.getKeys())
        .where((k) => k.startsWith(prefix))
        .toList()
      ..sort();
    final records = <Map<String, dynamic>>[];
    for (final key in keys) {
      final raw = await _prefs.getString(key);
      if (raw != null) records.add(Map<String, dynamic>.from(jsonDecode(raw)));
    }
    return records;
  }

  @override
  Future<void> remove(int owner, String kind, String id) =>
      _prefs.remove(_key(owner, kind, id));
}
