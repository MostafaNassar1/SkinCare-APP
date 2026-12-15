import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/features/scans/screens/scan_tab.dart';
import 'package:skincare/features/shell/today_tab.dart';
import 'package:skincare/app.dart';
import 'package:skincare/core/auth/token_store.dart';
import 'package:skincare/core/network/backend_status.dart';
import 'package:skincare/core/providers.dart';
import 'package:skincare/core/push/push_messaging.dart';
import 'package:skincare/core/theme/app_theme.dart';
import 'package:skincare/core/widgets/app_logo.dart';
import 'package:skincare/features/auth/data/google_account_picker.dart';
import 'package:skincare/features/dev/connection_screen.dart';
import 'package:skincare/features/onboarding/screens/onboarding_screens.dart';

import 'support/fake_backend.dart';
import 'support/fake_google.dart';
import 'support/fake_push.dart';
import 'support/profile_answers.dart';

class ScriptedChecker extends BackendStatusChecker {
  ScriptedChecker(this.answers) : super(Dio());

  final List<BackendStatus> answers;

  @override
  Future<BackendStatus> check() async => answers.removeAt(0);
}

/// The whole app on a fake backend, with a saved login or none.
Future<FakeBackend> startApp(
  WidgetTester tester, {
  String? savedLogin,
  Map<String, Object?>? profile,
}) async {
  final google = FakeGooglePicker();
  final backend = FakeBackend()
    ..on(
      'POST /auth/refresh',
      const FakeAnswer(200, {
        'access_token': 'a2',
        'refresh_token': 'r2',
        'token_type': 'bearer',
        'expires_in': 900,
      }),
    );
  if (profile != null) serveProfileTab(backend, profile: profile);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        tokenStoreProvider.overrideWithValue(MemoryTokenStore(savedLogin)),
        httpAdapterProvider.overrideWithValue(backend),
        googleAccountPickerProvider.overrideWithValue(google),
        pushMessagingProvider.overrideWithValue(FakePush()),
      ],
      child: const SkinCareApp(),
    ),
  );
  await tester.pumpAndSettle();
  return backend;
}

final readyProfile = profileJson();

void main() {
  group('first screen', () {
    testWidgets('no saved login: the welcome screen', (tester) async {
      await startApp(tester);

      expect(find.text('Sign up with email'), findsOneWidget);
      expect(find.byType(AppLogo), findsOneWidget);
    });

    testWidgets('a saved login and an up-to-date quiz: the Today tab', (
      tester,
    ) async {
      final backend = await startApp(
        tester,
        savedLogin: 'r1',
        profile: readyProfile,
      );

      expect(find.byType(TodayTab), findsOneWidget);
      expect(
        backend.count('POST /auth/refresh'),
        1,
      ); // a fresh access token first
      expect(backend.seen.last.headers['Authorization'], 'Bearer a2');
    });

    testWidgets('a saved login but the quiz is out of date: the quiz', (
      tester,
    ) async {
      await startApp(
        tester,
        savedLogin: 'r1',
        profile: {
          'id': 1,
          'skin': {'skin_quiz_up_to_date': false},
        },
      );

      expect(find.byType(SkinQuizScreen), findsOneWidget);
      expect(find.text('Today'), findsNothing); // no tabs before the quiz
    });
  });

  testWidgets('the tabs: Scan in the centre, Profile, and logging out', (
    tester,
  ) async {
    await startApp(tester, savedLogin: 'r1', profile: readyProfile);

    await tester.tap(find.bySemanticsLabel('Scan'));
    await tester.pumpAndSettle();
    expect(find.byType(ScanTab), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Profile'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Log out'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Log out'));
    await tester.pumpAndSettle();

    expect(find.text('Sign up with email'), findsOneWidget);
  });

  testWidgets('welcome: sign up and log in lead to the account screens', (
    tester,
  ) async {
    await startApp(tester);

    expect(
      find.text('Not a medical app: it points out visible skin concerns only.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Sign up with email'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Create your account'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Log in'));
    await tester.tap(find.text('Log in'));
    await tester.pumpAndSettle();
    expect(find.text('Welcome back'), findsOneWidget);
  });

  testWidgets('welcome fits a small phone (360 x 640) without overflowing', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await startApp(tester);

    expect(tester.takeException(), isNull);
    expect(find.text('Sign up with email'), findsOneWidget);
  });

  group('connection check (debug)', () {
    Widget screen(List<BackendStatus> answers) => MaterialApp(
      theme: buildAppTheme(),
      home: ConnectionScreen(
        checker: ScriptedChecker(answers),
        baseUrl: 'http://127.0.0.1:8000',
      ),
    );

    testWidgets('shows that the backend is reachable', (tester) async {
      await tester.pumpWidget(screen([BackendStatus.connected]));
      await tester.pumpAndSettle();

      expect(find.text('Connected to the backend'), findsOneWidget);
    });

    testWidgets('explains what to check, and tries again', (tester) async {
      await tester.pumpWidget(
        screen([BackendStatus.unreachable, BackendStatus.connected]),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Cannot reach the backend'), findsOneWidget);

      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();

      expect(find.text('Connected to the backend'), findsOneWidget);
    });
  });
}
