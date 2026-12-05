abstract class WorkStorage {
  Future<void> put(
      int owner, String kind, String id, Map<String, dynamic> data);
  Future<Map<String, dynamic>?> get(int owner, String kind, String id);
  Future<List<Map<String, dynamic>>> list(int owner, String kind);
  Future<void> remove(int owner, String kind, String id);
}
