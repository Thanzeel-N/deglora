import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fieldwork_app/core/network/api_client.dart';
import 'package:fieldwork_app/core/storage/secure_storage.dart';
import 'package:fieldwork_app/services/fieldwork_store.dart';
import 'package:fieldwork_app/services/work_storage_contract.dart';
import 'package:fieldwork_app/services/offline_draft_service.dart';
import 'package:fieldwork_app/services/offline_sync_service.dart';
import 'package:fieldwork_app/services/location_queue.dart';
import 'package:fieldwork_app/services/pending_punch_service.dart';
import 'package:fieldwork_app/services/punch_service.dart';
import 'package:fieldwork_app/services/visit_service.dart';

class MemoryStore implements WorkStorage {
  final records = <String, String>{};
  String key(int owner, String kind, String id) => '$owner/$kind/$id';
  @override
  Future<void> put(
          int owner, String kind, String id, Map<String, dynamic> data) async =>
      records[key(owner, kind, id)] = jsonEncode(data);
  @override
  Future<Map<String, dynamic>?> get(int owner, String kind, String id) async {
    final raw = records[key(owner, kind, id)];
    return raw == null ? null : Map<String, dynamic>.from(jsonDecode(raw));
  }

  @override
  Future<List<Map<String, dynamic>>> list(int owner, String kind) async =>
      records.entries
          .where((e) => e.key.startsWith('$owner/$kind/'))
          .map((e) => Map<String, dynamic>.from(jsonDecode(e.value)))
          .toList();
  @override
  Future<void> remove(int owner, String kind, String id) async {
    records.remove(key(owner, kind, id));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<RequestOptions> requests;
  late bool offline;
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({
      'user_data': jsonEncode({'id': 1}),
      'access_token': 'local-test'
    });
    SharedPreferences.setMockInitialValues({});
    FieldworkStore.storage = MemoryStore();
    await FieldworkStore.saveSession(1, {
      'id': 10,
      'punch_in_time': DateTime.now().toUtc().toIso8601String(),
      'punch_out_time': null
    });
    requests = [];
    offline = false;
    ApiClient.instance.interceptors.clear();
    ApiClient.instance.interceptors
        .add(InterceptorsWrapper(onRequest: (options, handler) {
      requests.add(options);
      if (offline) {
        handler.reject(DioException(
            requestOptions: options, type: DioExceptionType.connectionError));
        return;
      }
      dynamic data = {'id': 101};
      if (options.path == '/visits/' && options.method == 'GET') {
        final page = options.queryParameters['page'] as int;
        data = {
          'results': List.generate(
              page == 1 ? 100 : 5, (i) => {'id': (page - 1) * 100 + i}),
          'next': page == 1 ? '?page=2' : null
        };
      }
      if (options.path == '/location-log/batch/') {
        data = {
          'accepted_ids': [(options.data['points'] as List).first['client_id']],
          'rejected': []
        };
      }
      if (options.path == '/punch-out/') {
        data = {
          'id': 10,
          'punch_in_time': DateTime.now().toUtc().toIso8601String(),
          'punch_out_time': options.data['captured_at']
        };
      }
      handler.resolve(
          Response(requestOptions: options, data: data, statusCode: 200));
    }));
  });
  tearDown(() => ApiClient.instance.interceptors.clear());

  test('daily cutoff is exactly midnight IST, not the device timezone', () {
    final data = {'punch_in_time': '2026-10-23T03:00:00Z'};
    expect(
        FieldworkStore.midnightFor(data), DateTime.utc(2026, 10, 23, 18, 30));
    expect(
        FieldworkStore.sessionExpired(data,
            now: DateTime.utc(2026, 10, 23, 18, 29, 59)),
        isFalse);
    expect(
        FieldworkStore.sessionExpired(data,
            now: DateTime.utc(2026, 10, 23, 18, 30)),
        isTrue);
  });

  test('expired offline shift blocks new visits without deleting queued work',
      () async {
    final old = {'id': 10, 'punch_in_time': '2020-01-01T03:00:00Z'};
    await FieldworkStore.saveSession(1, old);
    await FieldworkStore.storage
        .put(1, 'visit', 'saved', {'notes': 'preserve'});
    await expectLater(FieldworkStore.requireActiveSession(1), throwsStateError);
    expect((await FieldworkStore.storage.list(1, 'visit')).single['notes'],
        'preserve');
    await LocationQueue.instance.capture(
        owner: 1,
        sessionId: 10,
        latitude: 10,
        longitude: 76,
        capturedAt: DateTime.now());
    expect(await FieldworkStore.storage.list(1, 'location'), isEmpty);
  });

  test('report fetches all 105 visits and uses cached report offline',
      () async {
    final service = VisitService();
    final pageSizes = <int>[];
    expect(
        (await service.list(onPage: (rows) => pageSizes.add(rows.length)))
            .length,
        105);
    expect(pageSizes, [100, 105]);
    expect(requests.length, 2);
    offline = true;
    expect((await service.list()).length, 105);
    expect(service.lastListFromCache, isTrue);
  });

  test('saved report appears before refresh starts and still refreshes all pages',
      () async {
    final service = VisitService();
    await service.list();
    requests.clear();
    final events = <String>[];
    final result = await service.list(onCached: (rows) {
      expect(requests, isEmpty);
      expect(rows.length, 105);
      events.add('cached');
    }, onPage: (rows) => events.add('page:${rows.length}'));
    expect(events, ['cached', 'page:100', 'page:105']);
    expect(result.length, 105);
    expect(service.lastListFromCache, isFalse);
  });

  test('cached preview respects account and cancellation boundaries', () async {
    final service = VisitService();
    await service.list();
    var previews = 0;
    final cancel = CancelToken()..cancel();
    await expectLater(service.list(cancelToken: cancel,
        onCached: (_) => previews++), throwsA(isA<DioException>()));
    await SecureStorageService.write('user_data', jsonEncode({'id': 2}));
    await service.list(onCached: (_) => previews++);
    expect(previews, 0);
  });

  test('visit is durable before upload and retains photo and original session',
      () async {
    offline = true;
    final synced = await VisitService().create(FormData.fromMap({
      'doctor': '5',
      'visit_time': '2026-10-20T04:00:00Z',
      'location_name': 'Clinic Road, Kozhikode',
      'image_proof': MultipartFile.fromBytes([1, 2, 3], filename: 'proof.jpg'),
    }));
    expect(synced, isFalse);
    final drafts = await OfflineDraftService.instance.getDrafts();
    expect(drafts.single['punch_session'], 10);
    expect(base64Decode(drafts.single['_imageBase64'] as String), [1, 2, 3]);
    offline = false;
    await OfflineSyncService.instance.syncPendingDrafts();
    expect(await OfflineDraftService.instance.getDrafts(), isEmpty);
    final form = requests.last.data as FormData;
    expect(form.fields.singleWhere((f) => f.key == 'client_id').value,
        drafts.single['_localId']);
    expect(form.files.single.value.filename, 'proof.jpg');
    expect(form.fields.singleWhere((f) => f.key == 'location_name').value,
        'Clinic Road, Kozhikode');
  });

  test('a partial report is displayed but never saved as a complete cache',
      () async {
    final service = VisitService();
    final sizes = <int>[];
    await expectLater(service.list(onPage: (rows) {
      sizes.add(rows.length);
      offline = true;
    }), throwsA(isA<DioException>()));
    expect(sizes, [100]);
    await expectLater(service.list(), throwsA(isA<DioException>()));
    expect(service.lastListFromCache, isFalse);
  });

  test('cancelled date request does not fall back to an old cached report',
      () async {
    final service = VisitService();
    await service.list();
    final cancel = CancelToken()..cancel('Date changed');
    await expectLater(
        service.list(cancelToken: cancel),
        throwsA(isA<DioException>()
            .having((e) => e.type, 'type', DioExceptionType.cancel)));
    expect(service.lastListFromCache, isFalse);
  });

  test('another account cannot see or upload saved visits', () async {
    await OfflineDraftService.instance.saveDraft({'doctor': 5});
    await SecureStorageService.write('user_data', jsonEncode({'id': 2}));
    expect(await OfflineDraftService.instance.getDrafts(), isEmpty);
    await OfflineSyncService.instance.syncPendingDrafts();
    expect(requests, isEmpty);
    expect((await FieldworkStore.storage.list(1, 'visit')).length, 1);
  });

  test('visits cannot be created before an online punch-in', () async {
    await FieldworkStore.storage.remove(1, 'session', 'active');
    expect(OfflineDraftService.instance.saveDraft({'doctor': 5}),
        throwsStateError);
  });

  test('failed active-session request is an error, never a signed-out shift',
      () async {
    offline = true;
    expect(PunchService().activeSession(), throwsA(isA<DioException>()));
    expect((await FieldworkStore.session(1))?['id'], 10);
  });

  test('offline punch-out is retained until server acknowledgement', () async {
    await PendingPunchService.instance.savePunchOut(1);
    final event = (await FieldworkStore.storage.list(1, 'punchout')).single;
    expect((await FieldworkStore.session(1))?['punch_out_time'],
        event['captured_at']);
    offline = true;
    await expectLater(
        PendingPunchService.instance.sync(), throwsA(isA<DioException>()));
    expect((await FieldworkStore.storage.list(1, 'punchout')).length, 1);
    offline = false;
    await PendingPunchService.instance.sync();
    expect(await FieldworkStore.storage.list(1, 'punchout'), isEmpty);
    expect(requests.last.data['captured_at'], event['captured_at']);
  });

  test('GPS retains capture time and only deletes acknowledged points',
      () async {
    final time = DateTime.utc(2026, 10, 20, 4);
    for (var i = 0; i < 2; i++) {
      await LocationQueue.instance.capture(
          owner: 1,
          sessionId: 10,
          latitude: 10,
          longitude: 76 + i * 0.001,
          capturedAt: time.add(Duration(seconds: i * 15)));
    }
    offline = true;
    await expectLater(
        LocationQueue.instance.sync(), throwsA(isA<DioException>()));
    expect((await FieldworkStore.storage.list(1, 'location')).length, 2);
    offline = false;
    await LocationQueue.instance.sync();
    expect((await FieldworkStore.storage.list(1, 'location')).length, 1);
    expect(
        requests.last.data['points'][0]['timestamp'], time.toIso8601String());
  });
}
