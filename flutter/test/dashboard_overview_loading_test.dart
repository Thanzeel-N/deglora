import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fieldwork_app/core/constants/app_constants.dart';
import 'package:fieldwork_app/core/network/api_client.dart';
import 'package:fieldwork_app/core/storage/secure_storage.dart';
import 'package:fieldwork_app/core/theme/app_theme.dart';
import 'package:fieldwork_app/models/user_model.dart';
import 'package:fieldwork_app/providers/auth_provider.dart';
import 'package:fieldwork_app/providers/connectivity_provider.dart';
import 'package:fieldwork_app/providers/punch_provider.dart';
import 'package:fieldwork_app/screens/dashboard/dashboard_screen.dart';
import 'package:fieldwork_app/services/fieldwork_store.dart';
import 'offline_fieldwork_test.dart' show MemoryStore;

class _TestAuth extends AuthNotifier {
  @override
  AuthState build() => AuthState(
        isLoading: false,
        isAuthenticated: true,
        user: UserModel.fromJson(const {
          'id': 2,
          'username': 'demo_owner',
          'role': 'owner',
          'first_name': 'Demo',
          'last_name': 'Owner',
        }),
      );

  @override
  Future<void> refreshUser() async {}
}

class _TestPunch extends PunchNotifier {
  @override
  PunchState build() => const PunchState(isInitialized: true, isLoading: false);

  @override
  Future<void> loadActiveSession() async {}
}

