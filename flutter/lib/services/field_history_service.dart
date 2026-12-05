import '../core/network/api_client.dart';

class FieldHistoryService {
  Future<List<Map<String, dynamic>>> all(String path,
      {Map<String, dynamic>? params}) async {
    final rows = <Map<String, dynamic>>[];
    var number = 1;
    while (true) {
      final data = await page(path, params: {...?params, 'page': number});
      final batch = List<Map<String, dynamic>>.from(
          (data['results'] as List).map((r) => Map<String, dynamic>.from(r)));
      rows.addAll(batch);
      if (data['next'] == null) return rows;
      if (batch.isEmpty) throw StateError('Incomplete report response');
      number++;
    }
  }

  Future<void> configureHandover(int recipient, List<int> sources) async {
    await ApiClient.instance.post('/staff-handovers/configure/',
        data: {'recipient': recipient, 'sources': sources});
  }

  Future<Map<String, dynamic>> page(String path,
      {Map<String, dynamic>? params}) async {
    final response =
        await ApiClient.instance.get(path, queryParameters: params);
    final data = response.data;
    return data is List
        ? {'results': data, 'next': null, 'count': data.length}
        : Map<String, dynamic>.from(data);
  }

  Future<void> savePrescribing(Map<String, dynamic> data, {int? id}) async {
    if (id == null) {
      await ApiClient.instance.post('/doctor-prescribing/', data: data);
    } else {
      await ApiClient.instance.patch('/doctor-prescribing/$id/', data: data);
    }
  }

  Future<void> grant(int source, int recipient) async {
    await ApiClient.instance.post('/staff-handovers/',
        data: {'source': source, 'recipient': recipient});
  }

  Future<void> removePrescribing(int id) async {
    await ApiClient.instance.delete('/doctor-prescribing/$id/');
  }

  Future<void> revoke(int id) async {
    await ApiClient.instance.post('/staff-handovers/$id/revoke/');
  }
}
