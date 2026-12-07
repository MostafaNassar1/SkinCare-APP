import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/features/shell/today_tab.dart';
import 'package:skincare/app.dart';
import 'package:skincare/core/auth/token_store.dart';
import 'package:skincare/core/providers.dart';
import 'package:skincare/core/push/push_messaging.dart';
import 'package:skincare/features/auth/data/google_account_picker.dart';
import 'package:skincare/features/auth/screens/login_screen.dart';
import 'package:skincare/features/auth/screens/password_reset_screens.dart';
import 'package:skincare/features/auth/screens/register_screen.dart';
import 'package:skincare/features/auth/screens/verify_email_screen.dart';
import 'package:skincare/features/onboarding/screens/onboarding_screens.dart';

import '../../support/fake_backend.dart';
import '../../support/fake_google.dart';
import '../../support/fake_push.dart';
import '../../support/profile_answers.dart';
import 'auth_test_support.dart';

/// The whole app, signed out, on a fake backend the test has already scripted.
Future<MemoryTokenStore> openApp(
  WidgetTester tester,
  FakeBackend backend, {
  DateTime Function()? clock,
  FakeGooglePicker? google,
}) async {
  final store = MemoryTokenStore();
  google ??= FakeGooglePicker();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        tokenStoreProvider.overrideWithValue(store),
        httpAdapterProvider.overrideWithValue(backend),
        googleAccountPickerProvider.overrideWithValue(google),
        pushMessagingProvider.overrideWithValue(FakePush()),
        if (clock != null) clockProvider.overrideWithValue(clock),
      ],
      child: const SkinCareApp(),
    ),
  );
  await tester.pumpAndSettle();
  return store;
}

Map<String, Object?> profile({required bool quizDone}) =>
    profileJson(quizUpToDate: quizDone);

Finder field(String label) => find.byKey(ValueKey('field-$label'));
final codeField = find.byKey(const ValueKey('code-field'));

