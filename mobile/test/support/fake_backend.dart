import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

/// One scripted answer of the fake backend.
class FakeAnswer {
  const FakeAnswer(this.status, [this.body, this.headers = const {}]);

  /// No answer at all (server off, no internet).
  const FakeAnswer.unreachable() : status = -1, body = null, headers = const {};

  /// The request takes longer than the receive timeout.
  const FakeAnswer.timeout() : status = -2, body = null, headers = const {};

  final int status;

  /// A Map/List is sent as JSON; a String as text (e.g. an HTML error page); null = empty.
  final Object? body;
  final Map<String, String> headers;
}

/// A request the app sent, as the fake backend saw it.
class SeenRequest {
  SeenRequest(this.method, this.path, this.query, this.headers, this.body);

  final String method;
  final String path;
  final Map<String, dynamic> query;
  final Map<String, dynamic> headers;
  final Object? body;
}

/// Answers the app's requests like the real backend would, without any network: plug it into a
/// Dio with `dio.httpClientAdapter = fake`. Answers are given per "METHOD /path" and used in
/// order (the last one repeats).
class FakeBackend implements HttpClientAdapter {
  FakeBackend([Map<String, List<FakeAnswer>>? answers])
    : answers = answers ?? {};

  final Map<String, List<FakeAnswer>> answers;
  final List<SeenRequest> seen = [];

  void on(String route, FakeAnswer answer) =>
      answers.putIfAbsent(route, () => []).add(answer);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    seen.add(
      SeenRequest(
        options.method,
        options.path,
        options.queryParameters,
        options.headers,
        options.data,
      ),
    );
    final route = '${options.method} ${options.path}';
    final queue = answers[route];
    if (queue == null || queue.isEmpty) {
      throw StateError('FakeBackend: no answer for $route');
    }
    final answer = queue.length > 1 ? queue.removeAt(0) : queue.first;
    if (answer.status == -1) {
      throw DioException.connectionError(
        requestOptions: options,
        reason: 'connection refused',
      );
    }
    if (answer.status == -2) {
      throw DioException.receiveTimeout(
        timeout: const Duration(seconds: 30),
        requestOptions: options,
      );
    }
    final body = answer.body;
    final text = body == null ? '' : (body is String ? body : jsonEncode(body));
    final isJson = body is Map || body is List;
    return ResponseBody.fromString(
      text,
      answer.status,
      headers: {
        if (isJson) Headers.contentTypeHeader: [Headers.jsonContentType],
        if (body is String) Headers.contentTypeHeader: ['text/html'],
        for (final MapEntry(:key, :value) in answer.headers.entries)
          key: [value],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// The backend's error format.
Map<String, Object?> errorBody(
  String code,
  String message, [
  Object? details,
]) => {
  'error': {'code': code, 'message': message, 'details': details},
};
