import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:skincare/core/care_signal.dart';
import 'package:skincare/core/device/device_location.dart';
import 'package:skincare/core/router/app_router.dart';
import 'package:skincare/core/router/routes.dart';
import 'package:skincare/core/widgets/find_clinic_button.dart';
import 'package:skincare/features/map/data/map_tiles.dart';
import 'package:skincare/features/routine/controllers/routine_builder.dart';
import 'package:skincare/features/routine/screens/routine_screens.dart';
import 'package:skincare/features/safety/screens/safety_screens.dart';

import '../../support/fake_backend.dart';
import '../../support/fake_device.dart';
import '../../support/fake_map.dart';
import '../../support/routine_answers.dart';
import '../../support/safety_answers.dart';
import '../../support/today_answers.dart';
import '../routine/routine_screens_test.dart' show openToday, tap, lastBody;

/// Today with a saved routine and these alerts.
Future<FakeBackend> openAlerts(
  WidgetTester tester, {
  Map<String, Object?>? referral,
  List<Map<String, Object?>> unsafe = const [],
  void Function(FakeBackend backend)? before,
}) => openToday(
  tester,
  routine: todayJson(),
  // "Find a clinic near me" ends on the map: blank tiles, a pretend location, no places
  overrides: [
    mapTilesProvider.overrideWithValue(BlankTiles()),
    deviceLocationProvider.overrideWithValue(FakeLocation()),
  ],
  before: (backend) {
    backend.on(
      'GET /places',
      const FakeAnswer(200, {
        'attribution': '© OpenStreetMap contributors',
        'truncated': false,
        'places': [],
      }),
    );
    backend.answers['GET /me/referral'] = [
      FakeAnswer(200, referral ?? noReferralJson()),
    ];
    backend.answers['GET /me/routine/paused'] = [
      FakeAnswer(200, pausedForSafetyJson(unsafe)),
    ];
    before?.call(backend);
  },
);

/// From now on [route] answers [answer].
void answerNow(FakeBackend backend, String route, Object? body) =>
    backend.answers[route] = [FakeAnswer(200, body)];

ProviderContainer containerOf(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));

