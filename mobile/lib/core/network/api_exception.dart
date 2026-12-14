import 'package:dio/dio.dart';

/// Every failed call to the backend becomes one of these, so screens never see a raw network
/// error. Decisions are made on [code] (stable, from the backend's error format
/// `{"error": {"code", "message", "details"}}`), never on [message] (text for people) or status.
class ApiException implements Exception {
  const ApiException({
    required this.code,
    required this.message,
    this.status,
    this.details,
    this.requestId,
  });

  /// Machine-readable: a backend code ("invalid_credentials", "photo_refused"...) or one of the
  /// app's own codes below.
  final String code;

  /// What to show the user. The backend's message, or the app's for the codes below.
  final String message;

  /// HTTP status, or null when no answer arrived at all.
  final int? status;

  /// Extra data of the backend's error, e.g. {"attempts_left": 3} or {"problems": [...]}.
  final Object? details;

  /// The backend's X-Request-ID: shown on the error screen so the request can be found in the log.
  final String? requestId;

  // the app's own codes, for failures where the backend said nothing
  static const networkUnavailable = 'network_unavailable';
  static const timeout = 'timeout';
  static const cancelled = 'cancelled';
  static const insecureConnection = 'insecure_connection';
  static const unexpectedResponse = 'unexpected_response';

  /// The backend is not running: the laptop server (Phase 6) is reached through ngrok's tunnel,
  /// and when it is off ngrok answers in its place (404 ERR_NGROK_3200 "endpoint offline", or 502
  /// ERR_NGROK_8012 when the tunnel is open but the backend stopped).
  static const serverOffline = 'server_offline';

  /// No answer from the backend (no internet, server off, timeout): the same request may simply
  /// be tried again. Never a reason to log the user out.
  bool get isConnectionProblem =>
      code == networkUnavailable ||
      code == timeout ||
      code == insecureConnection ||
      code == serverOffline;

  /// The phone's internet works but our server does not answer: notes that say "check your
  /// internet" must show [message] instead.
  bool get isServerOffline => code == serverOffline;

  /// The title of a page that could not be loaded because of this failure.
  String get problemTitle => code == serverOffline
      ? 'Server offline'
      : isConnectionProblem
      ? 'No connection'
      : 'Something went wrong';

  /// A `details` value of the backend's error, e.g. `ex.detail('attempts_left')`.
  Object? detail(String key) {
    final d = details;
    return d is Map<String, dynamic> ? d[key] : null;
  }

  @override
  String toString() =>
      'ApiException($code, status: $status, request: $requestId)';

  /// The same codes the backend gives a plain HTTP error (app/middleware/error_handlers.py), for
  /// answers that do not carry the error format (e.g. a proxy's page).
  static const _codesByStatus = {
    400: 'bad_request',
    401: 'unauthorized',
    403: 'forbidden',
    404: 'not_found',
    405: 'method_not_allowed',
    409: 'conflict',
    422: 'validation_error',
    429: 'too_many_requests',
    500: 'internal_error',
    502: 'service_unavailable',
    503: 'service_unavailable',
    504: 'timeout',
  };

  static const _genericMessage = 'Something went wrong. Please try again.';

  factory ApiException.fromDio(DioException error) {
    // already decided by an interceptor (e.g. the session ended during a refresh)
    final carried = error.error;
    if (carried is ApiException) return carried;
    final response = error.response;
    if (response != null) return ApiException.fromResponse(response);
    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.transformTimeout:
        return const ApiException(
          code: timeout,
          message: 'The server is taking too long to answer. Please try again.',
        );
      case DioExceptionType.cancel:
        return const ApiException(code: cancelled, message: 'Cancelled.');
      case DioExceptionType.badCertificate:
        return const ApiException(
          code: insecureConnection,
          message: 'The connection is not secure, so it was stopped.',
        );
      case DioExceptionType.connectionError:
      case DioExceptionType.unknown:
      case DioExceptionType.badResponse:
        return const ApiException(
          code: networkUnavailable,
          message:
              'No connection to SkinCare. Check your internet and try again.',
        );
    }
  }

  /// An answer with an error status: the backend's error format when it is there, otherwise a
  /// generic message (an HTML error page is never shown to the user).
  factory ApiException.fromResponse(Response<dynamic> response) {
    final status = response.statusCode;
    // ngrok's own error page: our backend never answered (it is off or stopped)
    if (response.headers.value('ngrok-error-code') != null) {
      return ApiException(
        code: serverOffline,
        message: "The SkinCare server isn't running right now. Please try again later.",
        status: status,
      );
    }
    final requestId = response.headers.value('x-request-id');
    final body = response.data;
    if (body is Map<String, dynamic>) {
      final error = body['error'];
      if (error is Map<String, dynamic> && error['code'] is String) {
        final message = error['message'];
        return ApiException(
          code: error['code'] as String,
          message: message is String && message.isNotEmpty
              ? message
              : _genericMessage,
          status: status,
          details: error['details'],
          requestId: requestId,
        );
      }
    }
    return ApiException(
      code: _codesByStatus[status] ?? unexpectedResponse,
      message: _genericMessage,
      status: status,
      requestId: requestId,
    );
  }
}
