import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/core/auth/auth_interceptor.dart';
import 'package:skincare/core/auth/session_manager.dart';
import 'package:skincare/core/auth/token_store.dart';
import 'package:skincare/core/network/api_client.dart';
import 'package:skincare/core/network/api_exception.dart';

import '../support/fake_backend.dart';

const base = 'http://127.0.0.1:8000';
const profile = 'GET /me/profile';
const refreshRoute = 'POST /auth/refresh';

/// The app's session and API client, on a pretend server that rotates tokens like the backend:
/// one valid access token and one valid refresh token at a time.
class Harness {
  Harness({String? savedRefreshToken}) {
    store = MemoryTokenStore(savedRefreshToken);
    final refreshDio = createDio(base)..httpClientAdapter = backend;
    session = SessionManager(
      store: store,
      refreshDio: refreshDio,
      clock: () => now,
    );
    final dio = createDio(base)..httpClientAdapter = backend;
    dio.interceptors.add(AuthInterceptor(session, dio));
    api = ApiClient(dio);
    validRefresh = savedRefreshToken ?? 'refresh-1';

    backend.serve(profile, (request) {
      if (request.headers['Authorization'] == 'Bearer $validAccess') {
        return const FakeAnswer(200, {'id': 1});
      }
      return FakeAnswer(
        401,
        errorBody('unauthorized', 'Invalid or expired token'),
      );
    });
    backend.serve(refreshRoute, (request) {
      if (refreshOffline) return const FakeAnswer.unreachable();
      if (refreshServerOff) return ngrokEndpointOffline;
      final sent = (request.body as Map)['refresh_token'];
      if (sent != validRefresh) {
        return FakeAnswer(
          401,
          errorBody(
            'invalid_refresh_token',
            'Session expired. Please log in again.',
          ),
        );
      }
      rotations += 1;
      validAccess = 'access-${rotations + 1}';
      validRefresh = 'refresh-${rotations + 1}';
      return FakeAnswer(
        200,
        {
          'access_token': validAccess,
          'refresh_token': validRefresh,
          'token_type': 'bearer',
          'expires_in': 900,
        },
        const {},
        const Duration(milliseconds: 40), // slow enough for requests to overlap
      );
    });
  }

  final backend = FakeBackend();
  late final MemoryTokenStore store;
  late final SessionManager session;
  late final ApiClient api;
  DateTime now = DateTime(2026, 12, 3, 9);
  String validAccess = 'access-1';
  late String validRefresh;
  int rotations = 0;
  bool refreshOffline = false;
  bool refreshServerOff = false;

  Future<void> signIn() => session.signIn(
    const TokenPair(
      accessToken: 'access-1',
      refreshToken: 'refresh-1',
      expiresIn: 900,
    ),
  );

  int get refreshes => backend.count(refreshRoute);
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
  test(
    'signing in saves the refresh token and adds the access token to requests',
    () async {
      final h = Harness();
      await h.signIn();

      expect(await h.api.getMap('/me/profile'), {'id': 1});
      expect(h.store.token, 'refresh-1');
      expect(h.backend.seen.single.headers['Authorization'], 'Bearer access-1');
      expect(h.session.status, SessionStatus.signedIn);
    },
  );

  test('15 minutes later, 5 requests at once share ONE refresh', () async {
    final h = Harness();
    await h.signIn();
    h.now = h.now.add(const Duration(minutes: 15));

    final answers = await Future.wait(
      List.generate(5, (_) => h.api.getMap('/me/profile')),
    );

    expect(answers, everyElement({'id': 1}));
    expect(h.refreshes, 1);
    expect(h.store.token, 'refresh-2');
  });

  test(
    'the token is renewed 30 seconds early, before any request fails',
    () async {
      final h = Harness();
      await h.signIn();
      h.now = h.now.add(const Duration(minutes: 14, seconds: 31));

      await h.api.getMap('/me/profile');

      expect(h.refreshes, 1);
      expect(h.backend.count(profile), 1); // no failed request first
    },
  );

