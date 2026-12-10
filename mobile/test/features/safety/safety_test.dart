import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/core/care_signal.dart';
import 'package:skincare/core/network/api_exception.dart';
import 'package:skincare/features/safety/controllers/safety_controllers.dart';
import 'package:skincare/features/safety/data/safety_repository.dart';
import 'package:skincare/features/today/controllers/today_controllers.dart';

import '../../support/fake_backend.dart';
import '../../support/safety_answers.dart';
import '../../support/today_answers.dart';
import '../auth/auth_test_support.dart';
import '../routine/routine_test.dart' show settle, signedIn;

/// A signed-in user whose alerts have loaded.
Future<AuthHarness> alerts({FakeAnswer? referral, FakeAnswer? paused}) async {
  final h = await signedIn();
  h.backend
    ..on('GET /me/referral', referral ?? FakeAnswer(200, referralJson()))
    ..on(
      'GET /me/routine/paused',
      paused ?? FakeAnswer(200, pausedForSafetyJson()),
    );
  h.read(safetyProvider);
  await settle(() => h.backend.count('GET /me/routine/paused') > 0);
  await settle();
  return h;
}

/// From now on [route] answers [answer] (the fake backend repeats its last answer).
void answerNow(AuthHarness h, String route, FakeAnswer answer) =>
    h.backend.answers[route] = [answer];

SafetyState stateOf(AuthHarness h) => h.container.read(safetyProvider);
SafetyController controllerOf(AuthHarness h) =>
    h.container.read(safetyProvider.notifier);

