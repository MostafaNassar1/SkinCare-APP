import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/core/network/api_exception.dart';
import 'package:skincare/features/routine/data/routine_repository.dart';
import 'package:skincare/features/today/controllers/today_controllers.dart';
import 'package:skincare/features/today/data/today_repository.dart';

import '../../support/fake_backend.dart';
import '../../support/profile_answers.dart';
import '../../support/routine_answers.dart';
import '../../support/today_answers.dart';
import '../auth/auth_test_support.dart';
import '../routine/routine_test.dart' show settle, signedIn;

const _later = Duration(milliseconds: 150);

/// A signed-in user whose Today tab has loaded.
Future<AuthHarness> today({FakeAnswer? routine, FakeAnswer? streak}) async {
  final h = await signedIn();
  h.backend
    ..on('GET /me/routine', routine ?? FakeAnswer(200, todayJson()))
    ..on('GET /me/streak', streak ?? FakeAnswer(200, streakJson()));
  h.read(todayProvider);
  await settle(() {
    final s = h.container.read(todayProvider);
    return !s.loading &&
        (s.loadError != null ||
            h.backend.count('GET /me/streak') > 0 ||
            !s.hasRoutine);
  });
  await settle();
  return h;
}

/// From now on [route] answers [answer] (the fake backend repeats its last answer, so a new
/// answer must REPLACE the one used while loading).
void answerNow(AuthHarness h, String route, FakeAnswer answer) =>
    h.backend.answers[route] = [answer];

TodayState stateOf(AuthHarness h) => h.container.read(todayProvider);
TodayController controllerOf(AuthHarness h) =>
    h.container.read(todayProvider.notifier);
RoutineStep stepOf(AuthHarness h, int id) =>
    stateOf(h).day!.steps.firstWhere((s) => s.id == id);

