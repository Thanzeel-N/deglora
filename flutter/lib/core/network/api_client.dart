import 'dart:async';
import 'package:fieldwork_app/core/config/app_config.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../constants/app_constants.dart';
import '../storage/secure_storage.dart';
import '../../services/fieldwork_store.dart';

const String _productionUrl = AppConfig.apiUrl;

String _resolveApiUrlSync() {
  // Override at build time via --dart-define=API_URL=http://...
  const envUrl = String.fromEnvironment('API_URL', defaultValue: '');
  if (envUrl.isNotEmpty) return envUrl;

  return _productionUrl;
}

/// Resolves the API base URL based on the current platform / env.
Future<String> resolveApiUrl() async => _resolveApiUrlSync();

/// Singleton Dio client with JWT auth + auto-refresh interceptor.
class ApiClient {
  ApiClient._();

  static Dio? _dio;
  static void Function()? onUnauthorized;

  /// Must be called once before using [instance] (e.g. in main).
  static Future<void> init() async {
    _dio ??= _buildSync();
  }

  static Dio get instance => _dio ??= _buildSync();

  static Dio _buildSync() {
    final dio = Dio(BaseOptions(
      baseUrl: _resolveApiUrlSync(),
      connectTimeout: const Duration(seconds: AppConstants.apiTimeoutSeconds),
      receiveTimeout: const Duration(seconds: AppConstants.apiTimeoutSeconds),
      headers: {'Content-Type': 'application/json'},
    ));
    attachDefaultInterceptors(dio);
    return dio;
  }

  /// Attaches default retry and JWT auth-refresh interceptors to [dio].
  @visibleForTesting
  static void attachDefaultInterceptors(Dio dio) {
    dio.interceptors.add(_RetryInterceptor(dio));
    dio.interceptors.add(_AuthInterceptor(dio));
  }
}

class _AuthInterceptor extends QueuedInterceptor {
  final Dio _dio;
  Future<String?>? _refreshFuture;

  _AuthInterceptor(this._dio);

  static bool _isAuthEndpoint(RequestOptions options) =>
      options.path.endsWith('/login/') ||
      options.path.endsWith('/token/refresh/');

  static Map<String, dynamic> _cloneExtra(Map<String, dynamic> extra) =>
      Map<String, dynamic>.from(extra);

  Dio _bypassDio() {
    final bypass = Dio(_dio.options);
    bypass.httpClientAdapter = _dio.httpClientAdapter;
    return bypass;
  }

  Future<Response<dynamic>> _retryRequest(
    RequestOptions source,
    String accessToken,
  ) {
    final opts = source.copyWith(
      headers: {
        ...source.headers,
        'Authorization': 'Bearer $accessToken',
      },
      data: source.data is FormData
          ? (source.data as FormData).clone()
          : source.data,
      extra: {
        ..._cloneExtra(source.extra),
        '_auth_retried': true,
      },
    );
    return _bypassDio().fetch(opts);
  }

  Future<String?> _coalescedRefresh(
    RequestOptions failedRequest,
    String? usedToken,
  ) {
    final existing = _refreshFuture;
    if (existing != null) return existing;

    final future = _performTokenRefresh(failedRequest, usedToken)
        .whenComplete(() => _refreshFuture = null);
    _refreshFuture = future;
    return future;
  }

