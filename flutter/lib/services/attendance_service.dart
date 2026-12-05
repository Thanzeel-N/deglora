import 'package:dio/dio.dart';
import '../core/network/api_client.dart';

String leaveErrorMessage(Object error) {
  if (error is DioException) {
    final data = error.response?.data;
    if (data is Map && data.isNotEmpty) {
      if (data['detail'] is String) return data['detail'] as String;
      return data.entries
          .map((entry) =>
              '${entry.key}: ${entry.value is List ? (entry.value as List).join(', ') : entry.value}')
          .join('\n');
    }
  }
  return 'Unable to complete the leave request. Please try again.';
}

class AttendanceService {
  final Dio _dio = ApiClient.instance;

  Future<Map<String, dynamic>> list({Map<String, dynamic>? params}) async {
    final res = await _dio.get('/attendance/', queryParameters: params);
    final data = res.data;
    if (data is Map && data.containsKey('records')) {
      return {
        'records': data['records'] as List? ?? [],
        'summary': data['summary'] as Map<String, dynamic>? ?? {},
      };
    }
    return {'records': data is List ? data : [], 'summary': {}};
  }

  Future<dynamic> action(int id, Map<String, dynamic> data) async {
    final res = await _dio.post('/attendance/$id/action/', data: data);
    return res.data;
  }

  Future<dynamic> mark(Map<String, dynamic> data) async {
    final res = await _dio.post('/attendance/mark/', data: data);
    return res.data;
  }
}

class GovtHolidayService {
  final Dio _dio = ApiClient.instance;

  Future<List<Map<String, dynamic>>> list(
      {Map<String, dynamic>? params}) async {
    final res = await _dio.get('/govt-holidays/', queryParameters: params);
    final data = res.data;
    if (data is List) {
      return data.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    }
    return [];
  }

  Future<Map<String, dynamic>> create(Map<String, dynamic> data) async {
    final res = await _dio.post('/govt-holidays/', data: data);
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<void> delete(int id) async {
    await _dio.delete('/govt-holidays/$id/');
  }
}

class LeaveApplicationService {
  final Dio _dio = ApiClient.instance;

  Future<List> list({Map<String, dynamic>? params}) async {
    final res = await _dio.get('/leave-applications/', queryParameters: params);
    return res.data as List;
  }

  Future<dynamic> create(Map<String, dynamic> data) async {
    final res = await _dio.post('/leave-applications/create/', data: data);
    return res.data;
  }

  Future<dynamic> action(int id, Map<String, dynamic> data) async {
    final res = await _dio.post('/leave-applications/$id/action/', data: data);
    return res.data;
  }
}

class SalaryService {
  final Dio _dio = ApiClient.instance;

  Future<dynamic> list({Map<String, dynamic>? params}) async {
    final res = await _dio.get('/salary/', queryParameters: params);
    if (res.data is List) return res.data;
    return res.data['results'] ?? res.data;
  }

  Future<dynamic> calculate(Map<String, dynamic> data) async {
    final res = await _dio.post('/salary/calculate/', data: data);
    return res.data;
  }

  Future<dynamic> finalize(int id) async {
    final res = await _dio.post('/salary/$id/finalize/');
    return res.data;
  }
}
