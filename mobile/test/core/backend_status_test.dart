import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/core/network/backend_status.dart';

import '../support/fake_backend.dart';

Future<BackendStatus> checkWith(FakeAnswer answer) {
  final backend = FakeBackend()..on('GET /health', answer);
  final dio = backendDio('http://127.0.0.1:8000')..httpClientAdapter = backend;
  return BackendStatusChecker(dio).check();
}

void main() {
  test('healthy backend', () async {
    expect(
      await checkWith(
        const FakeAnswer(200, {'status': 'ok', 'database': 'connected'}),
      ),
      BackendStatus.connected,
    );
  });

  test('database down (503)', () async {
    expect(
      await checkWith(
        FakeAnswer(
          503,
          errorBody('service_unavailable', 'Database unavailable'),
        ),
      ),
      BackendStatus.databaseDown,
    );
  });

  test('no answer at all', () async {
    expect(
      await checkWith(const FakeAnswer.unreachable()),
      BackendStatus.unreachable,
    );
  });

  test('an answer that is not the health check', () async {
    expect(
      await checkWith(const FakeAnswer(200, {'hello': 'world'})),
      BackendStatus.unexpected,
    );
    expect(
      await checkWith(const FakeAnswer(404, {})),
      BackendStatus.unexpected,
    );
  });
}
