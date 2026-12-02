import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/core/network/backend_status.dart';

/// Answers every request like the backend would, without any network.
class FakeBackend implements HttpClientAdapter {
  FakeBackend({this.status = 200, this.body, this.unreachable = false});

  final int status;
  final Object? body;
  final bool unreachable;
  final List<String> paths = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    paths.add(options.path);
    if (unreachable) {
      throw DioException.connectionError(
        requestOptions: options,
        reason: 'refused',
      );
    }
    return ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Future<BackendStatus> checkWith(FakeBackend backend) {
  final dio = backendDio('http://127.0.0.1:8000')..httpClientAdapter = backend;
  return BackendStatusChecker(dio).check();
}

void main() {
  test('healthy backend', () async {
    final backend = FakeBackend(
      body: {'status': 'ok', 'database': 'connected'},
    );

    expect(await checkWith(backend), BackendStatus.connected);
    expect(backend.paths, ['/health']);
  });

  test('database down (503)', () async {
    final backend = FakeBackend(
      status: 503,
      body: {
        'error': {
          'code': 'service_unavailable',
          'message': 'Database unavailable',
          'details': null,
        },
      },
    );

    expect(await checkWith(backend), BackendStatus.databaseDown);
  });

  test('no answer at all', () async {
    expect(
      await checkWith(FakeBackend(unreachable: true)),
      BackendStatus.unreachable,
    );
  });

  test('an answer that is not the health check', () async {
    expect(
      await checkWith(FakeBackend(body: {'hello': 'world'})),
      BackendStatus.unexpected,
    );
    expect(
      await checkWith(FakeBackend(status: 404, body: {})),
      BackendStatus.unexpected,
    );
  });
}
