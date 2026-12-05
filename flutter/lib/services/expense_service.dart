import 'package:dio/dio.dart';
import '../core/network/api_client.dart';

class ExpenseService {
  Dio get _dio => ApiClient.instance;

  Future<List> listClaims({Map<String, dynamic>? params}) async {
    final response =
        await _dio.get('/expense-claims/', queryParameters: params);
    final data = response.data;
    return data is List ? data : (data['results'] ?? []) as List;
  }

  Future<Map<String, dynamic>?> summary(
      {Map<String, dynamic>? params}) async {
    final response =
        await _dio.get('/expense-summary/', queryParameters: params);
    return response.data as Map<String, dynamic>?;
  }

  Future<void> claimAction(int id, Map<String, dynamic> data) async {
    await _dio.post('/expense-claims/$id/action/', data: data);
  }

  Future<List> listCategories() async {
    final response = await _dio.get('/expense-categories/');
    final data = response.data;
    return data is List ? data : (data['results'] ?? []) as List;
  }

  Future<Map<String, dynamic>> createCategory(Map<String, dynamic> data) async {
    final response = await _dio.post('/expense-categories/', data: data);
    return response.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> updateCategory(int id, Map<String, dynamic> data) async {
    final response = await _dio.patch('/expense-categories/$id/', data: data);
    return response.data as Map<String, dynamic>;
  }

  Future<void> deleteCategory(int id) async {
    await _dio.delete('/expense-categories/$id/');
  }

  Future<void> createClaimMulti(Map<String, dynamic> data) async {
    await _dio.post('/expense-claims/create/', data: data);
  }

  Future<void> updateClaimMulti(int id, Map<String, dynamic> data) async {
    await _dio.patch('/expense-claims/$id/update/', data: data);
  }

  Future<void> createClaimMultipartMulti({
    required String date,
    required String remarks,
    required List<dynamic> items,
  }) async {
    final formData = FormData.fromMap({
      'date': date,
      'remarks': remarks,
      'items_count': items.length,
    });
    for (int i = 0; i < items.length; i++) {
      final item = items[i];
      formData.fields
        ..add(MapEntry('items[$i][category_id]', item.categoryId?.toString() ?? ''))
        ..add(MapEntry('items[$i][quantity]', item.quantity.toString()))
        ..add(MapEntry('items[$i][amount]', item.amount.toString()))
        ..add(MapEntry('items[$i][description]', item.description ?? ''));
      final bytes = item.receiptBytes as dynamic;
      final path = item.receiptPath as String?;
      final name = (item.receiptName as String?) ?? 'receipt_$i.jpg';
      if (bytes != null) {
        formData.files.add(MapEntry(
          'items[$i][receipt_image]',
          MultipartFile.fromBytes(bytes, filename: name),
        ));
      } else if (path != null && path.isNotEmpty) {
        formData.files.add(MapEntry(
          'items[$i][receipt_image]',
          await MultipartFile.fromFile(path, filename: name),
        ));
      }
    }
    await _dio.post('/expense-claims/create-multipart/', data: formData);
  }
}
