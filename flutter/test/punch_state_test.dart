import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fieldwork_app/core/network/api_client.dart';
import 'package:fieldwork_app/models/user_model.dart';
import 'package:fieldwork_app/providers/auth_provider.dart';
import 'package:fieldwork_app/providers/punch_provider.dart';
import 'package:fieldwork_app/services/fieldwork_store.dart';
import 'package:fieldwork_app/services/punch_service.dart';
import 'offline_fieldwork_test.dart' show MemoryStore;

Map<String, dynamic> session(int id) => {
      'id': id,
      'punch_in_time': DateTime.now().toUtc().toIso8601String(),
      'punch_out_time': null,
    };

class _Auth extends AuthNotifier {
  @override
  AuthState build() => const AuthState(
      user: UserModel(id: 1, username: 'staff'),
      isLoading: false,
      isAuthenticated: true);
  void switchUser() => state = const AuthState(
      user: UserModel(id: 2, username: 'next'),
      isLoading: false,
      isAuthenticated: true);
}

class _Punch extends PunchNotifier {
  @override
  void startTracking() {}
  @override
  Future<void> stopTracking() async {}
}

class _Service extends PunchService {
  final answers = <Future<Map<String, dynamic>?> Function()>[];
  Map<String, dynamic>? current;
  int calls = 0;
  @override
  Future<Map<String, dynamic>?> activeSession() async {
    calls++;
    return answers.isEmpty ? current : await answers.removeAt(0)();
  }

  @override
  Future<Map<String, dynamic>> punchIn(
      {required double? latitude, required double? longitude}) async {
    current = session(20);
    return current!;
  }
}

class _FailingStore extends MemoryStore {
  bool failReads = true;
  @override
  Future<Map<String, dynamic>?> get(int owner, String kind, String id) async {
    if (failReads) throw StateError('database unavailable');
    return super.get(owner, kind, id);
  }
}

