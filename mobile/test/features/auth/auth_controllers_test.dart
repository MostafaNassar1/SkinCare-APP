import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/core/network/api_exception.dart';
import 'package:skincare/features/auth/controllers/auth_controllers.dart';
import 'package:skincare/features/auth/controllers/auth_form.dart';

import '../../support/fake_backend.dart';
import 'auth_test_support.dart';

void main() {
  late AuthHarness h;
  setUp(() => h = AuthHarness());

  group('the phone checks the form first (same rules as the server)', () {
    test('sign-up: every problem at once, nothing sent', () async {
      final register = h.read(registerControllerProvider.notifier);

      final account = await register.submit(
        fullName: '   ',
        email: 'lea@',
        password: 'short',
      );

      expect(account, isNull);
      expect(h.container.read(registerControllerProvider).fieldErrors, {
        AuthField.fullName: AuthRules.nameMessage,
        AuthField.email: AuthRules.emailMessage,
        AuthField.password: AuthRules.passwordShort,
      });
      expect(h.backend.seen, isEmpty);
    });

    test('passwords: 8 characters minimum, 72 BYTES maximum, spaces kept', () {
      expect(AuthRules.newPassword('1234567'), AuthRules.passwordShort);
      expect(
        AuthRules.newPassword('        '),
        isNull,
      ); // 8 spaces: allowed, as on the server
      expect(AuthRules.newPassword('a' * 72), isNull);
      expect(AuthRules.newPassword('a' * 73), AuthRules.passwordLong);
      // 36 Arabic letters = 72 bytes; one more is too long although it is only 37 characters
      expect(AuthRules.newPassword('ب' * 36), isNull);
      expect(AuthRules.newPassword('ب' * 37), AuthRules.passwordLong);
    });

    test('emails: spaces around are fine, typos are caught', () {
      expect(AuthRules.email(' lea@example.com '), isNull);
      for (final typo in ['lea', 'lea@example', '@example.com', 'le a@x.com']) {
        expect(AuthRules.email(typo), AuthRules.emailMessage, reason: typo);
      }
    });

    test('codes: exactly 6 digits', () {
      expect(AuthRules.code('123456'), isNull);
      expect(AuthRules.code('12345'), AuthRules.codeMessage);
      expect(AuthRules.code('12345a'), AuthRules.codeMessage);
    });

    test('login only checks that something was typed', () async {
      final login = h.read(loginControllerProvider.notifier);

      final result = await login.submit(email: '', password: '');

      expect(result, isA<LoginFailed>());
      expect(h.container.read(loginControllerProvider).fieldErrors.keys, {
        AuthField.email,
        AuthField.password,
      });
      expect(h.backend.seen, isEmpty);
    });
  });

  group('server answers become messages', () {
    test(
      'sign-up: trimmed values sent, the pending account uses the server email',
      () async {
        h.backend.on(
          'POST /auth/register',
          FakeAnswer(201, codeSent(email: 'lea@example.com', resendIn: 60)),
        );
        final register = h.read(registerControllerProvider.notifier);

        final account = await register.submit(
          fullName: ' Lea ',
          email: ' Lea@Example.com ',
          password: ' my password ',
        );

        expect(h.lastBody('POST /auth/register'), {
          'full_name': 'Lea',
          'email': 'Lea@Example.com',
          'password': ' my password ', // never trimmed
        });
        expect(account!.email, 'lea@example.com');
        expect(account.password, ' my password ');
        expect(account.resendIn, const Duration(seconds: 60));
      },
    );

    test('email taken / undeliverable: under the email box', () async {
      h.backend.on(
        'POST /auth/register',
        FakeAnswer(
          409,
          errorBody('email_taken', 'An account with this email already exists'),
        ),
      );
      final register = h.read(registerControllerProvider.notifier);

      await register.submit(
        fullName: 'Lea',
        email: 'lea@example.com',
        password: 'password1',
      );

      final state = h.container.read(registerControllerProvider);
      expect(state.fieldErrors.keys, [AuthField.email]);
      expect(state.fieldErrors[AuthField.email], contains('Log in instead'));
      expect(state.busy, isFalse);
    });

    test("the server's validation list lands under the right boxes", () {
      final state = formErrorFor(
        const ApiException(
          code: 'validation_error',
          message: 'Some fields are invalid',
          status: 422,
          details: [
            {
              'field': 'email',
              'message': 'value is not a valid email address',
              'type': 'value_error',
            },
            {
              'field': 'password',
              'message': 'Value error, Password must be at most 72 bytes',
              'type': 'value_error',
            },
            {'field': 'something_new', 'message': '?', 'type': 'missing'},
          ],
        ),
      );
      expect(state.fieldErrors, {
        AuthField.email: AuthRules.emailMessage,
        AuthField.password: AuthRules.passwordLong,
      });
    });

    test(
      'wrong login: one message for the form, never which part was wrong',
      () async {
        h.backend.on(
          'POST /auth/login',
          FakeAnswer(
            401,
            errorBody('invalid_credentials', 'Incorrect email or password'),
          ),
        );
        final login = h.read(loginControllerProvider.notifier);

        final result = await login.submit(
          email: 'lea@example.com',
          password: 'nope',
        );

        expect(result, isA<LoginFailed>());
        final state = h.container.read(loginControllerProvider);
        expect(state.message, 'Incorrect email or password.');
        expect(state.fieldErrors, isEmpty);
      },
    );

    test(
      'no internet: the connection message, the form stays as typed',
      () async {
        h.backend.on('POST /auth/login', const FakeAnswer.unreachable());
        final login = h.read(loginControllerProvider.notifier);

        await login.submit(email: 'lea@example.com', password: 'pw');

        expect(
          h.container.read(loginControllerProvider).message,
          contains('No connection'),
        );
      },
    );

    test('a server crash shows the request id (to find it in the log)', () {
      final state = formErrorFor(
        const ApiException(
          code: 'internal_error',
          message: 'Something went wrong',
          status: 500,
          requestId: 'abcd1234-ffff',
        ),
      );
      expect(state.requestId, 'abcd1234-ffff');
      expect(
        formErrorFor(
          const ApiException(
            code: 'x',
            message: 'y',
            status: 400,
            requestId: 'r',
          ),
        ).requestId,
        isNull,
      );
    });

    test('wrong code: how many tries are left', () {
      expect(wrongCodeMessage(3), 'Incorrect code. 3 tries left.');
      expect(wrongCodeMessage(1), 'Incorrect code. 1 try left.');
      expect(wrongCodeMessage(0), 'Incorrect code. Ask for a new one.');
      expect(wrongCodeMessage(null), 'Incorrect code.');
    });
  });

  group('login of an account whose email was never verified', () {
    FakeAnswer notVerified() => FakeAnswer(
      403,
      errorBody(
        'email_not_verified',
        'Please verify your email address first.',
      ),
    );

    test('a fresh code is sent and the code screen opens', () async {
      h.backend
        ..on('POST /auth/login', notVerified())
        ..on(
          'POST /auth/resend-verification',
          FakeAnswer(202, codeSent(resendIn: 60)),
        );
      final login = h.read(loginControllerProvider.notifier);

      final result = await login.submit(
        email: ' lea@example.com',
        password: 'pw',
      );

      final account = (result as NeedsCode).account;
      expect(account.email, 'lea@example.com');
      expect(account.password, 'pw');
      expect(account.resendIn, const Duration(seconds: 60));
      expect(account.notice, startsWith('Please verify your email first.'));
      expect(h.lastBody('POST /auth/resend-verification'), {
        'email': 'lea@example.com',
        'password': 'pw',
      });
      expect(h.session.isSignedIn, isFalse);
    });

    test('a code sent moments ago: use it, "Resend" waits the rest', () async {
      h.backend
        ..on('POST /auth/login', notVerified())
        ..on(
          'POST /auth/resend-verification',
          FakeAnswer(
            429,
            errorBody('code_recently_sent', 'Please wait 42 seconds', {
              'retry_after': 42,
            }),
          ),
        );
      final login = h.read(loginControllerProvider.notifier);

      final result = await login.submit(
        email: 'lea@example.com',
        password: 'pw',
      );

      final account = (result as NeedsCode).account;
      expect(account.resendIn, const Duration(seconds: 42));
      expect(account.notice, contains('use the code we just sent'));
    });

    test('no internet for the new code: the code screen still opens', () async {
      h.backend
        ..on('POST /auth/login', notVerified())
        ..on('POST /auth/resend-verification', const FakeAnswer.unreachable());
      final login = h.read(loginControllerProvider.notifier);

      final result = await login.submit(
        email: 'lea@example.com',
        password: 'pw',
      );

      expect((result as NeedsCode).account.resendIn, Duration.zero);
    });
  });

  group('the code screen', () {
    const account = PendingAccount(
      email: 'lea@example.com',
      password: 'password1',
      resendIn: Duration(seconds: 60),
      notice: 'We sent a 6-digit code to lea@example.com.',
    );

    VerifyEmailController controller() =>
        h.read(verifyEmailControllerProvider(account).notifier);
    CodeState state() =>
        h.container.read(verifyEmailControllerProvider(account));

    test('the right code logs in', () async {
      h.backend.on('POST /auth/verify-email', FakeAnswer(200, tokens()));

      final result = await controller().verify(' 123456 ');

      expect(result, VerifyResult.signedIn);
      expect(h.session.isSignedIn, isTrue);
      expect(h.lastBody('POST /auth/verify-email')['code'], '123456');
    });

    test('a wrong code says how many tries are left', () async {
      h.backend.on(
        'POST /auth/verify-email',
        FakeAnswer(
          400,
          errorBody('invalid_code', 'Incorrect code.', {'attempts_left': 4}),
        ),
      );

      final result = await controller().verify('000000');

      expect(result, VerifyResult.failed);
      expect(
        state().form.fieldErrors[AuthField.code],
        'Incorrect code. 4 tries left.',
      );
      expect(h.session.isSignedIn, isFalse);
    });

    test('an incomplete code is not sent', () async {
      await controller().verify('123');

      expect(state().form.fieldErrors[AuthField.code], AuthRules.codeMessage);
      expect(h.backend.seen, isEmpty);
    });

    test('verified already (e.g. on another phone): go and log in', () async {
      h.backend.on(
        'POST /auth/verify-email',
        FakeAnswer(
          409,
          errorBody('already_verified', 'This email is already verified.'),
        ),
      );

      expect(await controller().verify('123456'), VerifyResult.alreadyVerified);
      expect(state().form.busy, isFalse); // the button is usable again
    });

    test('"Resend code" counts down, then sends and starts again', () async {
      controller(); // opened now
      expect(secondsUntil(state().resendAt, h.now), 60);

      h.now = h.now.add(const Duration(seconds: 59, milliseconds: 500));
      expect(
        secondsUntil(state().resendAt, h.now),
        1,
      ); // rounded up, never "0 s" too early
      await controller().resend();
      expect(h.backend.seen, isEmpty); // too early: nothing sent

      h.now = h.now.add(const Duration(seconds: 1));
      h.backend.on(
        'POST /auth/resend-verification',
        FakeAnswer(202, codeSent(resendIn: 60)),
      );
      await controller().resend();

      expect(h.backend.count('POST /auth/resend-verification'), 1);
      expect(state().notice, 'We sent a new code to lea@example.com.');
      expect(secondsUntil(state().resendAt, h.now), 60);
      expect(state().resending, isFalse);
    });

    test('the server says "wait": the countdown follows the server', () async {
      controller();
      h.now = h.now.add(const Duration(seconds: 61));
      h.backend.on(
        'POST /auth/resend-verification',
        FakeAnswer(
          429,
          errorBody('code_recently_sent', 'Please wait 5 seconds', {
            'retry_after': 5,
          }),
        ),
      );

      await controller().resend();

      expect(secondsUntil(state().resendAt, h.now), 5);
      expect(
        state().form.message,
        'Please wait 5 seconds before asking for a new code.',
      );
    });
  });

  group('forgot / reset password', () {
    test('forgot: the email is checked, then always the same answer', () async {
      final forgot = h.read(forgotPasswordControllerProvider.notifier);

      expect(await forgot.submit('nope'), isNull);
      expect(h.backend.seen, isEmpty);

      h.backend.on(
        'POST /auth/forgot-password',
        const FakeAnswer(202, {'message': 'If an account exists...'}),
      );
      expect(await forgot.submit(' lea@example.com '), 'lea@example.com');
    });

    test('reset: code + new password log in', () async {
      h.backend.on('POST /auth/reset-password', FakeAnswer(200, tokens()));
      final reset = h.read(
        resetPasswordControllerProvider('lea@example.com').notifier,
      );

      expect(
        await reset.reset(code: '123456', newPassword: 'a new password'),
        isTrue,
      );
      expect(h.session.isSignedIn, isTrue);
    });

    test(
      'reset: a short password and a bad code are caught before sending',
      () async {
        final reset = h.read(
          resetPasswordControllerProvider('lea@example.com').notifier,
        );

        expect(await reset.reset(code: '12', newPassword: 'short'), isFalse);

        expect(
          h.container
              .read(resetPasswordControllerProvider('lea@example.com'))
              .form
              .fieldErrors
              .keys,
          {AuthField.code, AuthField.newPassword},
        );
        expect(h.backend.seen, isEmpty);
      },
    );

    test('reset: an expired code is shown under the code box', () async {
      h.backend.on(
        'POST /auth/reset-password',
        FakeAnswer(400, errorBody('code_expired', 'This code has expired.')),
      );
      final reset = h.read(
        resetPasswordControllerProvider('lea@example.com').notifier,
      );

      await reset.reset(code: '123456', newPassword: 'a new password');

      expect(
        h.container
            .read(resetPasswordControllerProvider('lea@example.com'))
            .form
            .fieldErrors[AuthField.code],
        'This code has expired. Ask for a new one.',
      );
    });

    test(
      'reset: "Resend code" waits 60 s like the server, then asks again',
      () async {
        final reset = h.read(
          resetPasswordControllerProvider('lea@example.com').notifier,
        );
        await reset.resend();
        expect(h.backend.seen, isEmpty);

        h.now = h.now.add(resetResendWait);
        h.backend.on(
          'POST /auth/forgot-password',
          const FakeAnswer(202, {'message': 'ok'}),
        );
        await reset.resend();

        expect(h.lastBody('POST /auth/forgot-password'), {
          'email': 'lea@example.com',
        });
        final state = h.container.read(
          resetPasswordControllerProvider('lea@example.com'),
        );
        expect(state.notice, contains('new code'));
        expect(secondsUntil(state.resendAt, h.now), 60);
      },
    );
  });

  test('a double tap sends one request', () async {
    h.backend.on(
      'POST /auth/login',
      FakeAnswer(200, tokens(), const {}, const Duration(milliseconds: 30)),
    );
    final login = h.read(loginControllerProvider.notifier);

    await Future.wait([
      login.submit(email: 'lea@example.com', password: 'pw'),
      login.submit(email: 'lea@example.com', password: 'pw'),
    ]);

    expect(h.backend.count('POST /auth/login'), 1);
  });
}