Future<void> tapText(WidgetTester tester, String text) async {
  final target = find.text(text).last;
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('sign up → code screen → the code logs in → the skin quiz', (
    tester,
  ) async {
    final backend = FakeBackend()
      ..on('POST /auth/register', FakeAnswer(201, codeSent()))
      ..on('POST /auth/verify-email', FakeAnswer(200, tokens()))
      ..on('GET /me/profile', FakeAnswer(200, profile(quizDone: false)));
    final store = await openApp(tester, backend);

    await tapText(tester, 'Sign up with email');
    expect(find.byType(RegisterScreen), findsOneWidget);
    await tester.enterText(field('Full name'), 'Lea Haddad');
    await tester.enterText(field('Email'), 'lea@example.com');
    await tester.enterText(field('Password'), 'a long password');
    await tapText(tester, 'Create account');

    expect(find.byType(VerifyEmailScreen), findsOneWidget);
    expect(find.text('Check your inbox'), findsOneWidget);
    expect(find.textContaining('lea@example.com'), findsWidgets);
    expect(find.textContaining('expires in 10 minutes'), findsOneWidget);
    expect(find.textContaining('Resend code in 1:00'), findsOneWidget);

    // the last digit sends the code at once (no tap on Verify needed)
    await tester.enterText(codeField, '123456');
    await tester.pumpAndSettle();

    expect(backend.count('POST /auth/verify-email'), 1);
    expect(store.token, 'refresh-1');
    expect(find.byType(SkinQuizScreen), findsOneWidget);
  });

  testWidgets(
    'sign-up mistakes are shown under each box; fixing one clears it',
    (tester) async {
      final backend = FakeBackend();
      await openApp(tester, backend);
      await tapText(tester, 'Sign up with email');

      await tester.enterText(field('Email'), 'lea@');
      await tester.enterText(field('Password'), 'short');
      await tapText(tester, 'Create account');

      expect(find.text('Enter your name.'), findsOneWidget);
      expect(find.text('Enter a valid email address.'), findsOneWidget);
      expect(find.text('Use at least 8 characters.'), findsOneWidget);
      expect(backend.seen, isEmpty);

      await tester.enterText(field('Full name'), 'L');
      await tester.pump();
      expect(find.text('Enter your name.'), findsNothing);
      expect(find.text('Enter a valid email address.'), findsOneWidget);
    },
  );

  testWidgets('a taken email is shown under the email box', (tester) async {
    final backend = FakeBackend()
      ..on(
        'POST /auth/register',
        FakeAnswer(
          409,
          errorBody('email_taken', 'An account with this email already exists'),
        ),
      );
    await openApp(tester, backend);
    await tapText(tester, 'Sign up with email');
    await tester.enterText(field('Full name'), 'Lea');
    await tester.enterText(field('Email'), 'lea@example.com');
    await tester.enterText(field('Password'), 'a long password');
    await tapText(tester, 'Create account');

    expect(
      find.textContaining('already exists. Log in instead.'),
      findsOneWidget,
    );
    expect(find.byType(RegisterScreen), findsOneWidget);
  });

  testWidgets('a wrong code: the boxes turn red with the tries left', (
    tester,
  ) async {
    final backend = FakeBackend()
      ..on('POST /auth/register', FakeAnswer(201, codeSent()))
      ..on(
        'POST /auth/verify-email',
        FakeAnswer(
          400,
          errorBody('invalid_code', 'Incorrect code.', {'attempts_left': 2}),
        ),
      );
    await openApp(tester, backend);
    await tapText(tester, 'Sign up with email');
    await tester.enterText(field('Full name'), 'Lea');
    await tester.enterText(field('Email'), 'lea@example.com');
    await tester.enterText(field('Password'), 'a long password');
    await tapText(tester, 'Create account');

    await tester.enterText(codeField, '000000');
    await tester.pumpAndSettle();

    expect(find.text('Incorrect code. 2 tries left.'), findsOneWidget);

    await tester.enterText(codeField, '00000'); // editing clears the message
    await tester.pump();
    expect(find.text('Incorrect code. 2 tries left.'), findsNothing);
  });

  testWidgets('"Resend code" appears when the wait is over', (tester) async {
    var now = DateTime.utc(2026, 12, 4, 10);
    final backend = FakeBackend()
      ..on('POST /auth/register', FakeAnswer(201, codeSent(resendIn: 3)))
      ..on(
        'POST /auth/resend-verification',
        FakeAnswer(202, codeSent(resendIn: 60)),
      );
    await openApp(tester, backend, clock: () => now);
    await tapText(tester, 'Sign up with email');
    await tester.enterText(field('Full name'), 'Lea');
    await tester.enterText(field('Email'), 'lea@example.com');
    await tester.enterText(field('Password'), 'a long password');
    await tapText(tester, 'Create account');
    expect(find.text('Resend code in 0:03'), findsOneWidget);

    now = now.add(const Duration(seconds: 3));
    await tester.pump(
      const Duration(seconds: 1),
    ); // the countdown redraws itself
    await tapText(tester, 'Resend code');

    expect(backend.count('POST /auth/resend-verification'), 1);
    expect(find.text('We sent a new code to lea@example.com.'), findsOneWidget);
    expect(find.text('Resend code in 1:00'), findsOneWidget);
  });

  testWidgets('screen readers hear "Continue with Google", not "G"', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await openApp(tester, FakeBackend());

    expect(find.bySemanticsLabel('Continue with Google'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('^G')), findsNothing);
    semantics.dispose();
  });

  testWidgets('login: a wrong password gets one message for the form', (
    tester,
  ) async {
    final backend = FakeBackend()
      ..on(
        'POST /auth/login',
        FakeAnswer(
          401,
          errorBody('invalid_credentials', 'Incorrect email or password'),
        ),
      );
    await openApp(tester, backend);
    await tapText(tester, 'Log in');
    expect(find.byType(LoginScreen), findsOneWidget);

    await tester.enterText(field('Email'), 'lea@example.com');
    await tester.enterText(field('Password'), 'wrong');
    await tapText(tester, 'Log in');

    expect(find.text('Incorrect email or password.'), findsOneWidget);
  });

  testWidgets('login with the quiz done: straight to the Today tab', (
    tester,
  ) async {
    final backend = FakeBackend()
      ..on('POST /auth/login', FakeAnswer(200, tokens()))
      ..on('GET /me/profile', FakeAnswer(200, profile(quizDone: true)));
    await openApp(tester, backend);
    await tapText(tester, 'Log in');
    await tester.enterText(field('Email'), 'lea@example.com');
    await tester.enterText(field('Password'), 'a long password');
    await tapText(tester, 'Log in');

    expect(find.byType(TodayTab), findsOneWidget);
  });

  testWidgets('login of an unverified account opens the code screen', (
    tester,
  ) async {
    final backend = FakeBackend()
      ..on(
        'POST /auth/login',
        FakeAnswer(
          403,
          errorBody(
            'email_not_verified',
            'Please verify your email address first.',
          ),
        ),
      )
      ..on('POST /auth/resend-verification', FakeAnswer(202, codeSent()));
    await openApp(tester, backend);
    await tapText(tester, 'Log in');
    await tester.enterText(field('Email'), 'lea@example.com');
    await tester.enterText(field('Password'), 'a long password');
    await tapText(tester, 'Log in');

    expect(find.byType(VerifyEmailScreen), findsOneWidget);
    expect(
      find.textContaining('Please verify your email first.'),
      findsOneWidget,
    );
  });

  testWidgets('forgot → the same answer always → new password logs in', (
    tester,
  ) async {
    final backend = FakeBackend()
      ..on(
        'POST /auth/forgot-password',
        const FakeAnswer(202, {'message': 'ok'}),
      )
      ..on('POST /auth/reset-password', FakeAnswer(200, tokens()))
      ..on('GET /me/profile', FakeAnswer(200, profile(quizDone: true)));
    await openApp(tester, backend);
    await tapText(tester, 'Log in');
    await tester.enterText(field('Email'), 'lea@example.com');
    await tapText(tester, 'Forgot password?');

    // the email typed on the login screen comes along
    expect(find.byType(ForgotPasswordScreen), findsOneWidget);
    expect(find.text('lea@example.com'), findsOneWidget);
    await tapText(tester, 'Send code');
    expect(
      find.textContaining('If an account exists for this email'),
      findsOneWidget,
    );
    await tapText(tester, 'Enter the code');

    expect(find.byType(ResetPasswordScreen), findsOneWidget);
    expect(
      find.textContaining('other phones will be logged out'),
      findsOneWidget,
    );
    await tester.enterText(codeField, '654321');
    await tester.enterText(field('New password'), 'a new long password');
    await tapText(tester, 'Save and log in');

    expect(backend.count('POST /auth/reset-password'), 1);
    expect(find.byType(TodayTab), findsOneWidget);
  });

  testWidgets('forgot: changing the email asks again', (tester) async {
    final backend = FakeBackend()
      ..on(
        'POST /auth/forgot-password',
        const FakeAnswer(202, {'message': 'ok'}),
      );
    await openApp(tester, backend);
    await tapText(tester, 'Log in');
    await tapText(tester, 'Forgot password?');
    await tester.enterText(field('Email'), 'lea@example.com');
    await tapText(tester, 'Send code');
    expect(find.text('Enter the code'), findsOneWidget);

    await tester.enterText(field('Email'), 'other@example.com');
    await tester.pump();
    expect(find.text('Send code'), findsOneWidget);
  });

  testWidgets('log out from the profile: back to welcome, the server is told', (
    tester,
  ) async {
    final backend = FakeBackend()
      ..on('POST /auth/login', FakeAnswer(200, tokens()))
      ..on('POST /auth/logout', const FakeAnswer(204));
    serveProfileTab(backend, profile: profile(quizDone: true));
    final store = await openApp(tester, backend);
    await tapText(tester, 'Log in');
    await tester.enterText(field('Email'), 'lea@example.com');
    await tester.enterText(field('Password'), 'a long password');
    await tapText(tester, 'Log in');

    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();
    await tapText(tester, 'Log out');

    expect(find.text('Sign up with email'), findsOneWidget);
    expect(store.token, isNull);
    expect(backend.count('POST /auth/logout'), 1);
  });

  group('every account screen fits a small phone (360 x 640)', () {
    Future<void> small(WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }

    testWidgets('sign up, with every error showing', (tester) async {
      await small(tester);
      await openApp(tester, FakeBackend());
      await tapText(tester, 'Sign up with email');
      await tapText(tester, 'Create account');
      expect(tester.takeException(), isNull);
    });

    testWidgets('code screen', (tester) async {
      await small(tester);
      final backend = FakeBackend()
        ..on('POST /auth/register', FakeAnswer(201, codeSent()));
      await openApp(tester, backend);
      await tapText(tester, 'Sign up with email');
      await tester.enterText(field('Full name'), 'Lea');
      await tester.enterText(field('Email'), 'lea@example.com');
      await tester.enterText(field('Password'), 'a long password');
      await tapText(tester, 'Create account');
      expect(find.byType(VerifyEmailScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('login, forgot and reset', (tester) async {
      await small(tester);
      final backend = FakeBackend()
        ..on(
          'POST /auth/forgot-password',
          const FakeAnswer(202, {'message': 'ok'}),
        );
      await openApp(tester, backend);
      await tapText(tester, 'Log in');
      await tapText(tester, 'Log in'); // with both errors
      expect(tester.takeException(), isNull);
      await tester.enterText(field('Email'), 'lea@example.com');
      await tapText(tester, 'Forgot password?');
      await tapText(tester, 'Send code');
      expect(tester.takeException(), isNull);
      await tapText(tester, 'Enter the code');
      await tapText(tester, 'Save and log in'); // with both errors
      expect(find.byType(ResetPasswordScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