void main() {
  group('loading', () {
    test('today\'s routine and the streak', () async {
      final h = await today();

      final s = stateOf(h);
      expect(s.loaded, isTrue);
      expect(s.day!.steps.map((s) => s.title), [
        'Cleanse',
        'Retinol',
        'Serum',
        'Moisturize',
        'Cleanse',
      ]);
      expect(s.streak!.current, 2);
      expect(s.streak!.longest, 5);
    });

    test('a streak that cannot be read never hides the routine', () async {
      final h = await today(streak: const FakeAnswer.unreachable());

      expect(stateOf(h).day, isNotNull);
      expect(stateOf(h).streak, isNull);
      expect(stateOf(h).loadError, isNull);
    });

    test('no routine yet: loaded, nothing to tick', () async {
      final h = await today(routine: const FakeAnswer(404, noRoutineError));

      expect(stateOf(h).loaded, isTrue);
      expect(stateOf(h).hasRoutine, isFalse);
      expect(stateOf(h).loadError, isNull);
    });

    test(
      'offline at the start: an error with Try again, which works',
      () async {
        final h = await signedIn();
        h.backend
          ..on('GET /me/routine', const FakeAnswer.unreachable())
          ..on('GET /me/routine', FakeAnswer(200, todayJson()))
          ..on('GET /me/streak', FakeAnswer(200, streakJson()));
        h.read(todayProvider);
        await settle(() => stateOf(h).loadError != null);
        expect(stateOf(h).loadError!.isConnectionProblem, isTrue);

        await controllerOf(h).load();
        expect(stateOf(h).loadError, isNull);
        expect(stateOf(h).day, isNotNull);
      },
    );

    test(
      'offline on a refresh: the routine stays on the screen, with a message',
      () async {
        final h = await today();
        answerNow(h, 'GET /me/routine', const FakeAnswer.unreachable());

        await controllerOf(h).refresh();

        expect(stateOf(h).day, isNotNull);
        expect(stateOf(h).loadError, isNull);
        expect(stateOf(h).notice, isNotNull);
      },
    );
  });

  group('ticking', () {
    test('a tick is saved on the server, then shown', () async {
      final h = await today();
      h.backend.on(
        'POST /me/routine/steps/1/log',
        FakeAnswer(
          200,
          stepLoggedJson(todayJson(cleanseDone: true)),
          {},
          _later,
        ),
      );

      final tick = controllerOf(h).toggle(stepOf(h, 1));
      await settle(() => h.backend.count('POST /me/routine/steps/1/log') == 1);
      // waiting: not shown as done yet, the circle shows it is busy
      expect(stepOf(h, 1).done, isFalse);
      expect(stateOf(h).busy, {1});

      await tick;
      expect(stepOf(h, 1).done, isTrue);
      expect(stateOf(h).busy, isEmpty);
    });

    test('a double tap sends one request', () async {
      final h = await today();
      h.backend.on(
        'POST /me/routine/steps/1/log',
        FakeAnswer(
          200,
          stepLoggedJson(todayJson(cleanseDone: true)),
          {},
          _later,
        ),
      );

      final first = controllerOf(h).toggle(stepOf(h, 1));
      final second = controllerOf(h).toggle(stepOf(h, 1));
      await Future.wait([first, second]);

      expect(h.backend.count('POST /me/routine/steps/1/log'), 1);
      expect(h.backend.count('DELETE /me/routine/steps/1/log'), 0);
    });

    test('a done step is unticked', () async {
      final h = await today(
        routine: FakeAnswer(200, todayJson(cleanseDone: true)),
      );
      h.backend.on(
        'DELETE /me/routine/steps/1/log',
        FakeAnswer(200, stepLoggedJson(todayJson())),
      );

      await controllerOf(h).toggle(stepOf(h, 1));

      expect(h.backend.count('DELETE /me/routine/steps/1/log'), 1);
      expect(stepOf(h, 1).done, isFalse);
    });

    test(
      'two steps tapped quickly: one request at a time, both ticks kept',
      () async {
        final h = await today();
        var open = 0;
        var most = 0;
        FakeAnswer answer(Map<String, Object?> day) {
          open++;
          most = open > most ? open : most;
          Future<void>.delayed(_later, () => open--);
          return FakeAnswer(200, stepLoggedJson(day), {}, _later);
        }

        h.backend
          ..serve(
            'POST /me/routine/steps/1/log',
            (_) => answer(todayJson(cleanseDone: true)),
          )
          ..serve(
            'POST /me/routine/steps/5/log',
            (_) => answer(todayJson(cleanseDone: true, eveningDone: true)),
          );

        await Future.wait([
          controllerOf(h).toggle(stepOf(h, 1)),
          controllerOf(h).toggle(stepOf(h, 5)),
        ]);

        expect(most, 1, reason: 'never two ticks on the way at once');
        expect(stepOf(h, 1).done, isTrue);
        expect(stepOf(h, 5).done, isTrue);
      },
    );

    test('no connection: the step stays as it was, with a message', () async {
      final h = await today();
      h.backend.on(
        'POST /me/routine/steps/1/log',
        const FakeAnswer.unreachable(),
      );

      await controllerOf(h).toggle(stepOf(h, 1));

      expect(stepOf(h, 1).done, isFalse);
      expect(stateOf(h).busy, isEmpty);
      expect(stateOf(h).notice, isNotNull);
      // nothing changed on the server: the routine is not read again
      expect(h.backend.count('GET /me/routine'), 1);
    });

    for (final code in [
      'step_paused',
      'step_not_scheduled_today',
      'product_not_ready',
      'step_not_found',
    ]) {
      test(
        '$code: the server\'s words, and the routine is read again',
        () async {
          final h = await today();
          h.backend.answers.remove('GET /me/routine'); // the next answer below
          h.backend
            ..on(
              'POST /me/routine/steps/1/log',
              FakeAnswer(409, errorBody(code, 'The server says why ($code).')),
            )
            ..on(
              'GET /me/routine',
              FakeAnswer(
                200,
                routineDayJson(
                  morning: [
                    routineStepJson(1, 'morning', 1, 'Cleanse', paused: true),
                  ],
                ),
              ),
            );

          await controllerOf(h).toggle(stepOf(h, 1));

          expect(stateOf(h).notice!.text, 'The server says why ($code).');
          expect(h.backend.count('GET /me/routine'), 2);
          expect(stepOf(h, 1).paused, isTrue);
          expect(stateOf(h).busy, isEmpty);
        },
      );
    }

    test('paused, waiting or not-today steps send nothing', () async {
      final h = await today();

      for (final id in [2, 3, 4]) {
        await controllerOf(h).toggle(stepOf(h, id));
      }

      expect(h.backend.seen.where((r) => r.path.contains('/log')), isEmpty);
      expect(canTick(stateOf(h).day!, stepOf(h, 1)), isTrue);
      for (final id in [2, 3, 4]) {
        expect(canTick(stateOf(h).day!, stepOf(h, id)), isFalse, reason: '$id');
      }
    });

    test(
      'the streak is read again only when today becomes complete or not',
      () async {
        final h = await today();
        h.backend.answers.remove('GET /me/streak'); // the next answer below
        h.backend
          ..on(
            'POST /me/routine/steps/1/log',
            FakeAnswer(200, stepLoggedJson(todayJson(cleanseDone: true))),
          )
          ..on(
            'POST /me/routine/steps/5/log',
            FakeAnswer(
              200,
              stepLoggedJson(todayJson(cleanseDone: true, eveningDone: true)),
            ),
          )
          ..on(
            'GET /me/streak',
            FakeAnswer(200, streakJson(current: 3, todayComplete: true)),
          );

        await controllerOf(h).toggle(stepOf(h, 1)); // 1 of 2: not complete
        expect(h.backend.count('GET /me/streak'), 1);

        await controllerOf(h).toggle(stepOf(h, 5)); // 2 of 2: complete
        expect(h.backend.count('GET /me/streak'), 2);
        expect(stateOf(h).streak!.current, 3);
      },
    );
  });

  test('a paused step is never tickable, even if it were marked scheduled', () {
    // the server sends paused steps as not scheduled; this second check never relies on it
    final day = RoutineDay.fromJson(
      routineDayJson(
        evening: [
          routineStepJson(
            2,
            'evening',
            9,
            'Retinol',
            paused: true,
            scheduled: true,
          ),
        ],
      ),
    );
    expect(canTick(day, day.steps.single), isFalse);
  });

  group('new badges', () {
    test('shown one after another, oldest first', () async {
      final h = await today();
      h.backend
        ..on(
          'POST /me/routine/steps/1/log',
          FakeAnswer(
            200,
            stepLoggedJson(
              todayJson(cleanseDone: true),
              newAchievements: [
                achievementJson(2, '3-Day Streak'),
                achievementJson(5, 'Consistent Care'),
              ],
            ),
          ),
        )
        ..on(
          'POST /me/routine/steps/5/log',
          FakeAnswer(
            200,
            stepLoggedJson(
              todayJson(cleanseDone: true, eveningDone: true),
              newAchievements: [achievementJson(3, '7-Day Streak')],
            ),
          ),
        );

      await controllerOf(h).toggle(stepOf(h, 1));
      await controllerOf(h).toggle(stepOf(h, 5));

      List<String> titles() => [
        for (final a in stateOf(h).newAchievements) a.title,
      ];
      expect(titles(), ['3-Day Streak', 'Consistent Care', '7-Day Streak']);
      controllerOf(h).achievementShown();
      expect(titles(), ['Consistent Care', '7-Day Streak']);
      controllerOf(h).achievementShown();
      controllerOf(h).achievementShown();
      expect(titles(), isEmpty);
      controllerOf(h).achievementShown(); // nothing left: no error
    });
  });

  group('I have it now', () {
    test('the step counts from now on', () async {
      final h = await today();
      h.backend.on(
        'POST /me/routine/steps/3/product-ready',
        FakeAnswer(
          200,
          routineDayJson(evening: [routineStepJson(3, 'evening', 5, 'Serum')]),
        ),
      );

      await controllerOf(h).productReady(stepOf(h, 3));

      expect(h.backend.count('POST /me/routine/steps/3/product-ready'), 1);
      expect(stepOf(h, 3).needsProduct, isFalse);
      expect(canTick(stateOf(h).day!, stepOf(h, 3)), isTrue);
    });

    test(
      'only for a step waiting for its product, and only once at a time',
      () async {
        final h = await today();
        h.backend.on(
          'POST /me/routine/steps/3/product-ready',
          FakeAnswer(
            200,
            routineDayJson(
              evening: [routineStepJson(3, 'evening', 5, 'Serum')],
            ),
            {},
            _later,
          ),
        );

        await controllerOf(h).productReady(stepOf(h, 1));
        await Future.wait([
          controllerOf(h).productReady(stepOf(h, 3)),
          controllerOf(h).productReady(stepOf(h, 3)),
        ]);

        expect(h.backend.count('POST /me/routine/steps/1/product-ready'), 0);
        expect(h.backend.count('POST /me/routine/steps/3/product-ready'), 1);
      },
    );
  });

  group('screens 28-30 and the reminder card', () {
    test('streak and badges together, with progress', () async {
      final h = await signedIn();
      h.backend
        ..on(
          'GET /me/streak',
          FakeAnswer(200, streakJson(current: 5, longest: 9)),
        )
        ..on(
          'GET /me/achievements',
          FakeAnswer(200, [
            myAchievementJson(
              2,
              '3-Day Streak',
              criteriaValue: 3,
              progress: 3,
              earnedAt: '2026-12-01T10:00:00Z',
            ),
            myAchievementJson(3, '7-Day Streak', progress: 5),
            myAchievementJson(
              4,
              '30-Day Streak',
              criteriaValue: 30,
              progress: 40,
            ),
          ]),
        );

      final (streak, badges) = await h.container.read(
        streakAndBadgesProvider.future,
      );

      expect(streak.current, 5);
      expect(badges[0].earned, isTrue);
      expect(badges[0].earnedAt, DateTime.utc(2026, 12, 1, 10));
      expect(badges[1].earned, isFalse);
      expect(badges[1].share, closeTo(5 / 7, 0.001));
      expect(badges[2].share, 1, reason: 'never more than a full bar');
    });

    test('the forecast with its numbers', () async {
      final h = await signedIn();
      h.backend.on('GET /me/skin-forecast', FakeAnswer(200, forecastJson()));

      final forecast = await h.container.read(skinForecastProvider.future);

      expect(forecast.note!.message, 'Humidity 82%: blot at midday.');
      expect(forecast.weather!.humidity, 82);
      expect(forecast.weather!.uvLevel, 'very high');
      expect(forecast.weather!.airQuality, isNull);
      expect(forecast.weather!.sunscreen, 'Wear sunscreen.');
      expect(forecast.attribution, 'Weather data by Open-Meteo.com');
    });

    test(
      'an older forecast without numbers, and none yet before 11:00',
      () async {
        final h = await signedIn();
        h.backend
          ..on(
            'GET /me/skin-forecast',
            FakeAnswer(200, forecastJson(withWeather: false)),
          )
          ..on(
            'GET /me/skin-forecast',
            FakeAnswer(200, forecastJson(made: false)),
          );
        final repository = h.container.read(todayRepositoryProvider);

        final older = await repository.forecast();
        expect(older.note, isNotNull);
        expect(older.weather, isNull);

        final early = await repository.forecast();
        expect(early.note, isNull);
        expect(early.weather, isNull);
      },
    );

    test('skin tips in the server\'s order', () async {
      final h = await signedIn();
      h.backend.on('GET /skin-tips', const FakeAnswer(200, skinTipsJson));

      final tips = await h.container.read(skinTipsProvider.future);

      expect(tips.map((t) => t.id), ['sunscreen', 'gentle']);
      expect(tips[0].accent, 'every morning');
      expect(tips[1].accent, isNull);
    });

    test(
      'reminder times; null (card left out) when they cannot be read',
      () async {
        final h = await signedIn();
        h.backend
          ..on(
            'GET /me/reminders',
            FakeAnswer(200, remindersJson(morning: '07:30')),
          )
          ..on('GET /me/reminders', const FakeAnswer.unreachable());

        final reminders = await h.container.read(todayRemindersProvider.future);
        expect(reminders!.morning.hour, 7);
        expect(reminders.morning.minute, 30);

        h.container.invalidate(todayRemindersProvider);
        expect(await h.container.read(todayRemindersProvider.future), isNull);
      },
    );

    test('a wrong-shaped answer is one clear error, never a crash', () async {
      final h = await signedIn();
      h.backend
        ..on('GET /me/streak', const FakeAnswer(200, {'current_days': 'two'}))
        ..on(
          'GET /skin-tips',
          const FakeAnswer(200, [
            {'id': 1},
          ]),
        )
        ..on(
          'GET /me/skin-forecast',
          FakeAnswer(200, {
            ...forecastJson(),
            'weather': {'humidity': 82},
          }),
        )
        ..on(
          'POST /me/routine/steps/1/log',
          const FakeAnswer(200, {'day': null}),
        );
      final repository = h.container.read(todayRepositoryProvider);
      final routine = h.container.read(routineRepositoryProvider);

      for (final call in <Future<Object?> Function()>[
        repository.streak,
        repository.tips,
        repository.forecast,
        () => routine.logStep(1),
      ]) {
        await expectLater(
          call(),
          throwsA(
            isA<ApiException>().having(
              (e) => e.code,
              'code',
              ApiException.unexpectedResponse,
            ),
          ),
        );
      }
    });
  });
}
