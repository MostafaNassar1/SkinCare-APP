import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/core/auth/session_manager.dart';
import 'package:skincare/core/network/api_exception.dart';
import 'package:skincare/features/auth/data/auth_repository.dart';

import '../../support/fake_backend.dart';
import 'auth_test_support.dart';

void main() {
  late AuthHarness h;
  late AuthRepository auth;

  setUp(() {
    h = AuthHarness();
    auth = h.read(authRepositoryProvider);
  });

  test(
    'sign-up sends the form and does NOT log in (the code comes first)',
    () async {
      h.backend.on(
        'POST /auth/register',
        FakeAnswer(201, codeSent(resendIn: 60)),
      );

      final sent = await auth.register(
        fullName: 'Lea',
        email: 'lea@example.com',
        password: 'long enough',
      );

      expect(h.lastBody('POST /auth/register'), {
        'full_name': 'Lea',
        'email': 'lea@example.com',
        'password': 'long enough',
      });
      expect(sent.resendAvailableIn, const Duration(seconds: 60));
      expect(sent.codeExpiresIn, const Duration(minutes: 10));
      expect(h.session.isSignedIn, isFalse);
      expect(h.store.token, isNull);
    },
  );

  test(
    'the code + email + password log in; the refresh token is saved',
    () async {
      h.backend.on('POST /auth/verify-email', FakeAnswer(200, tokens()));

      await auth.verifyEmail(
        email: 'lea@example.com',
        password: 'long enough',
        code: '123456',
      );

      expect(h.lastBody('POST /auth/verify-email'), {
        'email': 'lea@example.com',
        'password': 'long enough',
        'code': '123456',
      });
      expect(h.session.isSignedIn, isTrue);
      expect(h.store.token, 'refresh-1');
    },
  );

  test('login, and reset password, log in the same way', () async {
    h.backend
      ..on('POST /auth/login', FakeAnswer(200, tokens(refresh: 'r-login')))
      ..on(
        'POST /auth/reset-password',
        FakeAnswer(200, tokens(refresh: 'r-reset')),
      );

    await auth.login(email: 'lea@example.com', password: 'pw');
    expect(h.store.token, 'r-login');

    await auth.resetPassword(
      email: 'lea@example.com',
      code: '654321',
      newPassword: 'a new password',
    );
    expect(h.lastBody('POST /auth/reset-password'), {
      'email': 'lea@example.com',
      'code': '654321',
      'new_password': 'a new password',
    });
    expect(h.store.token, 'r-reset');
  });

  test('a refused login stays logged out and keeps the code', () async {
    h.backend.on(
      'POST /auth/login',
      FakeAnswer(
        403,
        errorBody(
          'email_not_verified',
          'Please verify your email address first.',
        ),
      ),
    );

    await expectLater(
      auth.login(email: 'lea@example.com', password: 'pw'),
      throwsA(
        isA<ApiException>().having((e) => e.code, 'code', 'email_not_verified'),
      ),
    );
    expect(h.session.isSignedIn, isFalse);
  });

  test(
    'a 403 account_disabled at login is an answer, not a forced sign-out',
    () async {
      // the account calls are public: the interceptor's "disabled = sign out" never runs on them
      h.backend.on(
        'POST /auth/login',
        FakeAnswer(
          403,
          errorBody('account_disabled', 'This account is disabled.'),
        ),
      );

      await expectLater(
        auth.login(email: 'lea@example.com', password: 'pw'),
        throwsA(isA<ApiException>()),
      );
      expect(h.session.signOutReason, SignOutReason.none);
    },
  );

  test('the account calls never carry a login, even when one exists', () async {
    await h.session.signIn(
      const TokenPair(accessToken: 'a', refreshToken: 'r', expiresIn: 900),
    );
    h.backend.on(
      'POST /auth/forgot-password',
      const FakeAnswer(202, {'message': 'ok'}),
    );

    await auth.forgotPassword(email: 'lea@example.com');

    expect(h.backend.seen.single.headers.containsKey('Authorization'), isFalse);
  });

  group('logout', () {
    test(
      'forgets the login on the phone and cancels it on the server',
      () async {
        await h.session.signIn(
          const TokenPair(
            accessToken: 'a',
            refreshToken: 'r-1',
            expiresIn: 900,
          ),
        );
        h.backend.on('POST /auth/logout', const FakeAnswer(204));

        await auth.logout();

        expect(h.session.isSignedIn, isFalse);
        expect(h.session.signOutReason, SignOutReason.userChoice);
        expect(h.store.token, isNull);
        expect(h.lastBody('POST /auth/logout'), {'refresh_token': 'r-1'});
      },
    );

    test(
      'with an expired access token it does NOT renew first '
      '(that would cancel the old token and leave the new one alive)',
      () async {
        await h.session.signIn(
          // already inside the 30 s "renew early" window
          const TokenPair(accessToken: 'a', refreshToken: 'r-1', expiresIn: 5),
        );
        h.backend.on('POST /auth/logout', const FakeAnswer(204));

        await auth.logout();

        expect(h.backend.count('POST /auth/refresh'), 0);
        expect(h.lastBody('POST /auth/logout'), {'refresh_token': 'r-1'});
        expect(
          h.backend.seen.single.headers.containsKey('Authorization'),
          isFalse,
        );
      },
    );

    test(
      'works without internet (the phone forgets the login anyway)',
      () async {
        await h.session.signIn(
          const TokenPair(
            accessToken: 'a',
            refreshToken: 'r-1',
            expiresIn: 900,
          ),
        );
        h.backend.on('POST /auth/logout', const FakeAnswer.unreachable());

        await auth.logout();

        expect(h.session.isSignedIn, isFalse);
        expect(h.store.token, isNull);
      },
    );

    test('the server error of a logout is ignored too', () async {
      await h.session.signIn(
        const TokenPair(accessToken: 'a', refreshToken: 'r-1', expiresIn: 900),
      );
      h.backend.on(
        'POST /auth/logout',
        FakeAnswer(500, errorBody('internal_error', 'Something went wrong')),
      );

      await auth.logout();

      expect(h.session.isSignedIn, isFalse);
    });
  });
}