  Future<String?> _performTokenRefresh(
    RequestOptions failedRequest,
    String? usedToken,
  ) async {
    final refreshOwner = await FieldworkStore.ownerId();
    try {
      if (failedRequest.extra['owner_id'] != null &&
          failedRequest.extra['owner_id'] != refreshOwner) {
        return null;
      }

      // Another queued request or isolate may have already updated the token.
      final currentAccess =
          await SecureStorageService.read(AppConstants.accessTokenKey);
      if (currentAccess != null &&
          currentAccess.isNotEmpty &&
          'Bearer $currentAccess' != usedToken) {
        return currentAccess;
      }

      final refresh =
          await SecureStorageService.read(AppConstants.refreshTokenKey);
      if (refresh == null || refresh.isEmpty) {
        return null;
      }

      final refreshDio = Dio(BaseOptions(
        baseUrl: _dio.options.baseUrl,
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 10),
        headers: {'Content-Type': 'application/json'},
      ))
        ..httpClientAdapter = _dio.httpClientAdapter;

      final res = await refreshDio.post(
        '/token/refresh/',
        data: {'refresh': refresh},
      );
      final data = (res.data is Map)
          ? Map<String, dynamic>.from(res.data as Map)
          : <String, dynamic>{};
      final newAccess = data['access'];
      if (newAccess is! String || newAccess.isEmpty) {
        return null;
      }
      if (await FieldworkStore.ownerId() != refreshOwner) {
        return null;
      }
      await SecureStorageService.write(AppConstants.accessTokenKey, newAccess);

      // When rotation is enabled, backend may return a new refresh token.
      final rotatedRefresh = data['refresh'];
      if (rotatedRefresh is String && rotatedRefresh.isNotEmpty) {
        await SecureStorageService.write(
            AppConstants.refreshTokenKey, rotatedRefresh);
      }
      return newAccess;
    } catch (refreshError) {
      // Losing network while refreshing must not sign out an offline worker.
      if (refreshError is DioException &&
          (refreshError.response?.statusCode == 401 ||
              refreshError.response?.statusCode == 403)) {
        final latestToken =
            await SecureStorageService.read(AppConstants.accessTokenKey);
        // Another isolate or tab may be rotating the same token concurrently.
        // If storage now has a newer token, reuse it instead of failing.
        if (latestToken != null &&
            latestToken.isNotEmpty &&
            'Bearer $latestToken' != usedToken) {
          return latestToken;
        }
        // Retain local work and retry on next sync instead of forced logout.
        failedRequest.extra['reauth_required'] = true;
      }
      return null;
    }
  }

  @override
  Future<void> onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    final expectedOwner = options.extra['owner_id'];
    if (expectedOwner != null &&
        await FieldworkStore.ownerId() != expectedOwner) {
      handler.reject(DioException(
          requestOptions: options,
          type: DioExceptionType.cancel,
          message: 'Account changed'));
      return;
    }

    if (_isAuthEndpoint(options)) {
      options.headers.remove('Authorization');
    } else {
      final inFlightRefresh = _refreshFuture;
      if (inFlightRefresh != null) {
        await inFlightRefresh.catchError((_) => null);
      }
      final token =
          await SecureStorageService.read(AppConstants.accessTokenKey);
      if (token != null && token.isNotEmpty) {
        options.headers['Authorization'] = 'Bearer $token';
      }
    }

    // For multipart data Dio sets the correct Content-Type automatically.
    if (options.data is FormData) {
      options.headers.remove('Content-Type');
    }

    handler.next(options);
  }

  @override
  Future<void> onError(
    DioException err,
    ErrorInterceptorHandler handler,
  ) async {
    final alreadyRetried = err.requestOptions.extra['_auth_retried'] == true;
    if (err.response?.statusCode == 401 &&
        !alreadyRetried &&
        !_isAuthEndpoint(err.requestOptions)) {
      final usedToken = err.requestOptions.headers['Authorization'] as String?;

      // If another request already rotated tokens while this request was queued,
      // reuse the stored token directly instead of issuing a duplicate refresh.
      final latestToken =
          await SecureStorageService.read(AppConstants.accessTokenKey);
      String? tokenToRetry;
      if (latestToken != null &&
          latestToken.isNotEmpty &&
          'Bearer $latestToken' != usedToken) {
        tokenToRetry = latestToken;
      } else {
        tokenToRetry = await _coalescedRefresh(err.requestOptions, usedToken);
      }

      if (tokenToRetry != null && tokenToRetry.isNotEmpty) {
        try {
          final response = await _retryRequest(err.requestOptions, tokenToRetry);
          handler.resolve(response);
          return;
        } on DioException catch (retryErr) {
          handler.next(retryErr);
          return;
        }
      }
    }
    handler.next(err);
  }
}

/// Automatically retries requests that fail due to transient network drops / timeouts
/// on low-speed connections (up to 3 retries with exponential backoff).
class _RetryInterceptor extends Interceptor {
  final Dio _dio;
  static const int _maxRetries = 3;

  _RetryInterceptor(this._dio);

  @override
  Future<void> onError(
    DioException err,
    ErrorInterceptorHandler handler,
  ) async {
    final isNetworkTimeout = err.type == DioExceptionType.connectionTimeout ||
        err.type == DioExceptionType.receiveTimeout ||
        err.type == DioExceptionType.sendTimeout ||
        err.type == DioExceptionType.connectionError;

    if (isNetworkTimeout && err.requestOptions.extra['no_retry'] != true) {
      final retries = (err.requestOptions.extra['retry_count'] as int? ?? 0);
      if (retries < _maxRetries) {
        final nextRetry = retries + 1;
        err.requestOptions.extra['retry_count'] = nextRetry;

        // Exponential backoff delay: 1s, 2s, 4s
        final delaySeconds = 1 << (nextRetry - 1);
        await Future.delayed(Duration(seconds: delaySeconds));

        try {
          if (err.requestOptions.data is FormData) {
            err.requestOptions.data =
                (err.requestOptions.data as FormData).clone();
          }
          final response = await _dio.fetch(err.requestOptions);
          handler.resolve(response);
          return;
        } catch (retryErr) {
          if (retryErr is DioException) {
            handler.next(retryErr);
            return;
          }
        }
      }
    }
    handler.next(err);
  }
}
