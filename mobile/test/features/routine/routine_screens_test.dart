import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/app.dart';
import 'package:skincare/core/auth/token_store.dart';
import 'package:skincare/core/device/device_time_zone.dart';
import 'package:skincare/core/providers.dart';
import 'package:skincare/core/push/push_messaging.dart';
import 'package:skincare/features/auth/data/google_account_picker.dart';
import 'package:skincare/features/today/screens/today_widgets.dart';
import 'package:skincare/features/routine/controllers/routine_builder.dart';
import 'package:skincare/features/routine/screens/own_product_sheet.dart';
import 'package:skincare/features/routine/screens/routine_screens.dart';

import '../../support/safety_answers.dart';
import '../../support/fake_backend.dart';
import '../../support/fake_device.dart';
import '../../support/fake_google.dart';
import '../../support/fake_push.dart';
import '../../support/profile_answers.dart';
import '../../support/routine_answers.dart';
import '../onboarding/onboarding_test.dart' show ingredientsJson;
import '../../support/today_answers.dart';
import 'routine_test.dart' show savedRoutine;

/// The whole app, signed in with an up-to-date quiz, on Today. [routine] = what GET /me/routine
/// answers (null = no routine yet); it is replaced by the saved routine after a save.
Future<FakeBackend> openToday(
  WidgetTester tester, {
  Map<String, Object?>? routine,
  Map<String, Object?>? recommendations,
  void Function(FakeBackend backend)? before,
  List<Override> overrides = const [],
}) async {
  Map<String, Object?>? current = routine;
  final backend = FakeBackend()
    ..on(
      'POST /auth/refresh',
      const FakeAnswer(200, {
        'access_token': 'a2',
        'refresh_token': 'r2',
        'token_type': 'bearer',
        'expires_in': 900,
      }),
    )
    ..on('GET /me/profile', FakeAnswer(200, profileJson()))
    ..on('GET /me/reminders', FakeAnswer(200, remindersJson()))
    ..on('GET /me/streak', FakeAnswer(200, streakJson()))
    ..on('GET /me/skin-forecast', FakeAnswer(200, forecastJson(made: false)))
    // the safety alerts on Today (Step 3): nothing to report, as for most users
    ..on('GET /me/referral', FakeAnswer(200, noReferralJson()))
    ..on('GET /me/routine/paused', FakeAnswer(200, pausedForSafetyJson()))
    ..on(
      'GET /me/recommendations',
      FakeAnswer(200, recommendations ?? recommendationsJson()),
    )
    ..on('GET /ingredients', FakeAnswer(200, ingredientsJson))
    ..serve(
      'GET /me/routine',
      (_) => current == null
          ? const FakeAnswer(404, noRoutineError)
          : FakeAnswer(200, current!),
    )
    // the live check: fragrance (2) is an allergy of this user (the server decides)
    ..serve('POST /me/routine/own-product-check', (request) {
      final ids = (request.body as Map)['ingredient_ids'] as List;
      return FakeAnswer(200, {
        'warnings': [
          if (ids.contains(2))
            {
              'ingredient': 'fragrance',
              'reason': 'allergy',
              'message': 'You told us you are allergic to fragrance.',
            },
        ],
      });
    })
    ..serve('PUT /me/routine', (request) {
      final day = routineDayJson(
        morning: [
          routineStepJson(
            1,
            'morning',
            1,
            'Cleanse',
            product: productJson(12, 'Gentle Gel'),
          ),
        ],
        evening: [
          routineStepJson(
            2,
            'evening',
            1,
            'Cleanse',
            product: productJson(11, 'Foaming Cleanser'),
          ),
          routineStepJson(
            3,
            'evening',
            5,
            'Acne Treatment',
            ownProductName: 'My Gel',
          ),
          routineStepJson(
            4,
            'evening',
            9,
            'Anti-Aging Treatment',
            product: productJson(91, 'Retinol Serum'),
            days: ['mon', 'wed', 'fri'],
          ),
        ],
      );
      current = day;
      return FakeAnswer(
        200,
        routineSavedJson(
          day,
          warnings: [
            {
              'step_title': 'Acne Treatment',
              'ingredient': 'fragrance',
              'reason': 'allergy',
              'message': 'You told us you are allergic to fragrance.',
            },
          ],
          keptApart: [keptApartJson()],
        ),
      );
    });
  before?.call(backend);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        tokenStoreProvider.overrideWithValue(MemoryTokenStore('r1')),
        httpAdapterProvider.overrideWithValue(backend),
        googleAccountPickerProvider.overrideWithValue(FakeGooglePicker()),
        pushMessagingProvider.overrideWithValue(FakePush()),
        deviceTimeZoneProvider.overrideWithValue(FakeTimeZone('Asia/Beirut')),
        ...overrides,
      ],
      child: const SkinCareApp(),
    ),
  );
  await tester.pumpAndSettle();
  return backend;
}

