import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/core/network/api_client.dart';
import 'package:skincare/core/network/api_exception.dart';

import '../support/fake_backend.dart';

ApiClient clientWith(FakeBackend backend) {
  final dio = createDio('http://127.0.0.1:8000')..httpClientAdapter = backend;
  return ApiClient(dio);
}

Future<ApiException> failure(Future<Object?> call) async {
  try {
    await call;
  } on ApiException catch (error) {
    return error;
  }
  fail('the call should have failed');
}

void main() {
  group('a dead connection is tried once more (real phone, 2026-12-25)', () {
    // "No connection" now and then, and "Try again" always worked: nothing had reached the server

    test('a read is sent again and succeeds', () async {
      final backend = FakeBackend()
        ..answers['GET /me/routine'] = [
          const FakeAnswer.deadConnection(),
          const FakeAnswer(200, {'ok': true}),
        ];
      expect(await clientWith(backend).getMap('/me/routine'), {'ok': true});
      expect(backend.count('GET /me/routine'), 2);
    });

    test('PUT, PATCH, DELETE and a POST marked repeatable too', () async {
      final backend = FakeBackend();
      for (final route in [
        'PUT /a',
        'PATCH /b',
        'DELETE /c',
        'POST /me/routine/steps/4/log',
      ]) {
        backend.answers[route] = [
          const FakeAnswer.deadConnection(),
          const FakeAnswer(200, {}),
        ];
      }
      final client = clientWith(backend);
      await client.put('/a', body: {});
      await client.patch('/b', body: {});
      await client.delete('/c');
      await client.post('/me/routine/steps/4/log', repeatable: true);
      expect(backend.seen, hasLength(8));
    });

    test('only once: a second dead connection is "No connection"', () async {
      final backend = FakeBackend()
        ..on('GET /me/routine', const FakeAnswer.deadConnection());
      final error = await failure(clientWith(backend).getMap('/me/routine'));
      expect(error.code, ApiException.networkUnavailable);
      expect(backend.count('GET /me/routine'), 2);
    });

    test('a plain POST (a scan, a sign-up) is never sent twice', () async {
      final backend = FakeBackend()
        ..answers['POST /me/scans'] = [
          const FakeAnswer.deadConnection(),
          const FakeAnswer(201, {}),
        ];
      final error = await failure(clientWith(backend).post('/me/scans'));
      expect(error.code, ApiException.networkUnavailable);
      expect(backend.count('POST /me/scans'), 1);
    });

    test(
      'no internet / server refused: said at once, not tried again',
      () async {
        final backend = FakeBackend()
          ..answers['GET /me/routine'] = [
            const FakeAnswer.unreachable(),
            const FakeAnswer(200, {}),
          ]
          ..answers['GET /me/streak'] = [
            const FakeAnswer.timeout(),
            const FakeAnswer(200, {}),
          ];
        final client = clientWith(backend);
        expect(
          (await failure(client.getMap('/me/routine'))).code,
          ApiException.networkUnavailable,
        );
        expect(
          (await failure(client.getMap('/me/streak'))).code,
          ApiException.timeout,
        );
        expect(backend.seen, hasLength(2));
      },
    );
  });

  group('the app introduces itself', () {
    test('every request carries the app name, never a browser name', () async {
      final backend = FakeBackend()
        ..on('GET /health', const FakeAnswer(200, {'status': 'ok'}))
        ..on('POST /auth/login', const FakeAnswer(200, {}));
      final client = clientWith(backend);

      await client.getMap('/health');
      await client.post('/auth/login', body: {'email': 'a@b.c'}, public: true);

      expect(backend.seen, hasLength(2));
      for (final request in backend.seen) {
        expect(request.headers['User-Agent'], appUserAgent);
      }
      expect(appUserAgent, isNot(contains('Mozilla')));
    });

    test('the name carries the version of pubspec.yaml', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      final version = RegExp(
        r'^version:\s*(\d+\.\d+\.\d+)',
        multiLine: true,
      ).firstMatch(pubspec)!;
      expect(appUserAgent, 'SkinCare/${version[1]}');
    });
  });

  group('the laptop server is off (ngrok answers instead)', () {
    for (final (name, answer) in [
      ('window closed: endpoint offline (404)', ngrokEndpointOffline),
      ('tunnel open, backend stopped (502)', ngrokBackendStopped),
    ]) {
      test(name, () async {
        final backend = FakeBackend()..on('GET /me/streak', answer);

        final error = await failure(clientWith(backend).getMap('/me/streak'));

        expect(error.code, ApiException.serverOffline);
        expect(error.isConnectionProblem, isTrue);
        expect(error.isServerOffline, isTrue);
        expect(error.problemTitle, 'Server offline');
        expect(error.message, contains("isn't running"));
        expect(error.message, isNot(contains('<')));
      });
    }

    test('a 404 without ngrok\'s header is still the backend\'s', () async {
      final backend = FakeBackend()
        ..on('GET /nothing', const FakeAnswer(404, '<html>Not found</html>'));

      final error = await failure(clientWith(backend).getMap('/nothing'));

      expect(error.code, 'not_found');
      expect(error.isConnectionProblem, isFalse);
      expect(error.problemTitle, 'Something went wrong');
    });

    test('no internet keeps its own title', () async {
      final backend = FakeBackend()
        ..on('GET /me/streak', const FakeAnswer.unreachable());

      final error = await failure(clientWith(backend).getMap('/me/streak'));

      expect(error.problemTitle, 'No connection');
      expect(error.isServerOffline, isFalse);
    });
  });

  group('answers', () {
    test('a JSON object', () async {
      final backend = FakeBackend()
        ..on('GET /me/streak', const FakeAnswer(200, {'current_days': 5}));

      expect(await clientWith(backend).getMap('/me/streak'), {
        'current_days': 5,
      });
    });

    test('a JSON list', () async {
      final backend = FakeBackend()
        ..on(
          'GET /ingredients',
          const FakeAnswer(200, [
            {'id': 1},
          ]),
        );

      expect(await clientWith(backend).getList('/ingredients'), [
        {'id': 1},
      ]);
    });

    test('an empty answer (204) is null', () async {
      final backend = FakeBackend()
        ..on('POST /auth/logout', const FakeAnswer(204));

      expect(
        await clientWith(backend)
            .post('/auth/logout', body: {'refresh_token': 'x'}),
        isNull,
      );
    });

    test(
      'the body is sent as JSON, and empty query values are left out',
      () async {
        final backend = FakeBackend()
          ..on('GET /me/scans', const FakeAnswer(200, {'scans': []}));

        await clientWith(backend)
            .getMap('/me/scans', query: {'limit': 20, 'before_id': null});

        expect(backend.seen.single.query, {'limit': 20});
        expect(
          backend.seen.single.headers['content-type'],
          contains('application/json'),
        );
      },
    );

    test(
      'an answer of the wrong shape is a clear error, not a crash',
      () async {
        final backend = FakeBackend()
          ..on('GET /me/profile', const FakeAnswer(200, [1, 2]));

        final error = await failure(clientWith(backend).getMap('/me/profile'));

        expect(error.code, ApiException.unexpectedResponse);
      },
    );
  });

  group('the backend error format', () {
    test('code, message, details and the request id', () async {
      final backend = FakeBackend()
        ..on(
          'POST /auth/verify-email',
          FakeAnswer(
            400,
            errorBody('invalid_code', 'Wrong code.', {'attempts_left': 3}),
            {'x-request-id': '4f2a91c0d1e2'},
          ),
        );

      final error = await failure(
        clientWith(backend).post('/auth/verify-email', body: {}),
      );

      expect(error.code, 'invalid_code');
      expect(error.message, 'Wrong code.');
      expect(error.status, 400);
      expect(error.detail('attempts_left'), 3);
      expect(error.requestId, '4f2a91c0d1e2');
      expect(error.isConnectionProblem, isFalse);
    });

    test('validation errors keep their list of problems', () async {
      final problems = [
        {'field': 'email', 'message': 'Not a valid email'},
      ];
      final backend = FakeBackend()
        ..on(
          'POST /auth/register',
          FakeAnswer(
            422,
            errorBody('validation_error', 'Invalid input', problems),
          ),
        );

      final error = await failure(
        clientWith(backend).post('/auth/register', body: {}),
      );

      expect(error.code, 'validation_error');
      expect(error.details, problems);
    });

    test(
      'a page that is not the error format never reaches the user',
      () async {
        final backend = FakeBackend()
          ..on(
            'GET /me/profile',
            const FakeAnswer(502, '<html><body>Bad gateway</body></html>'),
          );

        final error = await failure(clientWith(backend).getMap('/me/profile'));

        expect(error.code, 'service_unavailable');
        expect(error.message, isNot(contains('<html>')));
      },
    );

    test('an unknown status without the format', () async {
      final backend = FakeBackend()
        ..on('GET /x', const FakeAnswer(418, {'hello': 'world'}));

      expect(
        (await failure(clientWith(backend).getMap('/x'))).code,
        ApiException.unexpectedResponse,
      );
    });
  });

  group('no answer', () {
    test('no connection: can be tried again, never a logout', () async {
      final backend = FakeBackend()
        ..on('GET /me/profile', const FakeAnswer.unreachable());

      final error = await failure(clientWith(backend).getMap('/me/profile'));

      expect(error.code, ApiException.networkUnavailable);
      expect(error.status, isNull);
      expect(error.isConnectionProblem, isTrue);
      expect(error.message, contains('internet'));
    });

    test('timeout', () async {
      final backend = FakeBackend()
        ..on('POST /me/scans', const FakeAnswer.timeout());

      final error = await failure(clientWith(backend).post('/me/scans'));

      expect(error.code, ApiException.timeout);
      expect(error.isConnectionProblem, isTrue);
    });
  });
}
