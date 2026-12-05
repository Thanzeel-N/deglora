import 'package:shared_preferences/shared_preferences.dart';

class ProductPriorityHelper {
  static const String _doctorOrderPrefix = 'doctor_product_order_';
  static const String _pinnedPrefix = 'pinned_products_';

  /// Saves the priority order of product IDs for a specific doctor and staff member.
  static Future<void> saveDoctorProductOrder(
      int userId, int doctorId, List<int> productIds) async {
    final prefs = await SharedPreferences.getInstance();
    final key = '$_doctorOrderPrefix${userId}_$doctorId';
    final stringIds = productIds.map((id) => id.toString()).toList();
    await prefs.setStringList(key, stringIds);
  }

  /// Gets the priority order of product IDs for a specific doctor and staff member.
  static Future<List<int>> getDoctorProductOrder(
      int userId, int doctorId) async {
    final prefs = await SharedPreferences.getInstance();
    final key = '$_doctorOrderPrefix${userId}_$doctorId';
    final stringIds = prefs.getStringList(key) ?? [];
    return stringIds.map((s) => int.tryParse(s)).whereType<int>().toList();
  }

  /// Sorts doctor's preferred products based on the saved priority order.
  static List<dynamic> sortDoctorProducts(
      List<int> savedOrder, List<dynamic> products) {
    if (savedOrder.isEmpty) return products;

    final sorted = List<dynamic>.from(products);
    sorted.sort((a, b) {
      final idA = (a is Map) ? (a['id'] as int? ?? 0) : 0;
      final idB = (b is Map) ? (b['id'] as int? ?? 0) : 0;

      final indexA = savedOrder.indexOf(idA);
      final indexB = savedOrder.indexOf(idB);

      if (indexA != -1 && indexB != -1) {
        return indexA.compareTo(indexB);
      }
      if (indexA != -1) return -1;
      if (indexB != -1) return 1;

      return 0; // Maintain original order for unprioritized items
    });
    return sorted;
  }

  /// Gets the set of globally pinned product IDs for a staff member.
  static Future<Set<int>> getPinnedProducts(int userId) async {
    final prefs = await SharedPreferences.getInstance();
    final key = '$_pinnedPrefix$userId';
    final stringIds = prefs.getStringList(key) ?? [];
    return stringIds.map((s) => int.tryParse(s)).whereType<int>().toSet();
  }

  /// Toggles the pin status of a product globally for a staff member.
  static Future<bool> togglePinProduct(int userId, int productId) async {
    final prefs = await SharedPreferences.getInstance();
    final key = '$_pinnedPrefix$userId';
    final pinned = await getPinnedProducts(userId);
    
    bool isPinnedNow;
    if (pinned.contains(productId)) {
      pinned.remove(productId);
      isPinnedNow = false;
    } else {
      pinned.add(productId);
      isPinnedNow = true;
    }

    final stringIds = pinned.map((id) => id.toString()).toList();
    await prefs.setStringList(key, stringIds);
    return isPinnedNow;
  }

  /// Sorts a general list of products putting globally pinned ones at the top.
  static List<dynamic> sortGlobalProducts(
      Set<int> pinnedIds, List<dynamic> products) {
    if (pinnedIds.isEmpty) return products;

    final sorted = List<dynamic>.from(products);
    sorted.sort((a, b) {
      final idA = (a is Map) ? (a['id'] as int? ?? 0) : 0;
      final idB = (b is Map) ? (b['id'] as int? ?? 0) : 0;

      final isPinnedA = pinnedIds.contains(idA);
      final isPinnedB = pinnedIds.contains(idB);

      if (isPinnedA && isPinnedB) {
        return 0; // Maintain original order among pinned items
      }
      if (isPinnedA) return -1;
      if (isPinnedB) return 1;

      return 0; // Maintain original order among unpinned items
    });
    return sorted;
  }
}