  test('refused by the server: 5 requests at once, ONE refresh, every request retried', () async {
    final h = Harness();
    await h.signIn();
    h.validAccess = 'access-revoked-on-the-server';

    final answers = await Future.wait(
      List.generate(5, (_) => h.api.getMap('/me/profile')),
    );

    expect(answers, everyElement({'id': 1}));
    expect(h.refreshes, 1);
    expect(h.backend.count(profile), 10); // 5 refused + 5 retried
  });

  test(
    'the new refresh token is saved before the new access token is used',
    () async {
      final h = Harness();
      await h.signIn();
      h.now = h.now.add(const Duration(minutes: 15));
      String? savedWhenUsed;
      h.backend.serve(profile, (request) {
        savedWhenUsed = h.store.token;
        return const FakeAnswer(200, {'id': 1});
      });

      await h.api.getMap('/me/profile');

      expect(savedWhenUsed, 'refresh-2');
    },
  );

  test('a retry happens only once: no endless loop', () async {
    final h = Harness();
    await h.signIn();
    h.backend.serve(
      profile,
      (_) => FakeAnswer(
        401,
        errorBody('unauthorized', 'Invalid or expired token'),
      ),
    );

    final error = await failure(h.api.getMap('/me/profile'));

    expect(error.code, 'unauthorized');
    expect(h.refreshes, 1);
    expect(h.backend.count(profile), 2);
  });

  test(
    'a slow request refused AFTER another one refreshed reuses the new token',
    () async {
      final h = Harness();
      await h.signIn();
      h.validAccess = 'access-revoked-on-the-server';
      h.backend.serve(profile, (request) {
        if (request.headers['Authorization'] == 'Bearer ${h.validAccess}') {
          return const FakeAnswer(200, {'id': 1});
        }
        final slow = request.query['slow'] == 1;
        return FakeAnswer(
          401,
          errorBody('unauthorized', 'Invalid or expired token'),
          const {},
          Duration(
            milliseconds: slow ? 150 : 0,
          ), // arrives after the refresh is done
        );
      });

      final answers = await Future.wait([
        h.api.getMap('/me/profile', query: {'slow': 1}),
        h.api.getMap('/me/profile'),
      ]);

      expect(answers, everyElement({'id': 1}));
      expect(
        h.refreshes,
        1,
      ); // the late one did not spend another refresh token
    },
  );

  group('app start', () {
    test(
      'a saved login: signed in, the first request gets a fresh access token',
      () async {
        final h = Harness(savedRefreshToken: 'refresh-1');

        await h.session.restore();
        expect(h.session.status, SessionStatus.signedIn);
        expect(await h.api.getMap('/me/profile'), {'id': 1});

        expect(h.refreshes, 1);
        expect(h.store.token, 'refresh-2');
      },
    );

    test('no saved login: signed out, requests go without a token', () async {
      final h = Harness();
      h.backend.on('GET /skin-quiz', const FakeAnswer(200, {'version': 3}));

      await h.session.restore();
      await h.api.getMap('/skin-quiz');

      expect(h.session.status, SessionStatus.signedOut);
      expect(
        h.backend.seen.single.headers.containsKey('Authorization'),
        isFalse,
      );
    });
  });

