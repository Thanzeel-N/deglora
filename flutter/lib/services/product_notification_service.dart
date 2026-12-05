import '../core/network/api_client.dart';

class ProductNotificationService {
  Future<List> list() async {
    final response = await ApiClient.instance.get('/product-notifications/');
    final data = response.data;
    return data is List ? data : (data['results'] ?? []) as List;
  }
}
