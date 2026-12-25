import 'dart:io';

import 'package:dio/dio.dart';

import 'api_exception.dart';

typedef Json = Map<String, dynamic>;

/// The `extra` key that marks a request as public (read by AuthInterceptor.publicKey).
const publicRequest = 'public';

/// The `extra` key that marks a POST as safe to send twice (see [ApiClient.post]).
const repeatableRequest = 'repeatable';

/// The only way the app talks to the backend. Every failure comes out as an [ApiException];
/// login tokens are added by an interceptor on [dio] (Part 3.2).
class ApiClient {
  ApiClient(this.dio);

  final Dio dio;

  Future<Json> getMap(String path, {Map<String, Object?>? query}) async =>
      _asMap(await send('GET', path, query: query), path);

  Future<List<Object?>> getList(
    String path, {
    Map<String, Object?>? query,
  }) async {
    final data = await send('GET', path, query: query);
    if (data is List) return data.cast<Object?>();
    throw _unexpected(path);
  }

  /// POST, PUT, PATCH and DELETE return the answer's JSON object, or null for an empty answer
  /// (204 No Content).
  ///
  /// [public]: sent without the login and never renews it (the account calls, see AuthInterceptor).
  ///
  /// [repeatable]: the server gives the same result when it receives the request twice (e.g. a
  /// tick: a second one changes nothing), so it may be sent again after a dead connection.
  Future<Json?> post(
    String path, {
    Object? body,
    Map<String, Object?>? query,
    bool public = false,
    bool repeatable = false,
  }) async => _asMapOrNull(
    await send(
      'POST',
      path,
      body: body,
      query: query,
      options: Options(
        extra: {
          if (public) publicRequest: true,
          if (repeatable) repeatableRequest: true,
        },
      ),
    ),
    path,
  );

  Future<Json?> put(String path, {Object? body}) async =>
      _asMapOrNull(await send('PUT', path, body: body), path);

  Future<Json?> patch(String path, {Object? body}) async =>
      _asMapOrNull(await send('PATCH', path, body: body), path);

  Future<Json?> delete(String path, {Object? body}) async =>
      _asMapOrNull(await send('DELETE', path, body: body), path);

  /// Any request; the decoded answer (Map, List, String) or null when it is empty.
  Future<Object?> send(
    String method,
    String path, {
    Object? body,
    Map<String, Object?>? query,
    Options? options,
    ProgressCallback? onSendProgress,
  }) async {
    Future<Object?> attempt() async {
      final response = await dio.request<Object?>(
        path,
        data: body,
        queryParameters: query == null ? null : _withoutNulls(query),
        options: (options ?? Options()).copyWith(method: method),
        onSendProgress: onSendProgress,
      );
      final data = response.data;
      return data is String && data.isEmpty ? null : data;
    }

    try {
      try {
        return await attempt();
      } on DioException catch (error) {
        // real phone, 2026-12-25: "No connection" now and then, and "Try again" always worked.
        // The request had gone out on a connection the network had already closed, so it never
        // reached the server (none in its log). Sent once more, on a new connection, when that
        // cannot change anything twice.
        if (!isDeadConnection(error) ||
            !_repeatable(method, options) ||
            body is Stream) {
          rethrow;
        }
        await Future<void>.delayed(retryPause);
        return await attempt();
      }
    } on DioException catch (error) {
      throw ApiException.fromDio(error);
    }
  }

  /// The wait before sending a request again after a dead connection.
  static const retryPause = Duration(milliseconds: 300);

  /// GET, PUT (replaces the whole thing), PATCH (sets the fields it names) and DELETE give the
  /// same result twice; a POST only when marked [repeatableRequest] (never a scan or a sign-up).
  static bool _repeatable(String method, Options? options) =>
      const {'GET', 'PUT', 'PATCH', 'DELETE'}.contains(method) ||
      options?.extra?[repeatableRequest] == true;

  /// A connection that was open but had been closed by the network (no answer, nothing reached
  /// the server). Not "no internet" or "connection refused": those are said at once.
  static bool isDeadConnection(DioException error) {
    if (error.response != null) return false;
    if (error.type != DioExceptionType.connectionError &&
        error.type != DioExceptionType.unknown) {
      return false;
    }
    final cause = error.error;
    final text = switch (cause) {
      HttpException() => cause.message,
      SocketException() => '${cause.message} ${cause.osError?.message ?? ''}',
      _ => '',
    }.toLowerCase();
    return text.contains('connection closed') ||
        text.contains('connection reset') ||
        text.contains('broken pipe') ||
        text.contains('connection abort');
  }

  // optional query values that are null are left out instead of being sent as "null"
  static Map<String, Object> _withoutNulls(Map<String, Object?> query) => {
    for (final MapEntry(:key, :value) in query.entries) key: ?value,
  };

  static Json _asMap(Object? data, String path) {
    if (data is Json) return data;
    throw _unexpected(path);
  }

  static Json? _asMapOrNull(Object? data, String path) {
    if (data == null || data is Json) return data as Json?;
    throw _unexpected(path);
  }

  static ApiException _unexpected(String path) => const ApiException(
    code: ApiException.unexpectedResponse,
    message: 'Something went wrong. Please try again.',
  );
}

/// The app's own name in every request. The backend is reached through ngrok's free tunnel
/// (Phase 6), which puts a warning page in front of requests that look like a web browser's;
/// a non-browser name such as this one is never shown it (ngrok's documented way to skip it).
/// Same version as pubspec.yaml (checked by a test).
const appUserAgent = 'SkinCare/1.0.0';

/// The Dio every ApiClient uses: JSON both ways, timeouts that fit a phone network.
Dio createDio(String baseUrl) => Dio(
  BaseOptions(
    baseUrl: baseUrl,
    connectTimeout: const Duration(seconds: 10),
    // a face scan can take ~20 s on the laptop when two arrive together; the scan call raises it
    receiveTimeout: const Duration(seconds: 30),
    sendTimeout: const Duration(seconds: 30),
    contentType: Headers.jsonContentType,
    responseType: ResponseType.json,
    headers: {'Accept': 'application/json', 'User-Agent': appUserAgent},
    // errors are read from the answer (status >= 400 still raises, with the answer attached)
    validateStatus: (status) => status != null && status < 400,
  ),
);
