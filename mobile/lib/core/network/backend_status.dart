import 'package:dio/dio.dart';

/// The answer of GET /health, in words the developer can act on.
/// Phase 4 Step 1 only: proves that the phone reaches the backend. Step 3 replaces it with the
/// real API client (tokens, errors, refresh).
enum BackendStatus { connected, databaseDown, unreachable, unexpected }

class BackendStatusChecker {
  BackendStatusChecker(this._dio);

  final Dio _dio;

  Future<BackendStatus> check() async {
    try {
      final response = await _dio.get<Map<String, dynamic>>('/health');
      final body = response.data;
      final ok =
          body != null &&
          body['status'] == 'ok' &&
          body['database'] == 'connected';
      return ok ? BackendStatus.connected : BackendStatus.unexpected;
    } on DioException catch (error) {
      if (error.response?.statusCode == 503) return BackendStatus.databaseDown;
      if (error.response != null) return BackendStatus.unexpected;
      return BackendStatus.unreachable; // no answer at all: server off, no adb reverse, no network
    }
  }
}

Dio backendDio(String baseUrl) => Dio(
  BaseOptions(
    baseUrl: baseUrl,
    connectTimeout: const Duration(seconds: 5),
    receiveTimeout: const Duration(seconds: 10),
  ),
);