Future<void> until(bool Function() condition) async {
  for (var i = 0; i < 100; i++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  fail('State did not settle');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Service service;
  late ProviderContainer container;
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({
      'user_data': jsonEncode({'id': 1}),
      'access_token': 'test'
    });
    SharedPreferences.setMockInitialValues({});
    FieldworkStore.storage = MemoryStore();
    service = _Service();
    ApiClient.instance.interceptors.clear();
    ApiClient.instance.interceptors
        .add(InterceptorsWrapper(onRequest: (options, handler) {
      dynamic data = <dynamic>[];
      if (options.path == '/punch-out/') {
        service.current = null;
        data = {
          ...session(options.data['punch_session']),
          'punch_out_time': options.data['captured_at']
        };
      }
      handler.resolve(Response(requestOptions: options, data: data));
    }));
    container = ProviderContainer(overrides: [
      authProvider.overrideWith(_Auth.new),
      punchProvider.overrideWith(_Punch.new),
      punchServiceProvider.overrideWithValue(service)
    ]);
  });
  tearDown(() {
    container.dispose();
  });

  test('cold start remains unknown until server confirms no active shift',
      () async {
    final response = Completer<Map<String, dynamic>?>();
    service.answers.add(() => response.future);
    final initial = container.read(punchProvider);
    expect(initial.isInitialized, isFalse);
    expect(initial.isLoading, isTrue);
    await until(() => service.calls == 1);
    expect(container.read(punchProvider).isInitialized, isFalse);
    response.complete(null);
    await until(() => container.read(punchProvider).isInitialized);
    expect(container.read(punchProvider).activeSession, isNull);
  });

  test('local storage failure is reported honestly and retry recovers',
      () async {
    final store = _FailingStore();
    FieldworkStore.storage = store;
    container.read(punchProvider);
    await until(() => container.read(punchProvider).statusError != null);
    expect(service.calls, 0);
    expect(container.read(punchProvider).statusError,
        contains('saved punch data'));
    expect(container.read(punchProvider).isInitialized, isFalse);
    store.failReads = false;
    await container.read(punchProvider.notifier).loadActiveSession();
    expect(service.calls, 1);
    expect(container.read(punchProvider).statusError, isNull);
    expect(container.read(punchProvider).syncMessage, isNull);
    expect(container.read(punchProvider).isInitialized, isTrue);
  });

  for (final code in [401, 403, 500]) {
    test('HTTP $code is not mislabeled as missing internet', () async {
      final request = RequestOptions(path: '/active-session/');
      service.answers.add(() async => throw DioException(
          requestOptions: request,
          type: DioExceptionType.badResponse,
          response: Response(requestOptions: request, statusCode: code)));
      container.read(punchProvider);
      await until(() => container.read(punchProvider).statusError != null);
      final message = container.read(punchProvider).statusError!;
      expect(
          message,
          contains(code == 401
              ? 'Sign in again'
              : code == 403
                  ? 'administrator'
                  : 'HTTP 500'));
      expect(container.read(punchProvider).isInitialized, isFalse);
      await container.read(punchProvider.notifier).loadActiveSession();
      expect(container.read(punchProvider).statusError, isNull);
      expect(container.read(punchProvider).isInitialized, isTrue);
    });
  }

  test('cached shift is restored before a slow or failed status request',
      () async {
    await FieldworkStore.saveSession(1, session(10));
    final response = Completer<Map<String, dynamic>?>();
    service.answers.add(() => response.future);
    container.read(punchProvider);
    await until(() => service.calls == 1);
    expect(container.read(punchProvider).activeSession?.id, 10);
    expect(container.read(punchProvider).isInitialized, isTrue);
    response.completeError(StateError('offline'));
    await until(() => container.read(punchProvider).syncMessage != null);
    expect(container.read(punchProvider).activeSession?.id, 10);
  });

  test(
      'yesterday cached shift stays closed offline and after a stale server reply',
      () async {
    final old = {
      ...session(10),
      'punch_in_time': DateTime.now()
          .toUtc()
          .subtract(const Duration(days: 1))
          .toIso8601String()
    };
    await FieldworkStore.saveSession(1, old);
    service.answers.add(() async => throw StateError('offline'));
    container.read(punchProvider);
    await until(() => container.read(punchProvider).syncMessage != null);
    expect(container.read(punchProvider).isInitialized, isTrue);
    expect(container.read(punchProvider).activeSession, isNull);
    service.current = old;
    await container.read(punchProvider.notifier).loadActiveSession();
    expect(container.read(punchProvider).activeSession, isNull);
  });

  test('late empty refresh cannot erase a newer successful punch-in', () async {
    final oldResponse = Completer<Map<String, dynamic>?>();
    service.answers.add(() => oldResponse.future);
    container.read(punchProvider);
    await until(() => service.calls == 1);
    await container
        .read(punchProvider.notifier)
        .punchIn(latitude: null, longitude: null);
    oldResponse.complete(null);
    await until(() =>
        service.calls >= 2 &&
        container.read(punchProvider).activeSession?.id == 20);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(container.read(punchProvider).activeSession?.id, 20);
    expect((await FieldworkStore.session(1))?['id'], 20);
  });

  test('late open refresh cannot undo a locally saved punch-out', () async {
    await FieldworkStore.saveSession(1, session(10));
    final oldResponse = Completer<Map<String, dynamic>?>();
    service.answers.add(() => oldResponse.future);
    container.read(punchProvider);
    await until(() => service.calls == 1);
    await container.read(punchProvider.notifier).punchOut();
    oldResponse.complete(session(10));
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(container.read(punchProvider).activeSession, isNull);
    expect((await FieldworkStore.session(1))?['punch_out_time'], isNotNull);
  });

  test(
      'switching staff starts a new refresh without accepting old staff response',
      () async {
    final oldResponse = Completer<Map<String, dynamic>?>();
    service.answers.add(() => oldResponse.future);
    container.read(punchProvider);
    await until(() => service.calls == 1);
    await FieldworkStore.saveSession(2, session(30));
    service.current = session(30);
    (container.read(authProvider.notifier) as _Auth).switchUser();
    container.read(punchProvider);
    await until(() => service.calls == 2);
    oldResponse.complete(session(10));
    await until(() => container.read(punchProvider).activeSession?.id == 30);
    expect(container.read(punchProvider).activeSession?.id, 30);
  });

  test('empty HTTP active-session response means no shift', () async {
    ApiClient.instance.interceptors.clear();
    ApiClient.instance.interceptors
        .add(InterceptorsWrapper(onRequest: (options, handler) {
      handler.resolve(Response(requestOptions: options, data: ''));
    }));
    expect(await PunchService().activeSession(), isNull);
  });
}