void main() {
  group('reading the alerts', () {
    test('a referral that asks, with the steps it pauses', () async {
      final h = await alerts();

      final r = stateOf(h).referral!;
      expect(r.needsChoice, isTrue);
      expect(r.reasons.single.message, acneReason);
      expect(r.pausedSteps.single.title, 'Acne Treatment');
      expect(r.message, askMessage);
      expect(stateOf(h).askNow, isTrue, reason: 'screen 39 opens by itself');
    });

    test('nothing to say: no question, nothing on Today', () async {
      final h = await alerts(referral: FakeAnswer(200, noReferralJson()));

      expect(stateOf(h).askNow, isFalse);
      expect(stateOf(h).referral!.hasNews, isFalse);
      expect(stateOf(h).pausedForSafety.any, isFalse);
    });

    test(
      'steps paused for safety: product, reasons, where to choose',
      () async {
        final h = await alerts(
          referral: FakeAnswer(200, noReferralJson()),
          paused: FakeAnswer(
            200,
            pausedForSafetyJson([
              unsafeStepJson(imageUrl: 'https://img/r.jpg'),
              unsafeStepJson(id: 4, mappingId: null, reason: 'allergy'),
            ]),
          ),
        );

        final paused = stateOf(h).pausedForSafety;
        expect(paused.message, safetyMessage);
        final (retinol, gone) = (paused.steps[0], paused.steps[1]);
        expect(retinol.productName, 'La Roche-Posay Retinol B3 Serum');
        expect(retinol.imageUrl, 'https://img/r.jpg');
        expect(retinol.problems.single.message, retinolProblem);
        expect(retinol.key, (timeOfDay: 'evening', mappingId: 9));
        expect(gone.key, isNull, reason: 'its rule is gone: nothing to choose');
        expect(gone.problems.single.reason, 'allergy');
      },
    );

    test('an alert that cannot be read never stops the other one', () async {
      final h = await alerts(
        referral: const FakeAnswer.unreachable(),
        paused: FakeAnswer(200, pausedForSafetyJson([unsafeStepJson()])),
      );

      expect(stateOf(h).referral, isNull);
      expect(stateOf(h).askNow, isFalse);
      expect(stateOf(h).pausedForSafety.steps, hasLength(1));
    });

    test('a failed refresh keeps what was shown', () async {
      final h = await alerts();
      answerNow(h, 'GET /me/referral', const FakeAnswer.unreachable());

      await controllerOf(h).refresh();

      expect(stateOf(h).referral!.needsChoice, isTrue);
    });

    test('a wrong-shaped answer is one clear error, never a crash', () async {
      final h = await signedIn();
      h.backend.on('GET /me/referral', const FakeAnswer(200, {'reasons': 3}));
      final repository = h.container.read(safetyRepositoryProvider);

      await expectLater(
        repository.referral(),
        throwsA(
          isA<ApiException>().having(
            (e) => e.code,
            'code',
            ApiException.unexpectedResponse,
          ),
        ),
      );
    });
  });

  group('answering the referral (screen 39)', () {
    test('pause: sent, the answer shown, Today reads again', () async {
      final h = await alerts();
      h.backend
        ..on('GET /me/routine', FakeAnswer(200, todayJson()))
        ..on('GET /me/streak', FakeAnswer(200, streakJson()));
      h.read(todayProvider);
      await settle(() => h.backend.count('GET /me/streak') > 0);
      final routineReads = h.backend.count('GET /me/routine');
      h.backend.on(
        'PUT /me/referral',
        FakeAnswer(200, referralJson(choice: 'pause')),
      );
      answerNow(
        h,
        'GET /me/referral',
        FakeAnswer(200, referralJson(choice: 'pause')),
      );

      expect(await controllerOf(h).choose(Referral.pause), isTrue);
      await settle();

      expect(h.lastBody('PUT /me/referral'), {'choice': 'pause'});
      expect(stateOf(h).referral!.choice, 'pause');
      expect(stateOf(h).referral!.message, pausedMessage);
      expect(stateOf(h).askNow, isFalse);
      expect(h.container.read(careChangedSignalProvider), 1);
      expect(
        h.backend.count('GET /me/routine'),
        greaterThan(routineReads),
        reason: 'the paused steps changed',
      );
    });

    test('continue is sent the same way', () async {
      final h = await alerts();
      h.backend.on(
        'PUT /me/referral',
        FakeAnswer(200, referralJson(choice: 'continue', paused: const [])),
      );
      answerNow(
        h,
        'GET /me/referral',
        FakeAnswer(200, referralJson(choice: 'continue', paused: const [])),
      );

      expect(await controllerOf(h).choose(Referral.continueTreatment), isTrue);
      await settle();

      expect(h.lastBody('PUT /me/referral'), {'choice': 'continue'});
      expect(stateOf(h).referral!.message, continuedMessage);
    });

    test('not sent (offline): the message, the question still open', () async {
      final h = await alerts();
      h.backend.on('PUT /me/referral', const FakeAnswer.unreachable());

      expect(await controllerOf(h).choose(Referral.pause), isFalse);

      expect(stateOf(h).choosing, isFalse);
      expect(stateOf(h).message, isNotNull);
      expect(stateOf(h).askNow, isTrue);
      expect(h.container.read(careChangedSignalProvider), 0);
    });

    test('nothing to choose any more (409): the message, read again', () async {
      final h = await alerts();
      h.backend.on(
        'PUT /me/referral',
        const FakeAnswer(409, {
          'error': {
            'code': 'no_referral',
            'message': 'There is nothing to pause or continue.',
            'details': null,
          },
        }),
      );
      answerNow(h, 'GET /me/referral', FakeAnswer(200, noReferralJson()));

      expect(await controllerOf(h).choose(Referral.pause), isFalse);

      expect(stateOf(h).message, 'There is nothing to pause or continue.');
      expect(stateOf(h).askNow, isFalse, reason: 'read again: no referral');
    });

    test('a double tap sends one answer', () async {
      final h = await alerts();
      h.backend.on(
        'PUT /me/referral',
        FakeAnswer(
          200,
          referralJson(choice: 'pause'),
          const {},
          const Duration(milliseconds: 100),
        ),
      );

      final sent = await Future.wait([
        controllerOf(h).choose(Referral.pause),
        controllerOf(h).choose(Referral.pause),
      ]);

      expect(sent, [isTrue, isFalse]);
      expect(h.backend.count('PUT /me/referral'), 1);
    });

    test(
      'an older read arriving late never brings the question back',
      () async {
        final h = await signedIn();
        h.backend
          // the first read is slow and still says "asks"...
          ..on(
            'GET /me/referral',
            FakeAnswer(
              200,
              referralJson(),
              const {},
              const Duration(milliseconds: 300),
            ),
          )
          ..on(
            'GET /me/referral',
            FakeAnswer(200, referralJson(choice: 'pause')),
          )
          ..on('GET /me/routine/paused', FakeAnswer(200, pausedForSafetyJson()))
          ..on(
            'PUT /me/referral',
            FakeAnswer(200, referralJson(choice: 'pause')),
          );
        h.read(safetyProvider);
        await settle(() => h.backend.count('GET /me/referral') > 0);

        // ...and the user answers before it arrives (from the Today card)
        expect(await controllerOf(h).choose(Referral.pause), isTrue);
        await Future<void>.delayed(const Duration(milliseconds: 400));

        expect(stateOf(h).referral!.choice, 'pause');
        expect(stateOf(h).askNow, isFalse);
      },
    );
  });

  group('closing screen 39 without an answer', () {
    test('it does not open again by itself for the same question', () async {
      final h = await alerts();

      controllerOf(h).closedWithoutAnswer();
      expect(stateOf(h).askNow, isFalse);

      await controllerOf(h).refresh();
      expect(stateOf(h).askNow, isFalse, reason: 'same reasons, same steps');
      expect(
        stateOf(h).referral!.hasNews,
        isTrue,
        reason: 'the Today card keeps the question reachable',
      );
    });

    test('a NEW question opens it again', () async {
      final h = await alerts();
      controllerOf(h).closedWithoutAnswer();
      answerNow(
        h,
        'GET /me/referral',
        FakeAnswer(200, referralJson(reasons: const ['acne', 'changing_spot'])),
      );

      await controllerOf(h).refresh();

      expect(stateOf(h).askNow, isTrue);
    });
  });

  group('reading again when the answers change', () {
    test(
      'a pregnancy, allergy, quiz or routine change reloads the alerts',
      () async {
        final h = await alerts(referral: FakeAnswer(200, noReferralJson()));
        final reads = h.backend.count('GET /me/routine/paused');
        answerNow(
          h,
          'GET /me/routine/paused',
          FakeAnswer(200, pausedForSafetyJson([unsafeStepJson()])),
        );

        h.container.read(careChangedSignalProvider.notifier).changed();
        await settle(() => stateOf(h).pausedForSafety.any);

        expect(h.backend.count('GET /me/routine/paused'), reads + 1);
        expect(stateOf(h).pausedForSafety.steps.single.title, 'Retinol');
      },
    );
  });
}
