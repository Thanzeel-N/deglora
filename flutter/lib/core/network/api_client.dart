import 'package:fieldwork_app/core/config/app_config.dart';
import 'package:dio/dio.dart';
import '../constants/app_constants.dart';
import '../storage/secure_storage.dart';
import '../../services/fieldwork_store.dart';

const String _productionUrl = AppConfig.apiUrl;

/// Resolves the API base URL based on the current platform / env.
Future<String> resolveApiUrl() async {
  // Override at build time via --dart-define=API_URL=http://...
  const envUrl = String.fromEnvironment('API_URL', defaultValue: '');
  if (envUrl.isNotEmpty) return envUrl;

  return _productionUrl;
}

/// Singleton Dio client with JWT auth + auto-refresh interceptor.
class ApiClient {
  ApiClient._();

  static Dio? _dio;
  static void Function()? onUnauthorized;

  /// Must be called once before using [instance] (e.g. in main).
  static Future<void> init() async {
    _dio ??= await _build();
  }

  static Dio get instance {
    if (_dio == null) {
      // Fallback: if init() timed out or failed, create Dio with production URL.
      final fallback = Dio(BaseOptions(
        baseUrl: _productionUrl,
        connectTimeout: const Duration(seconds: AppConstants.apiTimeoutSeconds),
        receiveTimeout: const Duration(seconds: AppConstants.apiTimeoutSeconds),
        headers: {'Content-Type': 'application/json'},
      ));
      fallback.interceptors.add(_RetryInterceptor(fallback));
      fallback.interceptors.add(_AuthInterceptor(fallback));
      _dio = fallback;
    }
    return _dio!;
  }

  static Future<Dio> _build() async {
    final baseUrl = await resolveApiUrl();
    final dio = Dio(BaseOptions(
      baseUrl: baseUrl,
      connectTimeout: const Duration(seconds: AppConstants.apiTimeoutSeconds),
      receiveTimeout: const Duration(seconds: AppConstants.apiTimeoutSeconds),
      headers: {'Content-Type': 'application/json'},
    ));

    dio.interceptors.add(_RetryInterceptor(dio));
    dio.interceptors.add(_AuthInterceptor(dio));
    return dio;
  }
}

class _AuthInterceptor extends QueuedInterceptor {
  final Dio _dio;
  bool _refreshing = false;

  _AuthInterceptor(this._dio);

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
    final token = await SecureStorageService.read(AppConstants.accessTokenKey);
    if (token != null) {
      options.headers['Authorization'] = 'Bearer $token';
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
    if (err.response?.statusCode == 401 && !_refreshing) {
      _refreshing = true;
      final refreshOwner = await FieldworkStore.ownerId();
      try {
        if (err.requestOptions.extra['owner_id'] != null &&
            err.requestOptions.extra['owner_id'] != refreshOwner) {
          handler.next(err);
          return;
        }
        final refresh =
            await SecureStorageService.read(AppConstants.refreshTokenKey);
        if (refresh != null) {
          final baseUrl = await resolveApiUrl();
          final res = await Dio(BaseOptions(
                  connectTimeout: const Duration(seconds: 10),
                  receiveTimeout: const Duration(seconds: 10)))
              .post(
            '$baseUrl/token/refresh/',
            data: {'refresh': refresh},
          );
          final data = (res.data is Map)
              ? Map<String, dynamic>.from(res.data as Map)
              : <String, dynamic>{};
          final newAccess = data['access'] as String;
          if (await FieldworkStore.ownerId() != refreshOwner) {
            handler.next(err);
            return;
          }
          await SecureStorageService.write(
              AppConstants.accessTokenKey, newAccess);

          // When rotation is enabled, backend may return a new refresh token.
          final rotatedRefresh = data['refresh'];
          if (rotatedRefresh is String && rotatedRefresh.isNotEmpty) {
            await SecureStorageService.write(
                AppConstants.refreshTokenKey, rotatedRefresh);
          }

          // Retry the original request with the new token.
          final opts = err.requestOptions;
          opts.headers['Authorization'] = 'Bearer $newAccess';
          if (opts.data is FormData) {
            opts.data = (opts.data as FormData).clone();
          }
          // Avoid re-entering this queued interceptor while its onError is running.
          final response = await Dio(_dio.options).fetch(opts);
          handler.resolve(response);
          return;
        }
      } catch (refreshError) {
        // Losing network while refreshing must not sign out an offline worker.
        if (refreshError is DioException &&
            (refreshError.response?.statusCode == 401 ||
                refreshError.response?.statusCode == 403)) {
          final latestToken =
              await SecureStorageService.read(AppConstants.accessTokenKey);
          final usedToken = err.requestOptions.headers['Authorization'];
          // Another isolate may be rotating the same token. Retain local work
          // and retry on the next sync instead of forcing an offline logout.
          if ('Bearer $latestToken' == usedToken) {
            err.requestOptions.extra['reauth_required'] = true;
          }
        }
      } finally {
        _refreshing = false;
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
