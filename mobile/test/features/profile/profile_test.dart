import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/core/auth/profile_gate.dart';
import 'package:skincare/core/auth/session_manager.dart';
import 'package:skincare/core/device/device_location.dart';
import 'package:skincare/core/device/device_time_zone.dart';
import 'package:skincare/core/network/api_exception.dart';
import 'package:skincare/core/router/app_router.dart';
import 'package:skincare/features/auth/controllers/auth_form.dart';
import 'package:skincare/features/auth/data/google_account_picker.dart';
import 'package:skincare/features/profile/controllers/profile_controllers.dart';
import 'package:skincare/features/profile/data/profile_repository.dart';

import '../../support/fake_backend.dart';
import '../../support/fake_device.dart';
import '../auth/auth_test_support.dart';
import '../onboarding/onboarding_test.dart' show settle;

/// GET /me/profile as the server sends it (ProfileOut).
Map<String, Object?> profileJson({
  String name = 'Aya Haddad',
  String? phone = '+961 70 123 456',
  String? birth = '2003-03-14',
  String? gender = 'female',
  String timezone = 'Asia/Beirut',
  bool hasPassword = true,
  String provider = 'email',
  bool pregnant = false,
  String? notes,
  bool quizUpToDate = true,
}) => {
  'id': 7,
  'full_name': name,
  'email': 'aya@example.com',
  'email_verified': true,
  'auth_provider': provider,
  'has_password': hasPassword,
  'phone_number': phone,
  'date_of_birth': birth,
  'gender': gender,
  'timezone': timezone,
  'profile_picture_url': null,
  'created_at': '2026-12-01T10:00:00Z',
  'skin': {
    'skin_type': 'combination',
    'skin_type_label': 'Combination',
    'fitzpatrick_scale': 3,
    'skin_quiz_completed_at': '2026-12-04T10:00:00Z',
    'skin_quiz_up_to_date': quizUpToDate,
    'is_pregnant_or_breastfeeding': pregnant,
    'skin_notes': notes,
  },
};

Map<String, Object?> remindersJson({
  bool routine = true,
  bool forecast = true,
  bool appointments = true,
  String morning = '08:00',
  String evening = '21:00',
}) => {
  'enabled': routine,
  'daily_forecast': forecast,
  'appointment_reminders': appointments,
  'morning_time': morning,
  'evening_time': evening,
};

const allergiesJson = {
  'ingredients': [
    {'id': 2, 'name': 'Fragrance', 'kind': 'allergen'},
    {'id': 5, 'name': 'Essential Oils', 'kind': 'allergen'},
  ],
  'other_allergies_notes': null,
};

const noLocation = {'latitude': null, 'longitude': null, 'updated_at': null};
const savedLocation = {
  'latitude': '33.89',
  'longitude': '35.50',
  'updated_at': '2026-12-05T09:00:00Z',
};

class Setup {
  Setup._(this.h, this.location, this.timeZone);

  final AuthHarness h;
  final FakeLocation location;
  final FakeTimeZone timeZone;

  FakeBackend get backend => h.backend;
}

/// Signed in, with the profile, allergies, reminders and location answered.
Future<Setup> profileUser({String? phoneZone}) async {
  final location = FakeLocation();
  final timeZone = FakeTimeZone(phoneZone);
  final h = AuthHarness(
    overrides: [
      deviceLocationProvider.overrideWithValue(location),
      deviceTimeZoneProvider.overrideWithValue(timeZone),
    ],
  );
  h.backend
    ..on('GET /me/profile', FakeAnswer(200, profileJson()))
    ..on('GET /me/allergies', const FakeAnswer(200, allergiesJson))
    ..on('GET /me/reminders', FakeAnswer(200, remindersJson()))
    ..on('GET /me/location', const FakeAnswer(200, noLocation));
  await h.session.signIn(
    const TokenPair(accessToken: 'a', refreshToken: 'r', expiresIn: 900),
  );
  return Setup._(h, location, timeZone);
}

