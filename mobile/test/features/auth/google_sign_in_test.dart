import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/features/shell/today_tab.dart';
import 'package:skincare/core/auth/session_manager.dart';
import 'package:skincare/features/auth/controllers/auth_controllers.dart';
import 'package:skincare/features/auth/data/auth_repository.dart';
import 'package:skincare/features/auth/data/google_account_picker.dart';
import 'package:skincare/features/onboarding/screens/onboarding_screens.dart';

import '../../support/fake_backend.dart';
import '../../support/fake_google.dart';
import 'auth_screens_test.dart' show openApp;
import 'auth_test_support.dart';

Map<String, Object?> googleAnswer({required bool isNew}) => {
  ...tokens(refresh: 'r-google'),
  'is_new_user': isNew,
};

void main() {
  group('repository', () {
    late AuthHarness h;
    setUp(() => h = AuthHarness());

    test("Google's ID token is sent; the answer logs in", () async {
      // an old login is still on the phone (about to expire): it must not be renewed or sent
      await h.session.signIn(
        const TokenPair(
          accessToken: 'old',
          refreshToken: 'r-old',
          expiresIn: 5,
        ),
      );
      h.backend.on(
        'POST /auth/google',
        FakeAnswer(200, googleAnswer(isNew: true)),
      );

      final isNew = await h.read(authRepositoryProvider).google('the-id-token');

      expect(h.lastBody('POST /auth/google'), {'id_token': 'the-id-token'});
      expect(isNew, isTrue);
      expect(h.session.isSignedIn, isTrue);
      expect(h.store.token, 'r-google');
      // like the other account calls: never carries or renews a login
      expect(h.backend.count('POST /auth/refresh'), 0);
      expect(
        h.backend.seen.single.headers.containsKey('Authorization'),
        isFalse,
      );
    });

    test('logout also forgets the Google account in the app', () async {
      await h.session.signIn(
        const TokenPair(accessToken: 'a', refreshToken: 'r', expiresIn: 900),
      );
      h.backend.on('POST /auth/logout', const FakeAnswer(204));

      await h.read(authRepositoryProvider).logout();

      expect(h.google.signOuts, 1);
    });
  });

  group('controller', () {
    late AuthHarness h;
    setUp(() => h = AuthHarness());

    GoogleSignInController controller() =>
        h.read(googleSignInControllerProvider.notifier);
    String? message() =>
        h.container.read(googleSignInControllerProvider).message;

    test(
      'closing the Google sheet is not an error and sends nothing',
      () async {
        h.google.next = null;

        expect(await controller().signIn(), isFalse);

        expect(message(), isNull);
        expect(h.container.read(googleSignInControllerProvider).busy, isFalse);
        expect(h.backend.seen, isEmpty);
      },
    );

    test('Google sign-in unavailable on the phone: its message', () async {
      h.google.next = const GooglePickerException('Not available here.');

      await controller().signIn();

      expect(message(), 'Not available here.');
      expect(h.backend.seen, isEmpty);
    });

    test('the email belongs to another Google account: what to do', () async {
      h.backend.on(
        'POST /auth/google',
        FakeAnswer(
          409,
          errorBody(
            'google_account_mismatch',
            'This email is already linked to a different Google account.',
          ),
        ),
      );

      await controller().signIn();

      expect(
        message(),
        contains('Use that Google account, or log in with your email'),
      );
      expect(h.session.isSignedIn, isFalse);
    });

    test(
      "Google's servers unreachable from the backend: the server's message",
      () async {
        h.backend.on(
          'POST /auth/google',
          FakeAnswer(
            503,
            errorBody(
              'google_sign_in_unavailable',
              'Google sign-in is not available right now. Please try again later.',
            ),
          ),
        );

        await controller().signIn();

        expect(
          message(),
          'Google sign-in is not available right now. Please try again later.',
        );
      },
    );

    test('a double tap opens the sheet once', () async {
      h.backend.on(
        'POST /auth/google',
        FakeAnswer(
          200,
          googleAnswer(isNew: false),
          const {},
          const Duration(milliseconds: 30),
        ),
      );

      await Future.wait([controller().signIn(), controller().signIn()]);

      expect(h.google.picks, 1);
      expect(h.backend.count('POST /auth/google'), 1);
    });
  });

  group('screens', () {
    testWidgets('welcome → Google → a new account goes to the skin quiz', (
      tester,
    ) async {
      final backend = FakeBackend()
        ..on('POST /auth/google', FakeAnswer(200, googleAnswer(isNew: true)))
        ..on(
          'GET /me/profile',
          const FakeAnswer(200, {
            'id': 7,
            'skin': {'skin_quiz_up_to_date': false},
          }),
        );
      await openApp(tester, backend);

      await tester.tap(find.text('Continue with Google'));
      await tester.pumpAndSettle();

      expect(find.byType(SkinQuizScreen), findsOneWidget);
    });

    testWidgets('before the quiz, "Log out" goes back to welcome', (
      tester,
    ) async {
      final google = FakeGooglePicker();
      final backend = FakeBackend()
        ..on('POST /auth/google', FakeAnswer(200, googleAnswer(isNew: true)))
        ..on(
          'GET /me/profile',
          const FakeAnswer(200, {
            'id': 7,
            'skin': {'skin_quiz_up_to_date': false},
          }),
        )
        ..on('POST /auth/logout', const FakeAnswer(204));
      await openApp(tester, backend, google: google);
      await tester.tap(find.text('Continue with Google'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Log out'));
      await tester.pumpAndSettle();

      expect(find.text('Sign up with email'), findsOneWidget);
      expect(backend.count('POST /auth/logout'), 1);
      expect(google.signOuts, 1);
    });

    testWidgets('login screen → Google → an existing account goes to Today', (
      tester,
    ) async {
      final backend = FakeBackend()
        ..on('POST /auth/google', FakeAnswer(200, googleAnswer(isNew: false)))
        ..on(
          'GET /me/profile',
          const FakeAnswer(200, {
            'id': 7,
            'skin': {'skin_quiz_up_to_date': true},
          }),
        );
      await openApp(tester, backend);
      await tester.ensureVisible(find.text('Log in'));
      await tester.tap(find.text('Log in'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Continue with Google'));
      await tester.tap(find.text('Continue with Google'));
      await tester.pumpAndSettle();

      expect(find.byType(TodayTab), findsOneWidget);
    });

    testWidgets('a refusal is shown once, and the button works again', (
      tester,
    ) async {
      final google = FakeGooglePicker();
      final backend = FakeBackend()
        ..on(
          'POST /auth/google',
          FakeAnswer(
            401,
            errorBody(
              'google_email_not_verified',
              'The email of this Google account is not verified.',
            ),
          ),
        );
      await openApp(tester, backend, google: google);

      await tester.tap(find.text('Continue with Google'));
      await tester.pumpAndSettle();

      expect(
        find.textContaining("email is not verified, so it can't be used here"),
        findsOneWidget,
      );
      expect(
        find.text('Sign up with email'),
        findsOneWidget,
      ); // still on welcome

      // the message goes away by itself (it covers the bottom of a small screen meanwhile)
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
      await tester.tap(find.text('Continue with Google'));
      await tester.pumpAndSettle();
      expect(google.picks, 2);
    });

    testWidgets('closing the sheet: still on welcome, no message', (
      tester,
    ) async {
      final google = FakeGooglePicker()..next = null;
      await openApp(tester, FakeBackend(), google: google);

      await tester.tap(find.text('Continue with Google'));
      await tester.pumpAndSettle();

      expect(find.byType(SnackBar), findsNothing);
      expect(find.text('Sign up with email'), findsOneWidget);
    });
  });
}
