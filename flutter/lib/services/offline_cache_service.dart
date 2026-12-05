import 'dart:convert';
import 'fieldwork_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Centralized offline cache for API JSON responses.
///
/// Uses SharedPreferences to store serialized JSON alongside a timestamp.
/// Typical usage:
/// ```dart
/// // Write
/// await OfflineCacheService.instance.put('products_list', jsonList);
/// // Read
/// final cached = await OfflineCacheService.instance.get('products_list');
/// ```
class OfflineCacheService {
  static OfflineCacheService? _instance;
  static OfflineCacheService get instance {
    _instance ??= OfflineCacheService._();
    return _instance!;
  }
  OfflineCacheService._();

  static const String _prefix = 'offline_cache_';
  static const String _tsPrefix = 'offline_cache_ts_';

  /// Default staleness threshold — 30 minutes.
  static const Duration defaultMaxAge = Duration(minutes: 30);

  // ── Read ──────────────────────────────────────────────────────────────

  /// Returns cached data for [key], or `null` if nothing is cached.
  Future<dynamic> get(String key) async {
    key = '${await FieldworkStore.requireOwner()}:$key';
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('$_prefix$key');
    if (raw == null) return null;
    try {
      return jsonDecode(raw);
    } catch (_) {
      return null;
    }
  }

  /// Returns cached data only if it is not older than [maxAge].
  Future<dynamic> getFresh(String key,
      {Duration maxAge = defaultMaxAge}) async {
    if (await isStaleAsync(key, maxAge: maxAge)) return null;
    return get(key);
  }

  // ── Write ─────────────────────────────────────────────────────────────

  /// Stores [data] (any JSON-serializable object) under [key].
  Future<void> put(String key, dynamic data) async {
    key = '${await FieldworkStore.requireOwner()}:$key';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('$_prefix$key', jsonEncode(data));
    await prefs.setInt(
        '$_tsPrefix$key', DateTime.now().millisecondsSinceEpoch);
  }

  // ── Stale-While-Revalidate (SWR) Pattern ─────────────────────────────────

  /// Implements Stale-While-Revalidate (SWR) for low-speed networks:
  /// 1. Instantly invokes [onData] with local cached data (0ms latency).
  /// 2. Performs [networkFetcher] asynchronously in background.
  /// 3. Updates local cache and invokes [onData] with fresh server data.
  Future<T?> fetchWithCache<T>({
    required String key,
    required Future<T> Function() networkFetcher,
    required void Function(T data, bool isFromCache) onData,
    T Function(dynamic raw)? parser,
  }) async {
    final rawCached = await get(key);
    if (rawCached != null) {
      try {
        final parsed = parser != null ? parser(rawCached) : (rawCached as T);
        onData(parsed, true);
      } catch (_) {}
    }

    try {
      final freshData = await networkFetcher();
      await put(key, freshData);
      onData(freshData, false);
      return freshData;
    } catch (e) {
      if (rawCached != null) {
        try {
          return parser != null ? parser(rawCached) : (rawCached as T);
        } catch (_) {}
      }
      rethrow;
    }
  }

  // ── Staleness ─────────────────────────────────────────────────────────

  /// Returns `true` if cached data for [key] is older than [maxAge],
  /// or if no timestamp exists.
  bool isStale(String key, {Duration maxAge = defaultMaxAge}) {
    // Synchronous check not possible with SharedPreferences —
    // use the async version instead.
    return false; // Fallback; prefer isStaleAsync.
  }

  /// Async staleness check.
  Future<bool> isStaleAsync(String key,
      {Duration maxAge = defaultMaxAge}) async {
    key = '${await FieldworkStore.requireOwner()}:$key';
    final prefs = await SharedPreferences.getInstance();
    final ts = prefs.getInt('$_tsPrefix$key');
    if (ts == null) return true;
    final cachedAt = DateTime.fromMillisecondsSinceEpoch(ts);
    return DateTime.now().difference(cachedAt) > maxAge;
  }

  /// Returns the DateTime when [key] was last cached, or `null`.
  Future<DateTime?> cachedAt(String key) async {
    key = '${await FieldworkStore.requireOwner()}:$key';
    final prefs = await SharedPreferences.getInstance();
    final ts = prefs.getInt('$_tsPrefix$key');
    if (ts == null) return null;
    return DateTime.fromMillisecondsSinceEpoch(ts);
  }

  // ── Removal ───────────────────────────────────────────────────────────

  /// Removes a single cached entry.
  Future<void> remove(String key) async {
    key = '${await FieldworkStore.requireOwner()}:$key';
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('$_prefix$key');
    await prefs.remove('$_tsPrefix$key');
  }

  /// Removes ALL offline cache entries (call on logout).
  Future<void> clearAll() async {
    final prefs = await SharedPreferences.getInstance();
    final keys = prefs.getKeys().where(
        (k) => k.startsWith(_prefix) || k.startsWith(_tsPrefix));
    for (final k in keys.toList()) {
      await prefs.remove(k);
    }
  }
}

// ── Convenience cache key constants ─────────────────────────────────────────

class CacheKeys {
  CacheKeys._();

  static const String productsList = 'products_list';
  static const String productsAll = 'products_all';
  static String doctor(int id) => 'doctor_$id';
  static String product(int id) => 'product_$id';
  static String doctorVisitProducts(int doctorId) =>
      'doctor_visit_products_$doctorId';
}