  group('what never logs the user out', () {
    test('another 401 (a failed Google re-check) is not a token problem: no refresh', () async {
      final h = Harness();
      await h.signIn();
      h.backend.on(
        'DELETE /me',
        FakeAnswer(
          401,
          errorBody(
            'invalid_google_token',
            'Google sign-in failed. Please try again.',
          ),
        ),
      );

      final error = await failure(
        h.api.delete('/me', body: {'google_id_token': 'bad'}),
      );

      expect(error.code, 'invalid_google_token');
      expect(h.refreshes, 0);
      expect(h.backend.count('DELETE /me'), 1);
      expect(h.session.status, SessionStatus.signedIn);
    });

    test(
      'no internet during the refresh: same session, try again later',
      () async {
        final h = Harness();
        await h.signIn();
        h.now = h.now.add(const Duration(minutes: 15));
        h.refreshOffline = true;

        final error = await failure(h.api.getMap('/me/profile'));
        expect(error.code, ApiException.networkUnavailable);
        expect(h.session.status, SessionStatus.signedIn);
        expect(h.store.token, 'refresh-1');

        h.refreshOffline = false;
        expect(await h.api.getMap('/me/profile'), {'id': 1});
      },
    );

    test('the laptop server is off during the refresh: same session, try again later', () async {
      final h = Harness();
      await h.signIn();
      h.now = h.now.add(const Duration(minutes: 15));
      h.refreshServerOff = true;

      final error = await failure(h.api.getMap('/me/profile'));
      expect(error.code, ApiException.serverOffline);
      expect(h.session.status, SessionStatus.signedIn);
      expect(h.store.token, 'refresh-1');

      h.refreshServerOff = false;
      expect(await h.api.getMap('/me/profile'), {'id': 1});
    });

    test(
      'a wrong password is an answer for the screen, not a refresh',
      () async {
        final h = Harness();
        h.backend.on(
          'POST /auth/login',
          FakeAnswer(
            401,
            errorBody('invalid_credentials', 'Wrong email or password.'),
          ),
        );

        final error = await failure(
          h.api.post('/auth/login', body: {'email': 'a@b.c', 'password': 'x'}),
        );

        expect(error.code, 'invalid_credentials');
        expect(h.refreshes, 0);
      },
    );

    test(
      'a wrong password when deleting the account keeps the user signed in',
      () async {
        final h = Harness();
        await h.signIn();
        h.backend.on(
          'DELETE /me',
          FakeAnswer(
            403,
            errorBody(
              'reauthentication_failed',
              'The password is not correct.',
            ),
          ),
        );

        final error = await failure(
          h.api.delete('/me', body: {'password': 'wrong'}),
        );

        expect(error.code, 'reauthentication_failed');
        expect(h.session.status, SessionStatus.signedIn);
      },
    );
  });

  group('what logs the user out', () {
    test(
      'an ended session: signed out, the saved token wiped, a clear error',
      () async {
        final h = Harness();
        await h.signIn();
        h.now = h.now.add(const Duration(minutes: 15));
        h.validRefresh = 'revoked-on-the-server';

        final error = await failure(h.api.getMap('/me/profile'));

        expect(error.code, 'session_ended');
        expect(h.session.status, SessionStatus.signedOut);
        expect(h.session.signOutReason, SignOutReason.expired);
        expect(h.store.token, isNull);
      },
    );

    test('a disabled account, on any request', () async {
      final h = Harness();
      await h.signIn();
      h.backend.serve(
        profile,
        (_) => FakeAnswer(
          403,
          errorBody('account_disabled', 'This account is disabled.'),
        ),
      );

      final error = await failure(h.api.getMap('/me/profile'));

      expect(error.code, 'account_disabled');
      expect(h.session.signOutReason, SignOutReason.disabled);
      expect(h.store.token, isNull);
    });

    test('logging out while a refresh is on its way: the late answer is thrown away', () async {
      final h = Harness();
      await h.signIn();
      h.now = h.now.add(const Duration(minutes: 15));

      final request = failure(h.api.getMap('/me/profile'));
      await Future<void>.delayed(
        const Duration(milliseconds: 10),
      ); // the refresh has left
      await h.session.signOutLocally();
      final error = await request;

      expect(error.code, 'session_ended');
      expect(
        h.store.token,
        isNull,
      ); // the new token was NOT saved after the logout
      expect(h.session.status, SessionStatus.signedOut);
    });

    test('logging out works offline and tells the router', () async {
      final h = Harness();
      await h.signIn();
      var notified = 0;
      h.session.addListener(() => notified += 1);

      await h.session.signOutLocally();

      expect(h.store.token, isNull);
      expect(h.session.accessToken, isNull);
      expect(h.session.signOutReason, SignOutReason.userChoice);
      expect(notified, 1);
      expect(h.backend.seen, isEmpty);
    });
  });
}
