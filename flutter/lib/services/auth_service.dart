import 'package:dio/dio.dart';
import '../core/network/api_client.dart';

class AuthService {
  final Dio _dio = ApiClient.instance;

  Future<Map<String, dynamic>> login(
    String username,
    String password, {
    bool rememberMe = false,
  }) async {
    final res = await _dio.post('/login/', data: {
      'username': username,
      'password': password,
      'remember_me': rememberMe,
    });
    return res.data as Map<String, dynamic>;
  }

  Future<void> logout(String refresh) async {
    await _dio.post('/logout/', data: {'refresh': refresh});
  }

  Future<Map<String, dynamic>> me() async {
    final res = await _dio.get('/me/');
    return res.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> refreshToken(String refresh) async {
    final res = await _dio.post('/token/refresh/', data: {'refresh': refresh});
    return res.data as Map<String, dynamic>;
  }

  Future<List> pendingStaff() async {
    final res = await _dio.get('/pending-staff/');
    return res.data as List;
  }

  Future<void> approveStaff(int staffId, String action) async {
    await _dio.post('/approve-staff/$staffId/', data: {'action': action});
  }

  Future<Map<String, dynamic>> createStaff(Map<String, dynamic> data) async {
    final res = await _dio.post('/staff/', data: data);
    return res.data as Map<String, dynamic>;
  }

  Future<List<Map<String, dynamic>>> listStaff() async {
    final all = <Map<String, dynamic>>[];
    String? nextPath = '/staff/?page_size=1000';

    while (nextPath != null) {
      final res = await _dio.get(nextPath);
      final raw = res.data;

      if (raw is List) {
        all.addAll(raw.map((e) => Map<String, dynamic>.from(e as Map)));
        break;
      }

      if (raw is! Map) break;

      final dynamic results = raw['results'] ?? raw['data'] ?? raw['items'] ?? const [];
      if (results is List) {
        all.addAll(results.map((e) => Map<String, dynamic>.from(e as Map)));
      }

      final dynamic next = raw['next'];
      if (next is String && next.isNotEmpty) {
        final uri = Uri.tryParse(next);
        if (uri != null && uri.hasScheme) {
          nextPath = uri.path + (uri.hasQuery ? '?${uri.query}' : '');
        } else {
          nextPath = next;
        }
      } else {
        nextPath = null;
      }
    }

    return all;
  }
}
