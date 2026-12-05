import 'package:dio/dio.dart';
import '../core/network/api_client.dart';

class HospitalService {
  Dio get _dio => ApiClient.instance;

  Future<Map<String, dynamic>> search({String? q, int? page, int pageSize = 30}) async {
    final response = await _dio.get('/hospitals/', queryParameters: {
      if (q != null && q.isNotEmpty) 'search': q,
      if (page != null) 'page': page,
      'page_size': pageSize,
    });
    return response.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> get(int id) async {
    final response = await _dio.get('/hospitals/$id/');
    return response.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> create(Map<String, dynamic> data) async {
    final response = await _dio.post('/hospitals/', data: data);
    return response.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> update(int id, Map<String, dynamic> data) async {
    final response = await _dio.patch('/hospitals/$id/', data: data);
    return response.data as Map<String, dynamic>;
  }

  Future<void> delete(int id) async {
    await _dio.delete('/hospitals/$id/');
  }

  Future<List<Map<String, dynamic>>> list() async {
    final response = await _dio.get('/hospitals/', queryParameters: {'page_size': 1000});
    final data = response.data;
    final items = data is List ? data : ((data['results'] ?? []) as List);
    return items.cast<Map<String, dynamic>>();
  }

  Future<List<dynamic>> getProducts(int id) async {
    final response = await _dio.get('/hospitals/$id/products/');
    final data = response.data;
    return data is List ? data : ((data['results'] ?? []) as List);
  }

  Future<void> addProduct(int hospitalId, int productId) async {
    await _dio.post('/hospitals/$hospitalId/products/', data: {'product_id': productId});
  }

  Future<void> removeProduct(int hospitalId, int productId) async {
    await _dio.delete('/hospitals/$hospitalId/products/', data: {'product_id': productId});
  }
}
