import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';

/// One scripted answer of the fake backend.
class FakeAnswer {
  const FakeAnswer(
    this.status, [
    this.body,
    this.headers = const {},
    this.delay = Duration.zero,
  ]);

  /// No answer at all (server off, no internet).
  const FakeAnswer.unreachable()
    : status = -1,
      body = null,
      headers = const {},
      delay = Duration.zero;

  /// The request takes longer than the receive timeout.
  const FakeAnswer.timeout()
    : status = -2,
      body = null,
      headers = const {},
      delay = Duration.zero;

  /// The request went out on a connection the network had already closed: it never reached the
  /// server (what dart:io reports, as seen on the real phone 2026-12-25).
  const FakeAnswer.deadConnection()
    : status = -3,
      body = null,
      headers = const {},
      delay = Duration.zero;

  final int status;

  /// A Map/List is sent as JSON; a String as text (e.g. an HTML error page); null = empty.
  final Object? body;
  final Map<String, String> headers;

  /// The answer arrives after this long.
  final Duration delay;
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

  /// Answer this route by looking at the request (e.g. which token it carries).
  void serve(String route, FakeAnswer Function(SeenRequest request) server) =>
      servers[route] = server;

  final Map<String, FakeAnswer Function(SeenRequest)> servers = {};

  int count(String route) =>
      seen.where((r) => '${r.method} ${r.path}' == route).length;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final request = SeenRequest(
      options.method,
      options.path,
      options.queryParameters,
      Map.of(options.headers),
      options.data,
    );
    seen.add(request);
    // read the body as a connection would (Dio reports the upload's progress meanwhile)
    await requestStream?.drain<void>();
    final route = '${options.method} ${options.path}';
    final FakeAnswer answer;
    final server = servers[route];
    if (server != null) {
      answer = server(request);
    } else {
      final queue = answers[route];
      if (queue == null || queue.isEmpty) {
        throw StateError('FakeBackend: no answer for $route');
      }
      answer = queue.length > 1 ? queue.removeAt(0) : queue.first;
    }
    if (answer.delay > Duration.zero) await Future<void>.delayed(answer.delay);
    if (answer.status == -1) {
      throw DioException.connectionError(
        requestOptions: options,
        reason: 'connection refused',
      );
    }
    if (answer.status == -3) {
      throw DioException.connectionError(
        requestOptions: options,
        reason: 'Connection closed before full header was received',
        error: const HttpException(
          'Connection closed before full header was received',
        ),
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

/// What ngrok answers in place of our backend (Phase 6: the laptop server behind ngrok's tunnel):
/// its own HTML page with an `ngrok-error-code` header, never our error format.
const ngrokEndpointOffline = FakeAnswer(
  404,
  '<!DOCTYPE html><html><body>The endpoint is offline.</body></html>',
  {'ngrok-error-code': 'ERR_NGROK_3200'},
);

/// The tunnel is open but the backend behind it stopped.
const ngrokBackendStopped = FakeAnswer(
  502,
  '<!DOCTYPE html><html><body>Failed to complete the tunnel connection.</body></html>',
  {'ngrok-error-code': 'ERR_NGROK_8012'},
);