void main() {
  group('39 see a dermatologist', () {
    testWidgets('opens by itself; Pause is sent and the card says so', (
      tester,
    ) async {
      final backend = await openAlerts(tester, referral: referralJson());

      expect(find.byType(ReferralSheet), findsOneWidget);
      expect(find.text('We recommend seeing a dermatologist'), findsOneWidget);
      expect(find.text(acneReason), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(ReferralSheet),
          matching: find.text(askMessage),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(ReferralSheet),
          matching: find.text('Acne Treatment'),
        ),
        findsOneWidget,
        reason: 'the step it pauses',
      );

      answerNow(backend, 'PUT /me/referral', referralJson(choice: 'pause'));
      answerNow(backend, 'GET /me/referral', referralJson(choice: 'pause'));
      await tap(tester, ReferralSheet.pauseLabel);

      expect(lastBody(backend, 'PUT /me/referral'), {'choice': 'pause'});
      expect(find.byType(ReferralSheet), findsNothing);
      expect(find.text('See a dermatologist'), findsOneWidget);
      expect(find.text(pausedMessage), findsOneWidget);
      expect(find.text('Change my answer'), findsOneWidget);
    });

    testWidgets('Change my answer: continue, from the Today card', (
      tester,
    ) async {
      final backend = await openAlerts(
        tester,
        referral: referralJson(choice: 'pause'),
      );
      expect(find.byType(ReferralSheet), findsNothing, reason: 'answered');

      await tap(tester, 'Change my answer');
      expect(find.byType(ReferralSheet), findsOneWidget);

      final continued = referralJson(choice: 'continue', paused: const []);
      answerNow(backend, 'PUT /me/referral', continued);
      answerNow(backend, 'GET /me/referral', continued);
      await tap(tester, ReferralSheet.continueLabel);

      expect(lastBody(backend, 'PUT /me/referral'), {'choice': 'continue'});
      expect(find.text(continuedMessage), findsOneWidget);
    });

    testWidgets(
      'closed without an answer: not again by itself; Answer on Today',
      (tester) async {
        final backend = await openAlerts(tester, referral: referralJson());
        expect(find.byType(ReferralSheet), findsOneWidget);

        await tester.tapAt(const Offset(20, 20)); // outside the sheet
        await tester.pumpAndSettle();
        expect(find.byType(ReferralSheet), findsNothing);
        expect(backend.count('PUT /me/referral'), 0, reason: 'nothing sent');

        // read again (pull to refresh): the same question does not pop up again
        containerOf(tester).read(careChangedSignalProvider.notifier).changed();
        await tester.pumpAndSettle();
        expect(find.byType(ReferralSheet), findsNothing);

        await tap(tester, 'Answer');
        expect(find.byType(ReferralSheet), findsOneWidget);
      },
    );

    testWidgets('never over another screen: it waits until Today is in front', (
      tester,
    ) async {
      final backend = await openAlerts(
        tester,
        before: (backend) => backend.answers['GET /skin-tips'] = [
          const FakeAnswer(200, skinTipsJson),
        ],
      );
      final router = containerOf(tester).read(routerProvider);
      unawaited(router.push(Routes.tips));
      await tester.pumpAndSettle();

      // a quiz answer on another screen brings a referral
      answerNow(backend, 'GET /me/referral', referralJson());
      containerOf(tester).read(careChangedSignalProvider.notifier).changed();
      await tester.pumpAndSettle();
      expect(find.byType(ReferralSheet), findsNothing, reason: 'Skin tips');

      router.pop();
      await tester.pumpAndSettle();
      expect(find.byType(ReferralSheet), findsOneWidget);
    });

    testWidgets('never over a dialog (e.g. the new badge) either', (
      tester,
    ) async {
      final backend = await openAlerts(tester);
      final navigator = Navigator.of(
        tester.element(find.byType(Scaffold).last),
        rootNavigator: true,
      );
      unawaited(
        showDialog<void>(
          context: navigator.context,
          builder: (_) => const AlertDialog(title: Text('New badge')),
        ),
      );
      await tester.pumpAndSettle();

      answerNow(backend, 'GET /me/referral', referralJson());
      containerOf(tester).read(careChangedSignalProvider.notifier).changed();
      await tester.pumpAndSettle();

      expect(find.byType(ReferralSheet), findsNothing);
      expect(find.text('New badge'), findsOneWidget);
    });

    testWidgets('not sent (offline): the message in the sheet, still open', (
      tester,
    ) async {
      final backend = await openAlerts(tester, referral: referralJson());
      backend.answers['PUT /me/referral'] = [const FakeAnswer.unreachable()];

      await tap(tester, ReferralSheet.pauseLabel);

      expect(find.byType(ReferralSheet), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(ReferralSheet),
          matching: find.textContaining('connection'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('Find a clinic near me: the sheet closes, the map opens', (
      tester,
    ) async {
      await openAlerts(tester, referral: referralJson());

      await tap(tester, FindClinicButton.label);

      expect(find.byType(ReferralSheet), findsNothing);
      expect(
        GoRouter.of(tester.element(find.byType(Scaffold).last)).state.uri.path,
        Routes.map,
      );
    });
  });

  group('40 paused for your safety', () {
    testWidgets('the Today card opens it: product, why, two ways out', (
      tester,
    ) async {
      await openAlerts(
        tester,
        unsafe: [unsafeStepJson(), unsafeStepJson(id: 4, mappingId: null)],
      );
      expect(find.text('Paused for your safety'), findsOneWidget);
      await tap(tester, 'See what to do');

      expect(find.byType(SafetyPausedScreen), findsOneWidget);
      expect(find.text(safetyMessage), findsOneWidget);
      expect(find.text('La Roche-Posay Retinol B3 Serum'), findsNWidgets(2));
      expect(find.text(retinolProblem), findsNWidgets(2));
      expect(
        find.text(UnsafeStepCard.chooseLabel),
        findsOneWidget,
        reason: 'only where a recommendation exists to choose from',
      );
      expect(find.text(UnsafeStepCard.removeLabel), findsNWidgets(2));
      expect(find.text('Continue'), findsNothing, reason: 'never "continue"');
    });

    testWidgets('no safe product left for the step: only Remove, and why', (
      tester,
    ) async {
      // real run 2026-12-09: during a pregnancy every anti-aging product is a retinoid, and
      // "Choose another product" opened an empty "This step changed" screen
      await openAlerts(
        tester,
        unsafe: [unsafeStepJson(mappingId: 9, canChooseAnother: false)],
      );
      await tap(tester, 'See what to do');

      expect(find.text(noOtherProductNote), findsOneWidget);
      expect(find.text(UnsafeStepCard.chooseLabel), findsNothing);
      expect(find.text(UnsafeStepCard.removeLabel), findsOneWidget);
    });

    testWidgets('Choose another product: the choice, then the review to save', (
      tester,
    ) async {
      await openAlerts(tester, unsafe: [unsafeStepJson(mappingId: 9)]);
      await tap(tester, 'See what to do');

      await tap(tester, UnsafeStepCard.chooseLabel);
      expect(find.byType(ChooseProductScreen), findsOneWidget);
      expect(find.text('Retinol Serum'), findsWidgets, reason: 'its products');

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(ReviewRoutineScreen), findsOneWidget);
    });

    testWidgets('Remove: asked first, then the review without the step', (
      tester,
    ) async {
      final backend = await openAlerts(
        tester,
        unsafe: [unsafeStepJson(mappingId: 9)],
      );
      await tap(tester, 'See what to do');

      await tap(tester, UnsafeStepCard.removeLabel);
      expect(find.text('Remove Retinol?'), findsOneWidget);
      await tap(tester, 'Cancel');
      expect(find.byType(ReviewRoutineScreen), findsNothing);

      await tap(tester, UnsafeStepCard.removeLabel);
      await tester.tap(find.text(UnsafeStepCard.removeLabel).last);
      await tester.pumpAndSettle();

      expect(find.byType(ReviewRoutineScreen), findsOneWidget);
      final builder = containerOf(tester).read(routineBuilderProvider);
      expect(
        builder.draftOf((timeOfDay: 'evening', mappingId: 9))!.included,
        isFalse,
      );
      expect(backend.count('PUT /me/routine'), 0, reason: 'the user saves');
    });

    testWidgets('nothing paused any more: said plainly', (tester) async {
      final backend = await openAlerts(tester, unsafe: [unsafeStepJson()]);
      await tap(tester, 'See what to do');

      answerNow(backend, 'GET /me/routine/paused', pausedForSafetyJson());
      await tester.fling(
        find.byType(ListView).last,
        const Offset(0, 400),
        1000,
      );
      await tester.pumpAndSettle();

      expect(find.text('Nothing is paused'), findsOneWidget);
    });
  });

  group('41 changing spot', () {
    testWidgets('Your skin today: the alert first, with the clinic button', (
      tester,
    ) async {
      await openAlerts(
        tester,
        before: (backend) => backend.answers['GET /me/recommendations'] = [
          FakeAnswer(
            200,
            recommendationsJson(changingSpotWarning: 'Please have it checked.'),
          ),
        ],
      );
      await tap(tester, 'Your skin today');

      expect(find.text('Please have it checked.'), findsOneWidget);
      await tap(tester, FindClinicButton.label);

      expect(find.byType(SkinTodayScreen), findsNothing);
      expect(
        GoRouter.of(tester.element(find.byType(Scaffold).last)).state.uri.path,
        Routes.map,
      );
    });

    // real run 2026-12-09: with both alerts, two identical red buttons were stacked
    for (final changingSpot in [null, 'Please have it checked.']) {
      testWidgets(
        'one clinic button (changing spot: ${changingSpot != null})',
        (tester) async {
          await openAlerts(
            tester,
            before: (backend) => backend.answers['GET /me/recommendations'] = [
              FakeAnswer(
                200,
                recommendationsJson(
                  seeDermatologist: ['acne'],
                  changingSpotWarning: changingSpot,
                ),
              ),
            ],
          );
          await tap(tester, 'Your skin today');
          expect(
            find.text('Please see a dermatologist'),
            findsNWidgets(changingSpot == null ? 1 : 2),
          );
          expect(find.text(FindClinicButton.label), findsOneWidget);
        },
      );
    }
  });

  group('every size', () {
    for (final (name, size) in [
      ('small phone', const Size(360, 640)),
      ('landscape', const Size(800, 360)),
    ]) {
      for (final scale in [1.0, 2.0]) {
        testWidgets('$name at ${scale}x: sheet, cards and screen 40 fit', (
          tester,
        ) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

          await openAlerts(
            tester,
            referral: referralJson(),
            unsafe: [unsafeStepJson()],
          );
          expect(find.byType(ReferralSheet), findsOneWidget);
          await tester.drag(find.byType(ReferralSheet), const Offset(0, -2000));
          await tester.pumpAndSettle();
          expect(
            find.text(ReferralSheet.continueLabel),
            findsOneWidget,
            reason: 'the sheet scrolls to its last button',
          );
          // at 2x the sheet fills the screen: closed as the back button would
          Navigator.of(tester.element(find.byType(ReferralSheet))).pop();
          await tester.pumpAndSettle();

          await tap(tester, 'See what to do');
          await tester.drag(find.byType(ListView).last, const Offset(0, -2000));
          await tester.pumpAndSettle();
          expect(find.text('Go to my profile'), findsOneWidget);
          expect(tester.takeException(), isNull);
        });
      }
    }
  });
}
