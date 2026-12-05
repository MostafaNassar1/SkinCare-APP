import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/core/auth/auth_interceptor.dart';
import 'package:skincare/core/auth/profile_gate.dart';
import 'package:skincare/core/auth/session_manager.dart';
import 'package:skincare/core/auth/token_store.dart';
import 'package:skincare/core/network/api_client.dart';
import 'package:skincare/core/router/routes.dart';

import '../support/fake_backend.dart';

const unknown = SessionStatus.unknown;
const signedOut = SessionStatus.signedOut;
const signedIn = SessionStatus.signedIn;

void main() {
  group('where the app goes (appRedirect)', () {
    test('while the saved login is read: the splash screen', () {
      expect(appRedirect(Routes.today, unknown, GateState.idle), Routes.splash);
      expect(appRedirect(Routes.splash, unknown, GateState.idle), isNull);
    });

    test('signed out: welcome, or a sign-up / login screen', () {
      expect(
        appRedirect(Routes.splash, signedOut, GateState.idle),
        Routes.welcome,
      );
      expect(
        appRedirect(Routes.today, signedOut, GateState.idle),
        Routes.welcome,
      );
      expect(
        appRedirect(Routes.onboarding, signedOut, GateState.idle),
        Routes.welcome,
      );
      expect(appRedirect(Routes.welcome, signedOut, GateState.idle), isNull);
      expect(appRedirect('/auth/login', signedOut, GateState.idle), isNull);
      // a lookalike path is not a public screen
      expect(
        appRedirect('/authors', signedOut, GateState.idle),
        Routes.welcome,
      );
    });

    test('signed in, profile being checked: the splash screen', () {
      expect(
        appRedirect(Routes.welcome, signedIn, GateState.loading),
        Routes.splash,
      );
      expect(
        appRedirect(Routes.today, signedIn, GateState.idle),
        Routes.splash,
      );
    });

    test('signed in, quiz missing or out of date: the quiz, nothing else', () {
      expect(
        appRedirect(Routes.today, signedIn, GateState.needsQuiz),
        Routes.onboarding,
      );
      expect(
        appRedirect(Routes.profile, signedIn, GateState.needsQuiz),
        Routes.onboarding,
      );
      expect(
        appRedirect(Routes.onboarding, signedIn, GateState.needsQuiz),
        isNull,
      );
      // the screens after the quiz (result, allergies) are part of onboarding
      for (final page in [
        Routes.onboardingResult,
        Routes.onboardingAllergies,
      ]) {
        expect(
          appRedirect(page, signedIn, GateState.needsQuiz),
          isNull,
          reason: page,
        );
      }
      expect(
        appRedirect('/onboardingx', signedIn, GateState.needsQuiz),
        Routes.onboarding,
      );
    });

    test('signed in and ready: the tabs, never back to welcome or login', () {
      expect(
        appRedirect(Routes.splash, signedIn, GateState.ready),
        Routes.today,
      );
      expect(
        appRedirect(Routes.welcome, signedIn, GateState.ready),
        Routes.today,
      );
      expect(
        appRedirect('/auth/login', signedIn, GateState.ready),
        Routes.today,
      );
      expect(
        appRedirect(Routes.onboarding, signedIn, GateState.ready),
        Routes.today,
      );
      expect(
        appRedirect(Routes.onboardingAllergies, signedIn, GateState.ready),
        Routes.today,
      );
      for (final tab in Routes.tabs) {
        expect(
          appRedirect(tab, signedIn, GateState.ready),
          isNull,
          reason: tab,
        );
      }
    });

    test('debug pages are reachable in every state', () {
      for (final status in SessionStatus.values) {
        expect(appRedirect(Routes.devGallery, status, GateState.idle), isNull);
      }
    });
  });

  group('the profile gate', () {
    late FakeBackend backend;
    late SessionManager session;
    late ProfileGate gate;

    setUp(() {
      backend = FakeBackend();
      final store = MemoryTokenStore();
      session = SessionManager(
        store: store,
        refreshDio: createDio('http://x')..httpClientAdapter = backend,
      );
      final dio = createDio('http://x')..httpClientAdapter = backend;
      dio.interceptors.add(AuthInterceptor(session, dio));
      gate = ProfileGate(session, ApiClient(dio));
    });

    Future<void> signIn() => session.signIn(
      const TokenPair(accessToken: 'a', refreshToken: 'r', expiresIn: 900),
    );

    /// Waits until the gate has its answer (2 seconds at most).
    Future<void> settle() async {
      for (var i = 0; i < 200 && gate.state == GateState.loading; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }

    Map<String, Object?> profile({required bool upToDate}) => {
      'id': 1,
      'skin': {'skin_quiz_up_to_date': upToDate},
    };

    test('quiz up to date: into the app', () async {
      backend.on('GET /me/profile', FakeAnswer(200, profile(upToDate: true)));

      await signIn();
      expect(gate.state, GateState.loading);
      await settle();

      expect(gate.state, GateState.ready);
    });

    test('quiz never taken or questions added since: the quiz first', () async {
      backend.on('GET /me/profile', FakeAnswer(200, profile(upToDate: false)));

      await signIn();
      await settle();

      expect(gate.state, GateState.needsQuiz);

      gate.quizCompleted();
      expect(gate.state, GateState.ready);
    });

    test('no internet: the user is not kept out', () async {
      backend.on('GET /me/profile', const FakeAnswer.unreachable());

      await signIn();
      await settle();

      expect(gate.state, GateState.ready);
    });

    test(
      'signing out resets it; an answer for the old session is ignored',
      () async {
        backend.on(
          'GET /me/profile',
          FakeAnswer(
            200,
            profile(upToDate: true),
            const {},
            const Duration(milliseconds: 50),
          ),
        );

        await signIn();
        await session.signOutLocally();
        await Future<void>.delayed(const Duration(milliseconds: 80));

        expect(gate.state, GateState.idle);
      },
    );
  });
}