Future<void> tap(WidgetTester tester, String label) async {
  // a long list (Today) builds only the rows on screen: scroll until the label exists
  if (find.text(label).evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      find.text(label),
      300,
      scrollable: find.byType(Scrollable).first,
    );
  }
  final target = find.text(label).last;
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Map<String, dynamic> lastBody(FakeBackend backend, String route) =>
    backend.seen.lastWhere((r) => '${r.method} ${r.path}' == route).body
        as Map<String, dynamic>;

void main() {
  testWidgets('first time: Today → your skin → each step → review → saved', (
    tester,
  ) async {
    final backend = await openToday(tester);

    // 12: no routine yet
    expect(find.text('Get your routine'), findsOneWidget);
    await tap(tester, 'See my recommendations');

    // 19: the concerns in the server's words, with where they came from
    expect(find.byType(SkinTodayScreen), findsOneWidget);
    expect(find.text('Acne'), findsOneWidget);
    expect(find.text('From your photo'), findsOneWidget);
    expect(find.text('From your photo and quiz'), findsOneWidget);
    expect(
      find.text('From your latest scan and your skin quiz.'),
      findsOneWidget,
    );
    expect(find.text('Not medical advice.'), findsOneWidget);
    await tap(tester, 'Build my routine');

    // 20, step by step: every safe product, the first is the Top pick
    expect(find.text('Morning · Cleanse'), findsOneWidget);
    expect(find.text('Top pick'), findsOneWidget);
    expect(find.text('Available in pharmacies'), findsNWidgets(2));
    await tap(tester, 'Gentle Gel');
    await tap(tester, 'Choose · 1 of 4');
    expect(find.text('Evening · Cleanse'), findsOneWidget);
    await tap(tester, 'Choose · 2 of 4');

    // 21: own product, warned WHILE ticking by the server
    expect(find.text('Evening · Acne Treatment'), findsOneWidget);
    await tap(tester, "I'll use my own product");
    expect(find.byType(OwnProductSheet), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'My Gel');
    await tap(tester, 'Niacinamide');
    expect(find.textContaining('allergic'), findsNothing);
    await tap(tester, 'fragrance');
    expect(
      find.text(
        "You told us you are allergic to fragrance. You can still use it: it's your choice.",
      ),
      findsOneWidget,
    );
    expect(
      lastBody(backend, 'POST /me/routine/own-product-check')['ingredient_ids'],
      [2, 3],
    );
    await tap(tester, 'Use my product');
    expect(find.byType(OwnProductSheet), findsNothing);
    expect(find.text('My Gel'), findsOneWidget);
    await tap(tester, 'Choose · 3 of 4');

    // a treatment shows its days
    expect(find.text('Evening · Anti-Aging Treatment'), findsOneWidget);
    expect(
      find.text('Recommended: Monday, Wednesday and Friday.'),
      findsOneWidget,
    );
    await tap(tester, 'Choose · 4 of 4');

    // 22: review, then save
    expect(find.byType(ReviewRoutineScreen), findsOneWidget);
    expect(find.text('CeraVe Gentle Gel'), findsOneWidget);
    expect(find.text('Your own product'), findsOneWidget);
    // the own product's warning is on its row, in the server's words
    expect(
      find.text('You told us you are allergic to fragrance.'),
      findsOneWidget,
    );

    // asked BEFORE saving (2026-12-25): going back saves nothing
    await tap(tester, 'Save my routine');
    expect(find.text('Check your own product'), findsOneWidget);
    expect(
      find.text(
        'Nothing is saved yet. You can go back and choose another product.',
      ),
      findsOneWidget,
    );
    await tap(tester, goBackLabel);
    expect(find.text('Check your own product'), findsNothing);
    expect(find.byType(ReviewRoutineScreen), findsOneWidget);
    expect(backend.seen.where((r) => r.method == 'PUT'), isEmpty);

    await tap(tester, 'Save my routine');
    await tap(tester, saveAnywayLabel);

    expect(lastBody(backend, 'PUT /me/routine')['steps'], [
      {
        'time_of_day': 'morning',
        'mapping_id': 1,
        'product_id': 12,
        'has_product': true,
      },
      {
        'time_of_day': 'evening',
        'mapping_id': 1,
        'product_id': 11,
        'has_product': true,
      },
      {
        'time_of_day': 'evening',
        'mapping_id': 5,
        'own_product': {
          'name': 'My Gel',
          'ingredient_ids': [2, 3],
        },
        'has_product': true,
      },
      {
        'time_of_day': 'evening',
        'mapping_id': 9,
        'product_id': 91,
        'has_product': true,
      },
    ]);

    // 24: ready, with the counts, the reminder times and the server's warning
    expect(find.byType(RoutineReadyScreen), findsOneWidget);
    expect(
      find.text(
        "4 steps: 1 in the morning, 3 in the evening.\nWe'll remind you at 8:00 AM and 9:00 PM.",
      ),
      findsOneWidget,
    );
    expect(find.textContaining('allergic to fragrance'), findsOneWidget);
    // a step the server moved to other days, and why: in the server's own words
    expect(find.text('Acne Treatment: on different days'), findsOneWidget);
    expect(
      find.text(keptApartJson()['message']! as String, skipOffstage: false),
      findsOneWidget,
    );
    await tap(tester, 'Start today');

    // back on Today: the routine is there now, read again after the save
    expect(find.byType(TodayBanner), findsOneWidget);
    expect(find.text('Get your routine'), findsNothing);
    await tap(tester, 'Edit my routine');
    expect(find.byType(ReviewRoutineScreen), findsOneWidget);
  });

  testWidgets(
    'editing: as saved, "Not in your routine", "No longer recommended"',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final backend = await openToday(tester, routine: savedRoutine());
      await tap(tester, 'Edit my routine');

      expect(find.byType(ReviewRoutineScreen), findsOneWidget);
      expect(
        find.text('CeraVe Gentle Gel'),
        findsOneWidget,
        reason: 'as saved',
      );
      expect(find.text('My Acne Gel'), findsOneWidget);
      expect(find.text("Don't have it yet"), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp('Tuesday and Saturday')),
        findsOneWidget,
      );
      expect(find.text('No longer recommended'), findsOneWidget);
      expect(find.text('Brightening Serum'), findsOneWidget);
      expect(find.text('Not in your routine'), findsOneWidget);

      await tap(tester, 'Add');
      expect(find.text('Not in your routine'), findsNothing);
      await tap(tester, 'Save my routine');

      final steps = lastBody(backend, 'PUT /me/routine')['steps'] as List;
      expect(steps.map((s) => (s as Map)['mapping_id']), [1, 1, 5, 9]);
      expect((steps[2] as Map)['own_product'], {
        'name': 'My Acne Gel',
        'ingredient_ids': [3, 8],
      });
      semantics.dispose();
    },
  );

  group('"Skip this step" while choosing (real phone, 2026-12-25)', () {
    testWidgets(
      'a treatment at once, a cleanser after a question; added back later',
      (tester) async {
        final backend = await openToday(tester);
        await tap(tester, 'See my recommendations');
        await tap(tester, 'Build my routine');

        // 1 of 4, the morning cleanser: a basic step asks first, "Keep" stays
        expect(find.text('Morning · Cleanse'), findsOneWidget);
        await tap(tester, skipStepLabel);
        expect(find.text('Skip Cleanse?'), findsOneWidget);
        await tap(tester, 'Keep this step');
        expect(find.text('Morning · Cleanse'), findsOneWidget);
        await tap(tester, skipStepLabel);
        await tap(tester, 'Skip it');

        // 2 of 4 chosen; 3 of 4, a treatment: skipped without a question
        expect(find.text('Evening · Cleanse'), findsOneWidget);
        await tap(tester, 'Choose · 2 of 4');
        expect(find.text('Evening · Acne Treatment'), findsOneWidget);
        await tap(tester, skipStepLabel);
        expect(find.text('Skip Acne Treatment?'), findsNothing);

        // 4 of 4, then the review: the skipped steps wait under "Not in your routine"
        expect(find.text('Evening · Anti-Aging Treatment'), findsOneWidget);
        await tap(tester, 'Choose · 4 of 4');
        expect(find.byType(ReviewRoutineScreen), findsOneWidget);
        expect(find.text('Not in your routine'), findsOneWidget);
        expect(find.text('Add Cleanse'), findsNothing);
        expect(find.bySemanticsLabel('Add Cleanse'), findsOneWidget);
        expect(find.bySemanticsLabel('Add Acne Treatment'), findsOneWidget);

        await tap(tester, 'Save my routine');
        final steps = lastBody(backend, 'PUT /me/routine')['steps'] as List;
        expect(steps.map((s) => ((s as Map)['time_of_day'], s['mapping_id'])), [
          ('evening', 1),
          ('evening', 9),
        ]);
      },
    );

    testWidgets('back to a skipped step: "Choose" takes it again', (
      tester,
    ) async {
      await openToday(tester);
      await tap(tester, 'See my recommendations');
      await tap(tester, 'Build my routine');
      await tap(tester, 'Choose · 1 of 4');
      await tap(tester, 'Choose · 2 of 4');
      await tap(tester, skipStepLabel); // the acne treatment → step 4
      await tester.pageBack(); // back to the acne treatment
      await tester.pumpAndSettle();
      expect(find.text('Evening · Acne Treatment'), findsOneWidget);
      await tap(tester, 'Choose · 3 of 4');
      await tap(tester, 'Choose · 4 of 4');
      expect(find.text('Not in your routine'), findsNothing);
    });

    testWidgets(
      'the review\'s "Leave this step out" asks for a basic step too',
      (tester) async {
        await openToday(tester, routine: savedRoutine());
        await tap(tester, 'Edit my routine');
        await tester.tap(find.byTooltip('Change Cleanse').first);
        await tester.pumpAndSettle();
        await tap(tester, 'Leave this step out');
        expect(find.text('Skip Cleanse?'), findsOneWidget);
        await tap(tester, 'Keep this step');
        expect(find.byType(ChooseProductScreen), findsOneWidget);
      },
    );

    testWidgets('fits a small phone at 200 % text', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await openToday(tester);
      await tap(tester, 'See my recommendations');
      await tap(tester, 'Build my routine');
      expect(find.text(skipStepLabel), findsOneWidget);
      await tap(tester, skipStepLabel);
      expect(tester.takeException(), isNull, reason: 'the question');
      await tap(tester, 'Skip it');
      expect(tester.takeException(), isNull);
      expect(find.text('Evening · Cleanse'), findsOneWidget);
    });
  });

  group('an own product the user should not use (real phone, 2026-12-25)', () {
    // the student's own product had parabens, an allergy of theirs: the warning came only AFTER
    // the save, with no way to cancel
    void warnPropyleneGlycol(FakeBackend backend) => backend.serve(
      'POST /me/routine/own-product-check',
      (request) {
        final ids = (request.body as Map)['ingredient_ids'] as List;
        return FakeAnswer(200, {
          'warnings': [
            if (ids.contains(8))
              {
                'ingredient': 'Propylene Glycol',
                'reason': 'allergy',
                'message': 'You told us you are allergic to Propylene Glycol.',
              },
          ],
        });
      },
    );

    testWidgets(
      'editing: the warning is on its row; going back saves nothing',
      (tester) async {
        final backend = await openToday(
          tester,
          routine: savedRoutine(),
          before: warnPropyleneGlycol,
        );
        await tap(tester, 'Edit my routine');
        expect(
          find.text('You told us you are allergic to Propylene Glycol.'),
          findsOneWidget,
          reason: 'shown as soon as the review opens',
        );

        await tap(tester, 'Save my routine');
        expect(find.text('Check your own product'), findsOneWidget);
        expect(find.text('Acne Treatment'), findsWidgets);
        await tap(tester, goBackLabel);
        expect(backend.count('PUT /me/routine'), 0);

        // choosing a catalogue product instead: no question any more
        await tester.tap(find.byTooltip('Change Acne Treatment'));
        await tester.pumpAndSettle();
        await tap(tester, 'Blemish Control Gel');
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(
          find.text('You told us you are allergic to Propylene Glycol.'),
          findsNothing,
        );
        await tap(tester, 'Save my routine');
        expect(find.text('Check your own product'), findsNothing);
        expect(backend.count('PUT /me/routine'), 1);
      },
    );

    testWidgets(
      'the check cannot be made: the save goes on (it checks again)',
      (tester) async {
        final backend = await openToday(
          tester,
          routine: savedRoutine(),
          before: (backend) => backend.serve(
            'POST /me/routine/own-product-check',
            (_) => const FakeAnswer.unreachable(),
          ),
        );
        await tap(tester, 'Edit my routine');
        await tap(tester, 'Save my routine');
        expect(find.text('Check your own product'), findsNothing);
        expect(backend.count('PUT /me/routine'), 1);
      },
    );
  });

  group('a cleanser whose recommendation changed: the swap card', () {
    // real run 2026-12-09: the new Cleanse started out ("Add"), so the routine could be saved
    // without any cleanser
    Map<String, Object?> savedWithOldCleanser() => routineDayJson(
      morning: [
        routineStepJson(
          1,
          'morning',
          30,
          'Cleanse',
          category: 'cleanse',
          product: productJson(31, 'SA Smoothing Cleanser'),
        ),
      ],
    );

    testWidgets('old → new; Replace; saved with the new one', (tester) async {
      final backend = await openToday(tester, routine: savedWithOldCleanser());
      await tap(tester, 'Edit my routine');

      expect(find.text('Cleanse: new product suggested'), findsOneWidget);
      expect(find.text('CeraVe SA Smoothing Cleanser'), findsOneWidget);
      expect(find.text('CeraVe Foaming Cleanser'), findsOneWidget);
      expect(
        find.text('No longer recommended'),
        findsNothing,
        reason: 'shown once, as a swap',
      );

      await tap(tester, 'Save my routine');
      expect(find.text(RoutineBuilder.chooseSwaps), findsOneWidget);
      expect(backend.count('PUT /me/routine'), 0);

      await tap(tester, 'Replace');
      expect(find.text('Cleanse: new product suggested'), findsNothing);
      expect(
        find.text('Replaces CeraVe SA Smoothing Cleanser'),
        findsOneWidget,
      );
      await tap(tester, 'Save my routine');

      final steps = lastBody(backend, 'PUT /me/routine')['steps'] as List;
      expect(steps.map((s) => ((s as Map)['mapping_id'], s['product_id'])), [
        (1, 11),
      ]);
    });

    testWidgets('fits a small phone at 200 % text', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      await openToday(tester, routine: savedWithOldCleanser());
      await tap(tester, 'Edit my routine');
      await tap(tester, 'Replace');
      expect(tester.takeException(), isNull);
      expect(
        find.text('Replaces CeraVe SA Smoothing Cleanser'),
        findsOneWidget,
      );
    });

    testWidgets('Choose another: the product screen says why', (tester) async {
      await openToday(tester, routine: savedWithOldCleanser());
      await tap(tester, 'Edit my routine');
      await tap(tester, 'Choose another');

      expect(find.byType(ChooseProductScreen), findsOneWidget);
      expect(
        find.textContaining(
          'CeraVe SA Smoothing Cleanser is no longer suggested',
        ),
        findsOneWidget,
      );
      expect(find.text("I don't have it yet"), findsOneWidget);
    });
  });

  testWidgets('a step can be left out from the review, and added back', (
    tester,
  ) async {
    await openToday(tester, routine: savedRoutine());
    await tap(tester, 'Edit my routine');
    await tester.tap(find.byTooltip('Change Anti-Aging Treatment'));
    await tester.pumpAndSettle();
    await tap(tester, 'Leave this step out');

    expect(find.byType(ReviewRoutineScreen), findsOneWidget);
    expect(find.text('Retinol Serum'), findsNothing);
    expect(
      find.text('Anti-Aging Treatment'),
      findsOneWidget,
      reason: 'under "Not in your routine"',
    );
  });

  testWidgets(
    'two treatments clash: the server\'s words, then change a product',
    (tester) async {
      await openToday(
        tester,
        routine: savedRoutine(),
        before: (backend) => backend.serve(
          'PUT /me/routine',
          (_) => FakeAnswer(
            409,
            errorBody(
              'steps_conflict',
              'Anti-Aging Treatment cannot be used on the same evenings as Acne Treatment.',
              {
                'time_of_day': 'evening',
                'steps': ['Acne Treatment', 'Anti-Aging Treatment'],
              },
            ),
          ),
        ),
      );
      await tap(tester, 'Edit my routine');
      await tap(tester, 'Save my routine');

      expect(find.text("These two can't share a night"), findsOneWidget);
      expect(
        find.text(
          'Anti-Aging Treatment cannot be used on the same evenings as Acne Treatment.',
        ),
        findsOneWidget,
      );
      await tap(tester, 'Change a product');
      expect(find.text('Evening · Acne Treatment'), findsOneWidget);
    },
  );

  testWidgets(
    'a product no longer safe is never swapped: the step asks again',
    (tester) async {
      final recommendations = recommendationsJson();
      ((recommendations['steps']! as List)[0] as Map)['products'] = [
        productJson(11, 'Foaming Cleanser'),
      ];
      final backend = await openToday(
        tester,
        routine: savedRoutine(),
        recommendations: recommendations,
      );
      await tap(tester, 'Edit my routine');

      expect(find.text('Needs a product'), findsOneWidget);
      await tap(tester, 'Save my routine');
      expect(
        find.text('Choose a product for every step first.'),
        findsOneWidget,
      );
      expect(backend.count('PUT /me/routine'), 0);

      await tester.tap(find.byTooltip('Change Cleanse').first);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('no longer suggested for you'),
        findsOneWidget,
      );
    },
  );

  testWidgets('your skin today: alerts first, then what was left out and why', (
    tester,
  ) async {
    await openToday(
      tester,
      recommendations: recommendationsJson(
        changingSpotWarning:
            'A changing spot should be checked by a dermatologist.',
        seeDermatologist: ['acne'],
        skipped: [
          {
            'time_of_day': 'evening',
            'title': 'Anti-Aging Treatment',
            'concerns': ['wrinkles'],
            'reason': 'pregnancy',
            'message': 'Not advised during pregnancy or breastfeeding, so this step is left out.',
          },
        ],
      ),
    );
    await tap(tester, 'See my recommendations');

    expect(find.text('Please see a dermatologist'), findsNWidgets(2));
    expect(
      find.text('A changing spot should be checked by a dermatologist.'),
      findsOneWidget,
    );
    expect(find.text('Left out for you'), findsOneWidget);
    expect(find.text('Evening · Anti-Aging Treatment'), findsOneWidget);
    final alertTop = tester
        .getTopLeft(find.text('Please see a dermatologist').first)
        .dy;
    final concernTop = tester.getTopLeft(find.text('Acne')).dy;
    expect(alertTop, lessThan(concernTop), reason: 'alerts are shown first');
  });

  testWidgets('the recommendations cannot load: Try again', (tester) async {
    await openToday(
      tester,
      before: (backend) => backend.answers['GET /me/recommendations'] = [
        const FakeAnswer.unreachable(),
        FakeAnswer(200, recommendationsJson()),
      ],
    );
    await tap(tester, 'See my recommendations');
    expect(find.text('No connection'), findsOneWidget);
    await tap(tester, 'Try again');
    expect(find.text('Acne'), findsOneWidget);
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets(
      'every routine screen fits a small phone (360 x 640), text x$scale',
      (tester) async {
        tester.view.physicalSize = const Size(360, 640);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        await openToday(tester);
        expect(tester.takeException(), isNull, reason: 'Today card');
        await tap(tester, 'See my recommendations');
        expect(tester.takeException(), isNull, reason: '19');
        await tap(tester, 'Build my routine');
        expect(tester.takeException(), isNull, reason: '20');
        await tap(tester, 'Choose · 1 of 4');
        await tap(tester, 'Choose · 2 of 4');
        await tap(tester, "I'll use my own product");
        expect(tester.takeException(), isNull, reason: '21');
        await tester.enterText(find.byType(TextField), 'My Gel');
        // "Done" closes the keyboard, as a user does: a focused field keeps scrolling itself
        // back into view, so at 200 % the chips below could not be reached
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        await tap(tester, 'fragrance');
        // the tap really ticked it (a missed tap on an off-screen chip once went unnoticed)
        expect(
          find.textContaining('allergic to fragrance', skipOffstage: false),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull, reason: '21 with a warning');
        await tap(tester, 'Use my product');
        await tap(tester, 'Choose · 3 of 4');
        expect(tester.takeException(), isNull, reason: '20 with days');
        await tap(tester, 'Choose · 4 of 4');
        expect(tester.takeException(), isNull, reason: '22');
        await tap(tester, 'Save my routine');
        expect(find.text('Check your own product'), findsOneWidget);
        expect(tester.takeException(), isNull, reason: 'own product question');
        await tap(tester, saveAnywayLabel);
        expect(find.byType(RoutineReadyScreen), findsOneWidget);
        expect(tester.takeException(), isNull, reason: '24');
      },
    );
  }
}
