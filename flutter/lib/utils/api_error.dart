import 'package:dio/dio.dart';

/// Never render proxy/Django HTML or a server traceback inside the app.
String readableApiError(Object error) {
  if (error is DioException) {
    final response = error.response;
    if (response == null)
      return 'Could not connect. Check your connection and retry.';
    if (response.statusCode == 404) {
      return 'This feature is unavailable on the server. Ask the administrator to update the backend, then retry.';
    }
    if ((response.statusCode ?? 0) >= 500) {
      return 'The server could not complete the request. Please retry.';
    }
    final data = response.data;
    if (data is Map || data is List) {
      final message = data.toString();
      if (!message.contains('<') && message.length <= 400) return message;
    }
    if (response.statusCode == 403)
      return 'You do not have permission for this action.';
  }
  return 'Could not complete the request. Please retry.';
}