class _CallbackAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions options) handler;

  _CallbackAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      handler(options);

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(Object? body, {int statusCode = 200}) =>
    ResponseBody.fromString(
      jsonEncode(body),
      statusCode,
      headers: const {
        Headers.contentTypeHeader: ['application/json'],
      },
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final sampleStats = <String, dynamic>{
    'role': 'owner',
    'total_staff': 5,
    'present_today': 3,
    'active_now': 2,
    'total_visits': 14,
    'sample_pending': 1,
    'overdue_doctors': 4,
    'supervisors': <dynamic>[],
  };

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({
      AppConstants.userKey: jsonEncode({'id': 2, 'role': 'owner'}),
      AppConstants.accessTokenKey: 'expired-access',
      AppConstants.refreshTokenKey: 'refresh-0',
    });
    SharedPreferences.setMockInitialValues({});
    FieldworkStore.storage = MemoryStore();
  });

  tearDown(() {
    ApiClient.instance.interceptors.clear();
  });

  test(
      'concurrent 401 requests refresh rotating token once and resolve dashboard stats',
      () async {
    var refreshCalls = 0;
    var activeAccess = 'access-1';
    var validRefresh = 'refresh-0';
    final seenAuthHeaders = <String, List<String?>>{};

    final dio = Dio(BaseOptions(baseUrl: 'https://example.test/api'));
    dio.httpClientAdapter = _CallbackAdapter((options) async {
      if (options.path.endsWith('/token/refresh/')) {
        refreshCalls++;
        final body = options.data as Map;
        if (body['refresh'] != validRefresh) {
          return _jsonResponse({'detail': 'Token is blacklisted'},
              statusCode: 401);
        }
        // Delay slightly so other 401 responses queue up behind the refresh.
        await Future<void>.delayed(const Duration(milliseconds: 25));
        validRefresh = 'refresh-1';
        return _jsonResponse({
          'access': activeAccess,
          'refresh': validRefresh,
        });
      }

      seenAuthHeaders
          .putIfAbsent(options.path, () => [])
          .add(options.headers['Authorization'] as String?);
      if (options.headers['Authorization'] != 'Bearer $activeAccess') {
        return _jsonResponse({'detail': 'Token expired'}, statusCode: 401);
      }
      if (options.path == '/dashboard-stats/') {
        return _jsonResponse(sampleStats);
      }
      return _jsonResponse([]);
    });
    ApiClient.attachDefaultInterceptors(dio);

    final results = await Future.wait([
      dio.get('/me/'),
      dio.get('/active-session/'),
      dio.get('/scheduled-visits/today/'),
      dio.get('/product-notifications/'),
      dio.get('/dashboard-stats/'),
    ]);

    expect(refreshCalls, 1);
    expect(results.every((r) => r.statusCode == 200), isTrue);
    expect(results.last.data, sampleStats);
    expect(
      seenAuthHeaders['/dashboard-stats/'],
      ['Bearer expired-access', 'Bearer access-1'],
    );
  });

  test(
      'retries failed 401 request with newer stored token even when concurrent refresh gets 401',
      () async {
    const newerAccess = 'access-rotated-elsewhere';
    final dio = Dio(BaseOptions(baseUrl: 'https://example.test/api'));
    dio.httpClientAdapter = _CallbackAdapter((options) async {
      if (options.path.endsWith('/token/refresh/')) {
        // Simulate another tab/isolate rotating the refresh token first.
        await SecureStorageService.write(
            AppConstants.accessTokenKey, newerAccess);
        return _jsonResponse({'detail': 'Token rotated'}, statusCode: 401);
      }
      if (options.headers['Authorization'] != 'Bearer $newerAccess') {
        return _jsonResponse({'detail': 'Expired'}, statusCode: 401);
      }
      return _jsonResponse(sampleStats);
    });
    ApiClient.attachDefaultInterceptors(dio);

    final res = await dio.get('/dashboard-stats/');
    expect(res.statusCode, 200);
    expect(res.data, sampleStats);
  });

  testWidgets(
      "Today's Overview recovers via automatic retry without manual refresh",
      (tester) async {
    var statsCalls = 0;
    ApiClient.instance.interceptors.clear();
    ApiClient.instance.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.path == '/dashboard-stats/') {
            statsCalls++;
            if (statsCalls == 1) {
              handler.reject(
                DioException(
                  requestOptions: options,
                  response: Response(requestOptions: options, statusCode: 500),
                  type: DioExceptionType.badResponse,
                ),
              );
              return;
            }
            handler.resolve(
                Response(requestOptions: options, data: sampleStats));
            return;
          }
          handler.resolve(Response(requestOptions: options, data: <dynamic>[]));
        },
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(_TestAuth.new),
          punchProvider.overrideWith(_TestPunch.new),
          isOnlineProvider.overrideWithValue(true),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: const DashboardScreen(),
        ),
      ),
    );

    await tester.pump();
    // Advance past the 900ms automatic retry timer.
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();

    expect(statsCalls, 2);
    expect(find.text("Today's Overview"), findsOneWidget);
    expect(find.text('Present'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    expect(find.text('14'), findsOneWidget);
  });

  testWidgets(
      "Today's Overview shows inline Retry card when initial load fails and preserves existing stats on later refresh error",
      (tester) async {
    var shouldFailStats = true;
    ApiClient.instance.interceptors.clear();
    ApiClient.instance.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.path == '/dashboard-stats/') {
            if (shouldFailStats) {
              handler.reject(
                DioException(
                  requestOptions: options,
                  type: DioExceptionType.connectionError,
                ),
              );
              return;
            }
            handler.resolve(
                Response(requestOptions: options, data: sampleStats));
            return;
          }
          handler.resolve(Response(requestOptions: options, data: <dynamic>[]));
        },
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(_TestAuth.new),
          punchProvider.overrideWith(_TestPunch.new),
          isOnlineProvider.overrideWithValue(true),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: const DashboardScreen(),
        ),
      ),
    );

    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();

    // Never hides Today's Overview silently on failure.
    expect(find.text("Today's Overview"), findsOneWidget);
    expect(find.text("Unable to load today's overview."), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);

    // Retry loads stats immediately.
    shouldFailStats = false;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('14'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);

    // A failing periodic/manual refresh preserves already-loaded metrics.
    shouldFailStats = true;
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(find.text("Today's Overview"), findsOneWidget);
    expect(find.text('14'), findsOneWidget);
  });

  testWidgets(
      "Today's Overview reloads automatically when connectivity returns online",
      (tester) async {
    final connectivity = StreamController<bool>.broadcast();
    addTearDown(connectivity.close);
    var online = false;

    ApiClient.instance.interceptors.clear();
    ApiClient.instance.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.path == '/dashboard-stats/') {
            if (!online) {
              handler.reject(
                DioException(
                  requestOptions: options,
                  type: DioExceptionType.connectionError,
                ),
              );
              return;
            }
            handler.resolve(
                Response(requestOptions: options, data: sampleStats));
            return;
          }
          handler.resolve(Response(requestOptions: options, data: <dynamic>[]));
        },
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(_TestAuth.new),
          punchProvider.overrideWith(_TestPunch.new),
          isOnlineProvider.overrideWith((ref) {
            final stream = ref.watch(connectivityProvider);
            return stream.when(
              data: (v) => v,
              loading: () => false,
              error: (_, __) => true,
            );
          }),
          connectivityProvider.overrideWith((ref) => connectivity.stream),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: const DashboardScreen(),
        ),
      ),
    );

    connectivity.add(false);
    await tester.pumpAndSettle();
    expect(find.text("Unable to load today's overview."), findsOneWidget);

    online = true;
    connectivity.add(true);
    await tester.pumpAndSettle();
    expect(find.text('14'), findsOneWidget);
    expect(find.text('Present'), findsOneWidget);
  });
}
