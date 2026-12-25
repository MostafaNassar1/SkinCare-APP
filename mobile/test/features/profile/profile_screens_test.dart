import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/app.dart';
import 'package:skincare/core/auth/token_store.dart';
import 'package:skincare/core/device/device_location.dart';
import 'package:skincare/core/device/device_time_zone.dart';
import 'package:skincare/core/providers.dart';
import 'package:skincare/core/push/push_messaging.dart';
import 'package:skincare/core/widgets/time_sheet.dart';
import 'package:skincare/features/auth/data/google_account_picker.dart';
import 'package:skincare/features/onboarding/screens/onboarding_screens.dart';
import 'package:skincare/features/profile/screens/account_screens.dart';
import 'package:skincare/features/profile/screens/edit_profile_screen.dart';
import 'package:skincare/features/profile/screens/profile_screen.dart';
import 'package:skincare/features/profile/screens/profile_widgets.dart';
import 'package:skincare/features/profile/screens/reminders_screen.dart';

import '../../support/fake_backend.dart';
import '../../support/fake_device.dart';
import '../../support/fake_google.dart';
import '../../support/fake_push.dart';
import '../../support/profile_answers.dart';
import '../onboarding/onboarding_test.dart'
    show ingredientsJson, quizJson, resultJson;

class App {
  App(this.backend, this.store, this.location, this.google);

  final FakeBackend backend;
  final MemoryTokenStore store;
  final FakeLocation location;
  final FakeGooglePicker google;

  Map<String, dynamic> lastBody(String route) =>
      backend.seen.lastWhere((r) => '${r.method} ${r.path}' == route).body
          as Map<String, dynamic>;
}

/// The whole app, signed in, on the Profile tab.
Future<App> openProfile(
  WidgetTester tester, {
  Map<String, Object?>? profile,
  void Function(FakeBackend backend)? before,
}) async {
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
  serveProfileTab(backend, profile: profile);
  before?.call(backend);
  final store = MemoryTokenStore('r1');
  final location = FakeLocation();
  final google = FakeGooglePicker();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        tokenStoreProvider.overrideWithValue(store),
        httpAdapterProvider.overrideWithValue(backend),
        googleAccountPickerProvider.overrideWithValue(google),
        pushMessagingProvider.overrideWithValue(FakePush()),
        deviceLocationProvider.overrideWithValue(location),
        deviceTimeZoneProvider.overrideWithValue(FakeTimeZone('Asia/Beirut')),
      ],
      child: const SkinCareApp(),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.bySemanticsLabel('Profile'));
  await tester.pumpAndSettle();
  return App(backend, store, location, google);
}