Matcher apiCode(String code) =>
    throwsA(isA<ApiException>().having((e) => e.code, 'code', code));

void main() {
  group('repository', () {
    test('the profile, with the server\'s skin type word', () async {
      final s = await profileUser();

      final profile = await s.h.read(profileRepositoryProvider).profile();

      expect(profile.fullName, 'Aya Haddad');
      expect(profile.initial, 'A');
      expect(profile.dateOfBirth, DateTime(2003, 3, 14));
      expect(profile.skinType, 'combination');
      expect(profile.skinTypeLabel, 'Combination');
      expect(profile.hasPassword, isTrue);
    });

    test('allergy names, reminders and the saved location', () async {
      final s = await profileUser();
      final repository = s.h.read(profileRepositoryProvider);

      expect(await repository.allergyNames(), ['Fragrance', 'Essential Oils']);
      final reminders = await repository.reminders();
      expect(reminders.morning, const ClockTime(8, 0));
      expect(reminders.evening.text, '21:00');
      expect(reminders.appointments, isTrue);
      expect((await repository.location()).saved, isFalse);

      s.backend.on('PUT /me/location', const FakeAnswer(200, savedLocation));
      final saved = await repository.saveLocation(33.8938, 35.5018);
      expect(saved.saved, isTrue);
      expect(s.h.lastBody('PUT /me/location'), {
        'latitude': 33.8938,
        'longitude': 35.5018,
      });
    });

    test('deleting sends only the proof that was given', () async {
      final s = await profileUser();
      s.backend.on('DELETE /me', const FakeAnswer(204));

      await s.h.read(profileRepositoryProvider).deleteAccount(password: 'pw');
      expect(s.h.lastBody('DELETE /me'), {'password': 'pw'});

      await s.h
          .read(profileRepositoryProvider)
          .deleteAccount(googleIdToken: 'g');
      expect(s.h.lastBody('DELETE /me'), {'google_id_token': 'g'});
    });

    test('an answer in an unexpected shape is one clear error', () async {
      final s = await profileUser();
      s.backend.answers['GET /me/reminders'] = [
        const FakeAnswer(200, {'enabled': true}),
      ];

      await expectLater(
        s.h.read(profileRepositoryProvider).reminders(),
        apiCode(ApiException.unexpectedResponse),
      );
    });
  });

  group('time zone kept in step with the phone', () {
    Future<Setup> start(String? phoneZone) async {
      final s = await profileUser(phoneZone: phoneZone);
      s.backend.on('PATCH /me/profile', FakeAnswer(200, profileJson()));
      s.h.read(profileGateProvider);
      await settle(
        () => s.h.container.read(profileGateProvider).state == GateState.ready,
      );
      await settle();
      return s;
    }

    test('a different zone is sent once', () async {
      final s = await start('Europe/Paris');
      expect(s.backend.count('PATCH /me/profile'), 1);
      expect(s.h.lastBody('PATCH /me/profile'), {'timezone': 'Europe/Paris'});
    });

    test('the same zone, or none known: nothing sent', () async {
      expect(
        (await start('Asia/Beirut')).backend.count('PATCH /me/profile'),
        0,
      );
      expect((await start(null)).backend.count('PATCH /me/profile'), 0);
    });

    test('a refused zone changes nothing for the user', () async {
      final s = await profileUser(phoneZone: 'Mars/Olympus');
      s.backend.on(
        'PATCH /me/profile',
        FakeAnswer(422, errorBody('validation_error', 'Some fields...')),
      );
      s.h.read(profileGateProvider);
      await settle();
      expect(s.backend.count('PATCH /me/profile'), 1);
      expect(s.h.container.read(profileGateProvider).state, GateState.ready);
      expect(s.h.session.isSignedIn, isTrue);
    });
  });

  group('Profile tab', () {
    late Setup s;
    setUp(() async => s = await profileUser());

    ProfileController tab() => s.h.read(profileControllerProvider.notifier);
    ProfileOverview state() => s.h.container.read(profileControllerProvider);

    test('profile, allergy names and reminder times together', () async {
      s.h.read(profileControllerProvider);
      expect(state().loading, isTrue);
      await settle(() => !state().loading);

      expect(state().profile!.skinTypeLabel, 'Combination');
      expect(state().allergyNames, ['Fragrance', 'Essential Oils']);
      expect(state().reminders!.morning.text, '08:00');
    });

    test('a failed load: the error, then "Try again"', () async {
      s.backend.answers['GET /me/reminders'] = [
        const FakeAnswer.unreachable(),
        FakeAnswer(200, remindersJson()),
      ];
      s.h.read(profileControllerProvider);
      await settle(() => !state().loading);
      expect(state().loadError!.isConnectionProblem, isTrue);
      expect(state().profile, isNull);

      await tab().load();
      expect(state().loadError, isNull);
      expect(state().profile, isNotNull);
    });

    test('a refresh that fails keeps what is on screen', () async {
      s.h.read(profileControllerProvider);
      await settle(() => !state().loading);
      s.backend.answers['GET /me/profile'] = [const FakeAnswer.unreachable()];

      await tab().refresh();
      expect(state().profile, isNotNull);
      expect(state().loadError, isNull);
    });

    test('pregnancy: saved by the server, shown from its answer', () async {
      s.backend.on(
        'PATCH /me/profile',
        FakeAnswer(200, profileJson(pregnant: true)),
      );
      s.h.read(profileControllerProvider);
      await settle(() => !state().loading);

      expect(await tab().setPregnant(true), isTrue);
      expect(s.h.lastBody('PATCH /me/profile'), {
        'is_pregnant_or_breastfeeding': true,
      });
      expect(state().profile!.pregnant, isTrue);

      expect(await tab().setPregnant(true), isTrue);
      expect(s.backend.count('PATCH /me/profile'), 1, reason: 'unchanged');
    });

    test('pregnancy not saved: the message, the answer unchanged', () async {
      s.backend.on('PATCH /me/profile', const FakeAnswer.unreachable());
      s.h.read(profileControllerProvider);
      await settle(() => !state().loading);

      expect(await tab().setPregnant(true), isFalse);
      expect(state().profile!.pregnant, isFalse);
      expect(state().message, isNotNull);
      tab().messageShown();
      expect(state().message, isNull);
    });
  });

  group('edit profile', () {
    late Setup s;
    late Profile original;
    setUp(() async {
      s = await profileUser();
      s.h.now = DateTime(2026, 12, 5, 10);
      original = Profile.fromJson(profileJson());
    });

    EditProfileController form() =>
        s.h.read(editProfileControllerProvider.notifier);
    AuthFormState state() => s.h.container.read(editProfileControllerProvider);

    ProfileInput input({
      String name = 'Aya Haddad',
      String phone = '+961 70 123 456',
      DateTime? birth,
      bool clearBirth = false,
      String? gender = 'female',
      String notes = '',
    }) => ProfileInput(
      fullName: name,
      phone: phone,
      dateOfBirth: clearBirth ? null : (birth ?? DateTime(2003, 3, 14)),
      gender: gender,
      skinNotes: notes,
    );

    test('only the changed fields are sent; emptied = cleared', () async {
      s.backend.on(
        'PATCH /me/profile',
        FakeAnswer(200, profileJson(name: 'Aya H.', phone: null)),
      );
      s.h.read(profileControllerProvider);
      await settle(
        () => s.h.container.read(profileControllerProvider).profile != null,
      );

      final saved = await form().save(
        original,
        input(
          name: '  Aya H. ',
          phone: '  ',
          notes: 'Gets red after hot showers',
        ),
      );

      expect(s.h.lastBody('PATCH /me/profile'), {
        'full_name': 'Aya H.',
        'phone_number': null,
        'skin_notes': 'Gets red after hot showers',
      });
      expect(saved!.fullName, 'Aya H.');
      expect(
        s.h.container.read(profileControllerProvider).profile!.fullName,
        'Aya H.',
        reason: 'the Profile tab shows the saved name',
      );
    });

    test('nothing changed: no request', () async {
      expect(await form().save(original, input()), same(original));
      expect(s.backend.count('PATCH /me/profile'), 0);
    });

    test('date of birth and gender changes, and clearing them', () async {
      expect(
        EditProfileController.changedFields(
          original,
          input(birth: DateTime(2003, 3, 15), gender: 'prefer_not_to_say'),
        ),
        {'date_of_birth': '2003-03-15', 'gender': 'prefer_not_to_say'},
      );
      expect(
        EditProfileController.changedFields(
          original,
          input(clearBirth: true, gender: null),
        ),
        {'date_of_birth': null, 'gender': null},
      );
    });

    test('the server\'s rules are checked first, without a request', () async {
      expect(
        await form().save(original, input(name: ' ', phone: '12')),
        isNull,
      );
      expect(state().fieldErrors.keys, {'full_name', 'phone_number'});

      expect(
        await form().save(original, input(birth: DateTime(2013, 12, 6))),
        isNull,
      );
      expect(state().fieldErrors['date_of_birth'], ProfileRules.tooYoung);
      expect(
        await form().save(original, input(birth: DateTime(2026, 12, 6))),
        isNull,
      );
      expect(state().fieldErrors['date_of_birth'], ProfileRules.futureBirth);
      expect(await form().save(original, input(notes: 'x' * 1001)), isNull);
      expect(state().fieldErrors['skin_notes'], ProfileRules.notesTooLong);
      expect(s.backend.count('PATCH /me/profile'), 0);

      form().edited('skin_notes');
      expect(state().fieldErrors, isEmpty);
    });

    test('13 today is old enough; one day short is not', () {
      final today = DateTime(2026, 12, 5);
      expect(ProfileRules.dateOfBirth(DateTime(2013, 12, 5), today), isNull);
      expect(
        ProfileRules.dateOfBirth(DateTime(2013, 12, 6), today),
        ProfileRules.tooYoung,
      );
      expect(
        ProfileRules.dateOfBirth(DateTime(1899, 12, 31), today),
        ProfileRules.tooOld,
      );
    });

    test('a server refusal lands under its field', () async {
      s.backend.on(
        'PATCH /me/profile',
        FakeAnswer(
          422,
          errorBody('validation_error', 'Some fields are invalid', [
            {
              'field': 'phone_number',
              'message': 'String should match',
              'type': 'string_pattern_mismatch',
            },
          ]),
        ),
      );
      expect(
        await form().save(original, input(phone: '+961 3 000 000')),
        isNull,
      );
      expect(state().fieldErrors['phone_number'], ProfileRules.phoneMessage);
    });

    test('offline: the message, nothing lost', () async {
      s.backend.on('PATCH /me/profile', const FakeAnswer.unreachable());
      expect(await form().save(original, input(name: 'Aya H.')), isNull);
      expect(state().message, isNotNull);
      expect(state().busy, isFalse);
    });
  });

  group('reminders and forecast', () {
    late Setup s;
    setUp(() async => s = await profileUser());

    RemindersController page() =>
        s.h.read(remindersControllerProvider.notifier);
    RemindersState state() => s.h.container.read(remindersControllerProvider);

    Future<void> open() async {
      s.h.read(remindersControllerProvider);
      await settle(() => !state().loading);
    }

    test('the settings and whether a location is saved', () async {
      await open();
      expect(state().reminders!.routine, isTrue);
      expect(state().location!.saved, isFalse);
    });

    test('a switch moves at once and sends only itself', () async {
      s.backend.on(
        'PATCH /me/reminders',
        FakeAnswer(
          200,
          remindersJson(appointments: false),
          const {},
          const Duration(milliseconds: 50),
        ),
      );
      await open();

      final saving = page().setAppointments(false);
      expect(state().reminders!.appointments, isFalse, reason: 'at once');
      expect(await saving, isTrue);
      expect(s.h.lastBody('PATCH /me/reminders'), {
        'appointment_reminders': false,
      });
    });

    test('refused: only that switch goes back, with the message', () async {
      s.backend.on('PATCH /me/reminders', const FakeAnswer.unreachable());
      await open();

      expect(await page().setDailyForecast(false), isFalse);
      expect(state().reminders!.dailyForecast, isTrue);
      expect(state().reminders!.routine, isTrue);
      expect(state().message, isNotNull);
    });

    test(
      'two quick changes: an older answer never undoes the newer one',
      () async {
        s.backend.answers['PATCH /me/reminders'] = [
          FakeAnswer(
            200,
            remindersJson(routine: false),
            const {},
            const Duration(milliseconds: 80),
          ),
          FakeAnswer(200, remindersJson(routine: false, forecast: false)),
        ];
        await open();

        final first = page().setRoutine(false);
        final second = page().setDailyForecast(false);
        await Future.wait([first, second]);

        expect(state().reminders!.routine, isFalse);
        expect(state().reminders!.dailyForecast, isFalse);
      },
    );

    test('a late refusal puts back only its own switch', () async {
      s.backend.answers['PATCH /me/reminders'] = [
        const FakeAnswer(
          503,
          {
            'error': {
              'code': 'service_unavailable',
              'message': 'Busy',
              'details': null,
            },
          },
          {},
          Duration(milliseconds: 80),
        ),
        FakeAnswer(200, remindersJson(forecast: false)),
      ];
      await open();

      final first = page().setRoutine(false); // refused, late
      final second = page().setDailyForecast(false); // saved first
      expect(await first, isFalse);
      expect(await second, isTrue);

      expect(state().reminders!.routine, isTrue, reason: 'put back');
      expect(state().reminders!.dailyForecast, isFalse, reason: 'kept');
    });

    test('times: morning before 12:00, evening from 12:00', () async {
      s.backend.on(
        'PATCH /me/reminders',
        FakeAnswer(200, remindersJson(morning: '07:30')),
      );
      await open();

      expect(await page().setMorning(const ClockTime(12, 0)), isFalse);
      expect(state().message, RemindersController.morningMessage);
      expect(await page().setEvening(const ClockTime(11, 59)), isFalse);
      expect(state().message, RemindersController.eveningMessage);
      expect(s.backend.count('PATCH /me/reminders'), 0);

      expect(await page().setMorning(const ClockTime(7, 30)), isTrue);
      expect(s.h.lastBody('PATCH /me/reminders'), {'morning_time': '07:30'});
      expect(state().reminders!.morning.text, '07:30');
    });

    test('the Profile tab shows a saved time', () async {
      s.backend.on(
        'PATCH /me/reminders',
        FakeAnswer(200, remindersJson(evening: '22:15')),
      );
      s.h.read(profileControllerProvider);
      await open();
      await settle(
        () => s.h.container.read(profileControllerProvider).reminders != null,
      );

      await page().setEvening(const ClockTime(22, 15));
      expect(
        s.h.container.read(profileControllerProvider).reminders!.evening.text,
        '22:15',
      );
    });

    test('location: the phone\'s approximate position is saved', () async {
      s.backend.on('PUT /me/location', const FakeAnswer(200, savedLocation));
      await open();

      expect(await page().updateLocation(), isTrue);
      expect(s.location.asks, 1);
      expect(s.h.lastBody('PUT /me/location'), {
        'latitude': 33.8938,
        'longitude': 35.5018,
      });
      expect(state().location!.saved, isTrue);
      expect(state().locationMessage, isNull);
    });

    test(
      'location refused for good: the reason and the settings page',
      () async {
        s.location.next = LocationProblem.deniedForever;
        await open();

        expect(await page().updateLocation(), isFalse);
        expect(s.backend.count('PUT /me/location'), 0);
        expect(state().locationProblem, LocationProblem.deniedForever);
        expect(
          state().locationMessage,
          RemindersController.locationMessages[LocationProblem.deniedForever],
        );
        await page().openLocationSettings();
        expect(s.location.settingsOpened, [LocationProblem.deniedForever]);

        // switched on in the settings: the next try clears the message
        s.location.next = (latitude: 33.9, longitude: 35.5);
        s.backend.on('PUT /me/location', const FakeAnswer(200, savedLocation));
        expect(await page().updateLocation(), isTrue);
        expect(state().locationProblem, isNull);
        expect(state().locationMessage, isNull);
      },
    );

    test('every location problem has its own words', () {
      for (final problem in LocationProblem.values) {
        expect(RemindersController.locationMessages[problem], isNotEmpty);
      }
    });
  });

  group('delete account', () {
    late Setup s;
    setUp(() async => s = await profileUser());

    DeleteAccountController form() =>
        s.h.read(deleteAccountControllerProvider.notifier);
    AuthFormState state() =>
        s.h.container.read(deleteAccountControllerProvider);

    test(
      'with the password: deleted, signed out here, no logout call',
      () async {
        s.backend.on('DELETE /me', const FakeAnswer(204));

        expect(await form().withPassword('my password'), isTrue);
        expect(s.h.lastBody('DELETE /me'), {'password': 'my password'});
        expect(s.h.session.isSignedIn, isFalse);
        expect(
          await s.h.store.readRefreshToken(),
          isNull,
          reason: 'refresh token forgotten',
        );
        expect(s.h.google.signOuts, 1);
        expect(s.backend.count('POST /auth/logout'), 0);
      },
    );

    test('no password typed: asked, nothing sent', () async {
      expect(await form().withPassword(''), isFalse);
      expect(
        state().fieldErrors['password'],
        DeleteAccountController.passwordMissing,
      );
      expect(s.backend.count('DELETE /me'), 0);
    });

    test('wrong password: under the box, still signed in', () async {
      s.backend.on(
        'DELETE /me',
        FakeAnswer(
          403,
          errorBody('reauthentication_failed', 'Incorrect password'),
        ),
      );

      expect(await form().withPassword('nope'), isFalse);
      expect(
        state().fieldErrors['password'],
        DeleteAccountController.wrongPassword,
      );
      expect(s.h.session.isSignedIn, isTrue);
    });

    test('Google-only: the account sheet again, its token as proof', () async {
      s.backend.on('DELETE /me', const FakeAnswer(204));
      s.h.google.next = 'fresh-google-token';

      expect(await form().withGoogle(), isTrue);
      expect(s.h.lastBody('DELETE /me'), {
        'google_id_token': 'fresh-google-token',
      });
      expect(s.h.session.isSignedIn, isFalse);
    });

    test('sheet closed: nothing sent, no message', () async {
      s.h.google.next = null;
      expect(await form().withGoogle(), isFalse);
      expect(s.backend.count('DELETE /me'), 0);
      expect(state().hasErrors, isFalse);
      expect(state().busy, isFalse);
    });

    test('another Google account, or no Google on the phone', () async {
      s.backend.on(
        'DELETE /me',
        FakeAnswer(
          403,
          errorBody('reauthentication_failed', 'Google account mismatch'),
        ),
      );
      expect(await form().withGoogle(), isFalse);
      expect(state().message, DeleteAccountController.wrongGoogleAccount);
      expect(s.h.session.isSignedIn, isTrue);

      s.h.google.next = const GooglePickerException('Not available.');
      expect(await form().withGoogle(), isFalse);
      expect(state().message, 'Not available.');
    });

    test('offline: the message, still signed in', () async {
      s.backend.on('DELETE /me', const FakeAnswer.unreachable());
      expect(await form().withPassword('pw'), isFalse);
      expect(state().message, isNotNull);
      expect(s.h.session.isSignedIn, isTrue);
    });
  });
}