Future<void> tap(WidgetTester tester, String label) async {
  final target = find.text(label).last;
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Finder field(String name) => find.byKey(ValueKey('field-$name'));

void small(WidgetTester tester) {
  tester.view.physicalSize = const Size(360, 640);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets('14: the Profile tab in the server\'s words', (tester) async {
    await openProfile(tester);

    expect(find.byType(ProfileScreen), findsOneWidget);
    expect(find.text('Aya Haddad'), findsOneWidget);
    expect(find.text('aya@example.com'), findsOneWidget);
    expect(find.text('Combination · retake the quiz'), findsOneWidget);
    expect(find.text('Fragrance, Essential Oils'), findsOneWidget);
    expect(find.text('Morning 08:00 · Evening 21:00'), findsOneWidget);
    expect(find.text('Change password'), findsOneWidget);
    expect(find.text('Delete my account'), findsOneWidget);
    expect(
      find.text('SkinCare $appVersionLabel · Licences and photo credits'),
      findsOneWidget,
    );
  });

  testWidgets('Google-only: "Add a password"', (tester) async {
    await openProfile(
      tester,
      profile: profileJson(hasPassword: false, provider: 'google'),
    );
    expect(find.text('Add a password'), findsOneWidget);
    expect(find.text('You sign in with Google'), findsOneWidget);
  });

  testWidgets('the profile could not load: "No connection", Try again', (
    tester,
  ) async {
    await openProfile(
      tester,
      before: (backend) => backend.answers['GET /me/reminders'] = [
        const FakeAnswer.unreachable(),
        FakeAnswer(200, remindersJson()),
      ],
    );
    expect(find.text('No connection'), findsOneWidget);

    await tap(tester, 'Try again');
    expect(find.text('Aya Haddad'), findsOneWidget);
  });

  testWidgets('pregnancy: explained, then saved at once', (tester) async {
    final app = await openProfile(tester);
    app.backend.on(
      'PATCH /me/profile',
      FakeAnswer(200, profileJson(pregnant: true)),
    );

    await tap(tester, 'Pregnancy or breastfeeding');
    expect(find.textContaining('retinoids'), findsOneWidget);
    await tap(tester, 'Yes');

    expect(app.lastBody('PATCH /me/profile'), {
      'is_pregnant_or_breastfeeding': true,
    });
    expect(find.text('Yes'), findsOneWidget);
  });

  group('15 edit profile', () {
    testWidgets('only the changed name is sent; back on the tab', (
      tester,
    ) async {
      final app = await openProfile(tester);
      app.backend
        ..on('PATCH /me/profile', FakeAnswer(200, profileJson(name: 'Aya H.')))
        // the tab reads the profile again when the screen closes
        ..answers['GET /me/profile'] = [
          FakeAnswer(200, profileJson(name: 'Aya H.')),
        ];

      await tester.tap(find.byTooltip('Edit profile'));
      await tester.pumpAndSettle();
      expect(find.byType(EditProfileScreen), findsOneWidget);
      expect(find.text('Asia/Beirut'), findsOneWidget);
      expect(find.text('Automatic'), findsOneWidget);
      expect(find.text('14 Mar 2003'), findsOneWidget);

      await tester.enterText(field('full_name'), 'Aya H.');
      await tap(tester, 'Save');

      expect(app.lastBody('PATCH /me/profile'), {'full_name': 'Aya H.'});
      expect(find.byType(EditProfileScreen), findsNothing);
      expect(find.text('Profile saved'), findsOneWidget);
      expect(find.text('Aya H.'), findsOneWidget);
    });

    testWidgets('a wrong phone is shown under its box, nothing sent', (
      tester,
    ) async {
      final app = await openProfile(tester);
      await tester.tap(find.byTooltip('Edit profile'));
      await tester.pumpAndSettle();

      await tester.enterText(field('phone_number'), 'call me');
      await tap(tester, 'Save');

      expect(
        find.textContaining('Please enter a phone number'),
        findsOneWidget,
      );
      expect(app.backend.count('PATCH /me/profile'), 0);
    });

    testWidgets('leaving with changes asks first', (tester) async {
      final app = await openProfile(tester);
      await tester.tap(find.byTooltip('Edit profile'));
      await tester.pumpAndSettle();

      await tester.enterText(field('skin_notes'), 'Gets red after showers');
      await tester
          .pump(); // the screen rebuilds after typing (always so on a phone)
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Discard your changes?'), findsOneWidget);

      await tap(tester, 'Keep editing');
      expect(find.byType(EditProfileScreen), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(tester, 'Discard');
      expect(find.byType(EditProfileScreen), findsNothing);
      expect(app.backend.count('PATCH /me/profile'), 0);
    });

    testWidgets('no change: Save just closes', (tester) async {
      final app = await openProfile(tester);
      await tester.tap(find.byTooltip('Edit profile'));
      await tester.pumpAndSettle();
      await tap(tester, 'Save');
      expect(find.byType(EditProfileScreen), findsNothing);
      expect(app.backend.count('PATCH /me/profile'), 0);
    });
  });

  group('16 reminders and forecast', () {
    testWidgets('a switch is saved at once', (tester) async {
      final app = await openProfile(tester);
      app.backend.on(
        'PATCH /me/reminders',
        FakeAnswer(200, remindersJson(appointments: false)),
      );
      await tap(tester, 'Reminders and forecast');
      expect(find.byType(RemindersScreen), findsOneWidget);
      expect(find.text('8:00 AM'), findsOneWidget);

      await tester.tap(find.byType(Switch).last);
      await tester.pumpAndSettle();

      expect(app.lastBody('PATCH /me/reminders'), {
        'appointment_reminders': false,
      });
      expect(tester.widget<Switch>(find.byType(Switch).last).value, isFalse);
    });

    testWidgets('tapping the row flips its switch too', (tester) async {
      final app = await openProfile(tester);
      app.backend.on(
        'PATCH /me/reminders',
        FakeAnswer(200, remindersJson(forecast: false)),
      );
      await tap(tester, 'Reminders and forecast');

      await tap(tester, 'Daily skin forecast');

      expect(app.lastBody('PATCH /me/reminders'), {'daily_forecast': false});
    });

    // real phone, 2026-12-25: Android's round clock was the old design; the approved AM / PM
    // sheet of the calendar is used, the morning locked to AM and the evening to PM
    testWidgets('a time row opens the AM / PM sheet (never the round clock)', (
      tester,
    ) async {
      final app = await openProfile(tester);
      app.backend.on('PATCH /me/reminders', FakeAnswer(200, remindersJson()));
      await tap(tester, 'Reminders and forecast');

      await tap(tester, 'Evening');
      expect(find.byType(TimePickerDialog), findsNothing);
      expect(find.byType(TimeSheet), findsOneWidget);
      expect(find.text('Evening reminder'), findsOneWidget);
      expect(find.text('9:00 PM'), findsWidgets);

      // AM cannot be chosen for the evening
      await tester.tap(find.byKey(const ValueKey('time-am')));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('time-chosen')),
          matching: find.text('9:00 PM'),
        ),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('hour-10')));
      await tester.tap(find.byKey(const ValueKey('minute-30')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('time-done')));
      await tester.pumpAndSettle();

      expect(app.lastBody('PATCH /me/reminders'), {'evening_time': '22:30'});
    });

    testWidgets('the morning time is AM only', (tester) async {
      final app = await openProfile(tester);
      app.backend.on('PATCH /me/reminders', FakeAnswer(200, remindersJson()));
      await tap(tester, 'Reminders and forecast');

      await tap(tester, 'Morning');
      await tester.tap(find.byKey(const ValueKey('time-pm')));
      await tester.tap(find.byKey(const ValueKey('hour-7')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('time-done')));
      await tester.pumpAndSettle();

      expect(app.lastBody('PATCH /me/reminders'), {'morning_time': '07:00'});
    });

    testWidgets('the reminder sheet fits a small phone at 200 % text', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await openProfile(tester);
      await tap(tester, 'Reminders and forecast');
      await tap(tester, 'Evening');
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('time-done')), findsOneWidget);
    });

    testWidgets('a refused switch goes back, with the message', (tester) async {
      final app = await openProfile(tester);
      app.backend.on('PATCH /me/reminders', const FakeAnswer.unreachable());
      await tap(tester, 'Reminders and forecast');

      await tester.tap(find.byType(Switch).first);
      await tester.pumpAndSettle();

      expect(tester.widget<Switch>(find.byType(Switch).first).value, isTrue);
      expect(find.byType(SnackBar), findsOneWidget);
    });

    testWidgets('location: added, shown as "about 1 km", never a place', (
      tester,
    ) async {
      final app = await openProfile(tester);
      app.backend.on('PUT /me/location', const FakeAnswer(200, savedLocation));
      await tap(tester, 'Reminders and forecast');
      expect(find.textContaining('No location yet'), findsOneWidget);

      await tap(tester, 'Add');

      expect(app.location.asks, 1);
      expect(find.text('Location saved (about 1 km)'), findsOneWidget);
      expect(find.text('Update'), findsOneWidget);
    });

    testWidgets('location not allowed: why, and the settings page', (
      tester,
    ) async {
      final app = await openProfile(tester);
      app.location.next = LocationProblem.deniedForever;
      await tap(tester, 'Reminders and forecast');

      await tap(tester, 'Add');
      expect(find.textContaining('not allowed for SkinCare'), findsOneWidget);
      await tap(tester, 'Open settings');
      expect(app.location.settingsOpened, [LocationProblem.deniedForever]);
      expect(app.backend.count('PUT /me/location'), 0);
    });
  });

  testWidgets('allergies from the profile: saved, then back on the tab', (
    tester,
  ) async {
    final app = await openProfile(tester);
    app.backend
      ..on('GET /ingredients', FakeAnswer(200, ingredientsJson))
      ..on('PUT /me/allergies', const FakeAnswer(200, allergiesJson));
    final readsBefore = app.backend.count('GET /me/allergies');

    await tap(tester, 'Allergies');
    expect(find.byType(AllergiesScreen), findsOneWidget);
    await tap(tester, 'Save');

    expect(app.backend.count('PUT /me/allergies'), 1);
    expect(find.byType(ProfileScreen), findsOneWidget);
    expect(
      app.backend.count('GET /me/allergies'),
      greaterThan(readsBefore + 1),
      reason: 'the screen read them, then the tab read them again',
    );
  });

  testWidgets('retaking the quiz: no "Log out", "Done" back to the tab', (
    tester,
  ) async {
    final app = await openProfile(tester);
    app.backend
      ..on('GET /skin-quiz', FakeAnswer(200, quizJson()))
      ..on('POST /me/skin-quiz', FakeAnswer(200, resultJson()));

    await tap(tester, 'Skin profile');
    expect(find.byType(SkinQuizScreen), findsOneWidget);
    expect(find.text('Log out'), findsNothing);
    expect(find.byType(BackButton), findsOneWidget);

    await tap(tester, 'Shiny all over');
    await tap(tester, 'Next');
    await tap(tester, 'Often');
    await tap(tester, 'Next');
    await tap(tester, 'Sometimes burns');
    await tap(tester, 'See my result');
    expect(find.byType(SkinResultScreen), findsOneWidget);
    expect(find.textContaining('retake the quiz any time'), findsNothing);

    final reads = app.backend.count('GET /me/profile');
    await tap(tester, 'Done');
    expect(find.byType(ProfileScreen), findsOneWidget);
    expect(app.backend.count('GET /me/profile'), greaterThan(reads));
  });

  testWidgets('17 add a password: code by email, then saved', (tester) async {
    final app = await openProfile(
      tester,
      profile: profileJson(hasPassword: false, provider: 'google'),
    );
    app.backend
      ..on(
        'POST /auth/forgot-password',
        const FakeAnswer(202, {'message': 'ok'}),
      )
      ..on(
        'POST /auth/reset-password',
        const FakeAnswer(200, {
          'access_token': 'a3',
          'refresh_token': 'r3',
          'token_type': 'bearer',
          'expires_in': 900,
          'user': {
            'id': 7,
            'full_name': 'Aya Haddad',
            'email': 'aya@example.com',
            'email_verified': true,
            'auth_provider': 'google',
            'created_at': '2026-12-01T10:00:00Z',
          },
        }),
      );

    await tap(tester, 'Add a password');
    expect(find.byType(PasswordIntroScreen), findsOneWidget);
    expect(find.text('To aya@example.com'), findsOneWidget);
    await tap(tester, 'Send me a code');
    expect(
      find.text('We sent a 6-digit code to aya@example.com.'),
      findsOneWidget,
    );
    expect(app.lastBody('POST /auth/forgot-password'), {
      'email': 'aya@example.com',
    });

    await tester.enterText(find.byKey(const ValueKey('code-field')), '123456');
    await tester.enterText(
      find.byKey(const ValueKey('field-New password')),
      'a long new password',
    );
    await tap(tester, 'Save password');

    expect(app.lastBody('POST /auth/reset-password'), {
      'email': 'aya@example.com',
      'code': '123456',
      'new_password': 'a long new password',
    });
    expect(find.byType(ProfileScreen), findsOneWidget);
    expect(find.textContaining('Password saved'), findsOneWidget);
    expect(app.store.token, 'r3', reason: 'the new login is kept');
  });

  group('18 delete account', () {
    testWidgets('with the password: gone, back to welcome', (tester) async {
      final app = await openProfile(tester);
      app.backend.on('DELETE /me', const FakeAnswer(204));

      await tap(tester, 'Delete my account');
      expect(find.byType(DeleteAccountScreen), findsOneWidget);
      expect(find.text('Your scans and their photos'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('field-Password')),
        'my password',
      );
      await tap(tester, 'Delete my account forever');

      expect(app.lastBody('DELETE /me'), {'password': 'my password'});
      expect(find.text('Sign up with email'), findsOneWidget);
      expect(find.text('Your account was deleted.'), findsOneWidget);
      expect(app.store.token, isNull);
    });

    testWidgets('wrong password: said under the box, still here', (
      tester,
    ) async {
      final app = await openProfile(tester);
      app.backend.on(
        'DELETE /me',
        FakeAnswer(
          403,
          errorBody('reauthentication_failed', 'Incorrect password'),
        ),
      );
      await tap(tester, 'Delete my account');
      await tester.enterText(
        find.byKey(const ValueKey('field-Password')),
        'nope',
      );
      await tap(tester, 'Delete my account forever');

      expect(find.text('Incorrect password.'), findsOneWidget);
      expect(find.byType(DeleteAccountScreen), findsOneWidget);
    });

    testWidgets('Google-only: confirmed with the Google sheet', (tester) async {
      final app = await openProfile(
        tester,
        profile: profileJson(hasPassword: false, provider: 'google'),
      );
      app.backend.on('DELETE /me', const FakeAnswer(204));
      await tap(tester, 'Delete my account');

      expect(find.byKey(const ValueKey('field-Password')), findsNothing);
      await tap(tester, 'Delete my account forever');
      expect(app.lastBody('DELETE /me'), {
        'google_id_token': 'google-id-token',
      });
      expect(find.text('Sign up with email'), findsOneWidget);
    });

    testWidgets('"Keep my account" goes back', (tester) async {
      final app = await openProfile(tester);
      await tap(tester, 'Delete my account');
      await tap(tester, 'Keep my account');
      expect(find.byType(ProfileScreen), findsOneWidget);
      expect(app.backend.count('DELETE /me'), 0);
    });
  });

  testWidgets('log out from the profile', (tester) async {
    final app = await openProfile(tester);
    app.backend.on('POST /auth/logout', const FakeAnswer(204));
    await tap(tester, 'Log out');
    expect(find.text('Sign up with email'), findsOneWidget);
    expect(app.backend.count('POST /auth/logout'), 1);
  });

  testWidgets('the licences page opens from the bottom line', (tester) async {
    await openProfile(tester);
    await tap(tester, 'SkinCare $appVersionLabel · Licences and photo credits');
    expect(find.byType(LicensePage), findsOneWidget);
  });

  test('the version shown is the one in pubspec.yaml', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final version = RegExp(
      r'^version:\s*(\d+)\.(\d+)\.',
      multiLine: true,
    ).firstMatch(pubspec)!;
    expect(appVersionLabel, '${version[1]}.${version[2]}');
  });

  testWidgets('every profile screen fits a small phone (360 x 640)', (
    tester,
  ) async {
    small(tester);
    final app = await openProfile(tester);
    app.backend.on(
      'POST /auth/forgot-password',
      const FakeAnswer(202, {'message': 'ok'}),
    );
    expect(tester.takeException(), isNull);

    Future<void> visit(String row, {Future<void> Function()? inside}) async {
      await tap(tester, row);
      expect(tester.takeException(), isNull, reason: row);
      if (inside != null) await inside();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }

    await tester.tap(find.byTooltip('Edit profile'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'edit profile');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await visit('Reminders and forecast');
    await visit('Change password');
    await visit('Delete my account');
    expect(find.byType(ProfileScreen), findsOneWidget);
  });
}
