import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/core/auth/session_manager.dart';
import 'package:skincare/core/network/api_exception.dart';
import 'package:skincare/features/routine/controllers/routine_builder.dart';
import 'package:skincare/features/routine/controllers/routine_screen_controllers.dart';
import 'package:skincare/features/routine/data/routine_repository.dart';

import '../../support/fake_backend.dart';
import '../../support/routine_answers.dart';
import '../auth/auth_test_support.dart';
import '../onboarding/onboarding_test.dart' show ingredientsJson;

const cleanseAm = (timeOfDay: 'morning', mappingId: 1);
const cleansePm = (timeOfDay: 'evening', mappingId: 1);
const acne = (timeOfDay: 'evening', mappingId: 5);
const retinol = (timeOfDay: 'evening', mappingId: 9);

/// Lets the fake backend answer (its answers go through Dio's timers): at most ~1 s.
Future<void> settle([bool Function()? done]) async {
  for (var i = 0; i < 100; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
    if (done == null ? i >= 4 : done()) return;
  }
}

Future<AuthHarness> signedIn() async {
  final h = AuthHarness();
  await h.session.signIn(
    const TokenPair(accessToken: 'a', refreshToken: 'r', expiresIn: 900),
  );
  return h;
}

/// A signed-in user with these answers; the builder loaded.
Future<(AuthHarness, RoutineBuilder)> builder({
  Map<String, Object?>? recommendations,
  FakeAnswer? routine,
}) async {
  final h = await signedIn();
  h.backend
    ..on(
      'GET /me/recommendations',
      FakeAnswer(200, recommendations ?? recommendationsJson()),
    )
    ..on('GET /me/routine', routine ?? const FakeAnswer(404, noRoutineError));
  h.read(routineBuilderProvider);
  await settle(() => !h.container.read(routineBuilderProvider).loading);
  return (h, h.container.read(routineBuilderProvider.notifier));
}

RoutineBuilderState stateOf(AuthHarness h) =>
    h.container.read(routineBuilderProvider);

/// A saved routine: cleanse AM with the second product, acne with an OWN product (2 ticked
/// ingredients) not bought yet, retinol on the user's own days, and a step whose rule is gone.
Map<String, Object?> savedRoutine() => routineDayJson(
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
      5,
      'Acne Treatment',
      ownProductName: 'My Acne Gel',
      ownIngredients: [
        {'id': 3, 'name': 'Niacinamide'},
        {'id': 8, 'name': 'Propylene Glycol'},
      ],
      needsProduct: true,
    ),
    routineStepJson(
      3,
      'evening',
      9,
      'Anti-Aging Treatment',
      product: productJson(91, 'Retinol Serum'),
      days: ['tue', 'sat'],
    ),
    routineStepJson(
      4,
      'evening',
      40,
      'Brightening Serum',
      product: productJson(401, 'Vitamin C'),
    ),
  ],
);

void main() {
  group('repository', () {
    test(
      'recommendations in the server\'s words, with sources and products',
      () async {
        final h = await signedIn();
        h.backend.on(
          'GET /me/recommendations',
          FakeAnswer(200, recommendationsJson()),
        );

        final r = await h.container
            .read(routineRepositoryProvider)
            .recommendations();

        expect(r.concerns.map((c) => c.displayName), ['Acne', 'Oiliness']);
        expect(r.concerns[1].sources, ['photo', 'quiz']);
        final acneStep = r.stepByKey(acne)!;
        expect(acneStep.products.map((p) => p.name), [
          'Effaclar Duo+M',
          'Blemish Control Gel',
        ]);
        expect(acneStep.products.first.topPick, isTrue);
        expect(acneStep.products.first.whereToBuy, 'Available in pharmacies');
        expect(r.stepByKey(retinol)!.days, ['mon', 'wed', 'fri']);
      },
    );

    test('no routine yet = null; any other failure is passed on', () async {
      final h = await signedIn();
      final repository = h.container.read(routineRepositoryProvider);
      h.backend.on('GET /me/routine', const FakeAnswer(404, noRoutineError));
      expect(await repository.today(), isNull);

      h.backend.answers['GET /me/routine'] = [
        FakeAnswer(500, errorBody('internal_error', 'Oops')),
      ];
      expect(
        repository.today,
        throwsA(
          isA<ApiException>().having((e) => e.code, 'code', 'internal_error'),
        ),
      );
    });

    test('a wrong-shaped answer is one clear error, never a crash', () async {
      final h = await signedIn();
      h.backend.on(
        'GET /me/recommendations',
        const FakeAnswer(200, {'steps': 'x'}),
      );
      expect(
        h.container.read(routineRepositoryProvider).recommendations,
        throwsA(
          isA<ApiException>().having(
            (e) => e.code,
            'code',
            ApiException.unexpectedResponse,
          ),
        ),
      );
    });

    test('the saved routine: own product with what was ticked', () async {
      final h = await signedIn();
      h.backend.on('GET /me/routine', FakeAnswer(200, savedRoutine()));

      final day = (await h.container.read(routineRepositoryProvider).today())!;

      final own = day.evening.first;
      expect(own.key, acne);
      expect(own.ownProductName, 'My Acne Gel');
      expect(own.ownProductIngredients.map((i) => i.id), [3, 8]);
      expect(own.needsProduct, isTrue);
    });
  });

  group('first time', () {
    test('every recommended step is in, with its Top pick', () async {
      final (h, b) = await builder();
      final s = stateOf(h);

      expect(s.editing, isFalse);
      expect(s.includedSteps.length, 4);
      expect(s.draftOf(cleanseAm)!.productId, 11);
      expect(s.draftOf(acne)!.productId, 51);
      expect(s.leaving, isEmpty);
      expect(s.canSave, isTrue);
      expect(
        [for (final step in b.body()) step.toJson()],
        [
          {
            'time_of_day': 'morning',
            'mapping_id': 1,
            'product_id': 11,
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
            'product_id': 51,
            'has_product': true,
          },
          {
            'time_of_day': 'evening',
            'mapping_id': 9,
            'product_id': 91,
            'has_product': true,
          },
        ],
      );
    });

    test('loading failed: the error, then Try again works', () async {
      final h = await signedIn();
      h.backend
        ..on('GET /me/recommendations', const FakeAnswer.unreachable())
        ..on('GET /me/recommendations', FakeAnswer(200, recommendationsJson()))
        ..on('GET /me/routine', const FakeAnswer(404, noRoutineError));
      h.read(routineBuilderProvider);
      await settle(() => !stateOf(h).loading);
      expect(stateOf(h).loadError!.code, ApiException.networkUnavailable);

      await h.container.read(routineBuilderProvider.notifier).load();

      expect(stateOf(h).loadError, isNull);
      expect(stateOf(h).includedSteps.length, 4);
    });

    test(
      'a failing saved routine is a load error too (not "first time")',
      () async {
        final (h, _) = await builder(
          routine: FakeAnswer(500, errorBody('internal_error', 'Oops')),
        );
        expect(stateOf(h).loadError!.code, 'internal_error');
        expect(stateOf(h).recommendations, isNull);
      },
    );
  });

  group('editing a saved routine', () {
    test('each step starts as it was saved', () async {
      final (h, _) = await builder(routine: FakeAnswer(200, savedRoutine()));
      final s = stateOf(h);

      expect(s.editing, isTrue);
      expect(s.draftOf(cleanseAm)!.productId, 12, reason: 'not the Top pick');
      final own = s.draftOf(acne)!;
      expect(own.own!.name, 'My Acne Gel');
      expect(own.own!.ingredientIds, {3, 8});
      expect(own.hasProduct, isFalse, reason: '"I don\'t have it yet" kept');
      expect(s.draftOf(retinol)!.days, [
        'tue',
        'sat',
      ], reason: "the user's days");
    });

    test(
      '"Remove" (screen 40): the review opens with the step left out',
      () async {
        final (h, b) = await builder(routine: FakeAnswer(200, savedRoutine()));
        expect(stateOf(h).draftOf(retinol)!.included, isTrue);

        await b.leaveOut(retinol);

        expect(stateOf(h).draftOf(retinol)!.included, isFalse);
        expect(b.body().map((s) => s.key), isNot(contains(retinol)));
        expect(h.backend.count('PUT /me/routine'), 0, reason: 'the user saves');
      },
    );

    test('"Remove" right away waits for the routine to load first', () async {
      final h = await signedIn();
      h.backend
        ..on(
          'GET /me/recommendations',
          FakeAnswer(
            200,
            recommendationsJson(),
            const {},
            const Duration(milliseconds: 150),
          ),
        )
        ..on('GET /me/routine', FakeAnswer(200, savedRoutine()));
      final b = h.container.read(routineBuilderProvider.notifier);
      h.read(routineBuilderProvider);

      await b.leaveOut(retinol);

      expect(stateOf(h).draftOf(retinol)!.included, isFalse);
    });

    test('a recommended step the routine does not have starts OUT', () async {
      final (h, _) = await builder(routine: FakeAnswer(200, savedRoutine()));
      expect(stateOf(h).draftOf(cleansePm)!.included, isFalse);
    });

    test('a saved step no longer recommended is listed as leaving', () async {
      final (h, b) = await builder(routine: FakeAnswer(200, savedRoutine()));
      expect(stateOf(h).leaving.map((s) => s.title), ['Brightening Serum']);
      expect(
        b.body().map((s) => s.key.mappingId),
        isNot(contains(40)),
        reason: 'never sent (the server would refuse it)',
      );
    });

    test(
      'sent back unchanged: own product and its ticks, days, not bought',
      () async {
        final (_, b) = await builder(routine: FakeAnswer(200, savedRoutine()));
        expect(
          [for (final step in b.body()) step.toJson()],
          [
            {
              'time_of_day': 'morning',
              'mapping_id': 1,
              'product_id': 12,
              'has_product': true,
            },
            {
              'time_of_day': 'evening',
              'mapping_id': 5,
              'own_product': {
                'name': 'My Acne Gel',
                'ingredient_ids': [3, 8],
              },
              'has_product': false,
            },
            {
              'time_of_day': 'evening',
              'mapping_id': 9,
              'product_id': 91,
              'has_product': true,
              'days': ['tue', 'sat'],
            },
          ],
        );
      },
    );

    test(
      'days equal to the recommended ones are not sent as the user\'s',
      () async {
        final saved = savedRoutine();
        ((saved['evening']! as List)[1] as Map)['days'] = ['fri', 'mon', 'wed'];
        final (h, _) = await builder(routine: FakeAnswer(200, saved));
        expect(stateOf(h).draftOf(retinol)!.days, isNull);
      },
    );

    test(
      'a saved product that is no longer safe is never swapped silently',
      () async {
        final saved = savedRoutine();
        // the saved cleanser (12) is no longer among the safe products
        final recommendations = recommendationsJson();
        ((recommendations['steps']! as List)[0] as Map)['products'] = [
          productJson(11, 'Foaming Cleanser', topPick: true),
        ];
        final (h, b) = await builder(
          recommendations: recommendations,
          routine: FakeAnswer(200, saved),
        );
        final draft = stateOf(h).draftOf(cleanseAm)!;
        expect(draft.productGone, isTrue);
        expect(
          draft.productId,
          isNull,
          reason: 'not the Top pick in its place',
        );
        expect(stateOf(h).canSave, isFalse);

        expect(await b.save(), isFalse);
        expect(stateOf(h).message, RoutineBuilder.chooseProducts);
        expect(h.backend.count('PUT /me/routine'), 0);

        b.chooseProduct(cleanseAm, 11);
        expect(stateOf(h).canSave, isTrue);
        expect(stateOf(h).message, isNull);
      },
    );
  });

  // real run 2026-12-09: severe acne moved the cleanser to another rule; the new Cleanse started
  // OUT ("Add") and the old one left, so a user who did not notice saved without a cleanser
  group('a base step whose recommendation changed is swapped', () {
    /// Saved: the acne cleanser (rule 30) morning and evening + a treatment whose rule is gone.
    /// Now recommended: the oiliness cleanser (rule 1) morning and evening.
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
      evening: [
        routineStepJson(
          2,
          'evening',
          30,
          'Cleanse',
          category: 'cleanse',
          product: productJson(31, 'SA Smoothing Cleanser'),
        ),
        routineStepJson(
          3,
          'evening',
          40,
          'Brightening Serum',
          product: productJson(41, 'Vitamin C Serum'),
        ),
      ],
    );

    test(
      'the new step starts IN, with no product, and knows the old one',
      () async {
        final (h, _) = await builder(
          routine: FakeAnswer(200, savedWithOldCleanser()),
        );
        for (final key in [cleanseAm, cleansePm]) {
          final draft = stateOf(h).draftOf(key)!;
          expect(draft.included, isTrue, reason: '$key');
          expect(draft.productId, isNull, reason: 'never chosen silently');
          expect(draft.replaces!.product!.name, 'SA Smoothing Cleanser');
          expect(draft.swapPending, isTrue);
        }
        expect(
          stateOf(h).draftOf(cleanseAm)!.replaces!.timeOfDay,
          'morning',
          reason: 'morning swaps with morning',
        );
        expect(
          stateOf(h).leaving.map((s) => s.title),
          ['Brightening Serum'],
          reason: 'a swapped step is shown once, on its new step; a treatment still leaves',
        );
        expect(
          stateOf(h).draftOf(acne)!.included,
          isFalse,
          reason: 'treatments still start out ("Add")',
        );
      },
    );

    test('no save until replaced; Replace = the Top pick', () async {
      final (h, b) = await builder(
        routine: FakeAnswer(200, savedWithOldCleanser()),
      );
      expect(await b.save(), isFalse);
      expect(stateOf(h).message, RoutineBuilder.chooseSwaps);
      expect(h.backend.count('PUT /me/routine'), 0);

      b.replaceWithTopPick(cleanseAm);
      b.chooseProduct(cleansePm, 11);
      final draft = stateOf(h).draftOf(cleanseAm)!;
      expect(draft.productId, 11);
      expect(draft.swapPending, isFalse);
      expect(draft.replaces, isNotNull, reason: 'still says what it replaces');
      expect(stateOf(h).canSave, isTrue);
      expect(
        b.body().map((s) => (s.key.timeOfDay, s.key.mappingId, s.productId)),
        [('morning', 1, 11), ('evening', 1, 11)],
      );
    });

    test('a base step still recommended is not a swap', () async {
      final (h, _) = await builder(routine: FakeAnswer(200, savedRoutine()));
      expect(stateOf(h).draftOf(cleanseAm)!.replaces, isNull);
      expect(stateOf(h).draftOf(cleansePm)!.included, isFalse);
    });
  });

  group('choices', () {
    test('only one of the step\'s safe products can be chosen', () async {
      final (h, b) = await builder();
      b.chooseProduct(acne, 52);
      expect(stateOf(h).draftOf(acne)!.productId, 52);
      b.chooseProduct(acne, 11); // a product of another step
      expect(stateOf(h).draftOf(acne)!.productId, 52);
    });

    test(
      'own product: trimmed, within the server\'s limits, replaces the product',
      () async {
        final (h, b) = await builder();
        expect(b.useOwnProduct(acne, ' x ', {}), isFalse, reason: 'too short');
        expect(
          b.useOwnProduct(acne, 'a' * 201, {}),
          isFalse,
          reason: 'too long',
        );
        expect(
          b.useOwnProduct(acne, 'Gel', {for (var i = 0; i < 51; i++) i}),
          isFalse,
          reason: 'more than 50 ingredients',
        );
        expect(stateOf(h).draftOf(acne)!.productId, 51, reason: 'unchanged');

        expect(b.useOwnProduct(acne, '  My Gel ', {8, 3}), isTrue);
        final draft = stateOf(h).draftOf(acne)!;
        expect(draft.own!.name, 'My Gel');
        expect(draft.productId, isNull);
        expect(b.body()[2].toJson(), {
          'time_of_day': 'evening',
          'mapping_id': 5,
          'own_product': {
            'name': 'My Gel',
            'ingredient_ids': [3, 8],
          },
          'has_product': true,
        });

        b.chooseProduct(acne, 51); // back to a catalogue product
        expect(stateOf(h).draftOf(acne)!.own, isNull);
      },
    );

    test('days: weekday order, never empty, recommended = not sent', () async {
      final (h, b) = await builder();
      b.setDays(retinol, ['sat', 'tue']);
      expect(stateOf(h).draftOf(retinol)!.days, ['tue', 'sat']);
      b.setDays(retinol, []);
      expect(stateOf(h).draftOf(retinol)!.days, [
        'tue',
        'sat',
      ], reason: 'unchanged');
      b.setDays(retinol, ['fri', 'wed', 'mon']);
      expect(stateOf(h).draftOf(retinol)!.days, isNull);
    });

    test(
      'leaving a step out and bringing it back; nothing left = no save',
      () async {
        final (h, b) = await builder();
        b.include(retinol, false);
        expect(b.body().map((s) => s.key), isNot(contains(retinol)));
        b.include(retinol, true);
        expect(b.body().map((s) => s.key), contains(retinol));

        for (final key in [cleanseAm, cleansePm, acne, retinol]) {
          b.include(key, false);
        }
        expect(stateOf(h).canSave, isFalse);
        expect(await b.save(), isFalse);
        expect(h.backend.count('PUT /me/routine'), 0);
      },
    );

    test('"I don\'t have it yet" is sent as has_product false', () async {
      final (_, b) = await builder();
      b.setHasProduct(acne, false);
      expect(b.body()[2].toJson()['has_product'], isFalse);
    });
  });

  group('saving', () {
    test('saved: the answer with the server\'s warnings', () async {
      final (h, b) = await builder();
      h.backend.on(
        'PUT /me/routine',
        FakeAnswer(
          200,
          routineSavedJson(
            routineDayJson(
              evening: [routineStepJson(2, 'evening', 5, 'Acne Treatment')],
            ),
            warnings: [
              {
                'step_title': 'Acne Treatment',
                'ingredient': 'Propylene Glycol',
                'reason': 'allergy',
                'message': 'You told us you are allergic to Propylene Glycol.',
              },
            ],
          ),
        ),
      );

      expect(await b.save(), isTrue);

      expect(h.lastBody('PUT /me/routine')['steps'], hasLength(4));
      final result = stateOf(h).result!;
      expect(result.warnings.single.message, contains('Propylene Glycol'));
      expect(result.day.evening.single.title, 'Acne Treatment');
    });

    test(
      'two treatments clash (409): the clash screen, the choices kept',
      () async {
        final (h, b) = await builder();
        b.chooseProduct(acne, 52);
        h.backend.on(
          'PUT /me/routine',
          FakeAnswer(
            409,
            errorBody(
              'steps_conflict',
              'Acne Treatment cannot be used on the same evenings as Anti-Aging Treatment.',
              {
                'time_of_day': 'evening',
                'steps': ['Acne Treatment', 'Anti-Aging Treatment'],
              },
            ),
          ),
        );

        expect(await b.save(), isFalse);

        final conflict = stateOf(h).conflict!;
        expect(conflict.titles, ['Acne Treatment', 'Anti-Aging Treatment']);
        expect(conflict.timeOfDay, 'evening');
        expect(conflict.message, startsWith('Acne Treatment cannot'));
        expect(stateOf(h).draftOf(acne)!.productId, 52);
        expect(stateOf(h).busy, isFalse);

        b.chooseProduct(acne, 51); // another product: the clash message goes
        expect(stateOf(h).conflict, isNull);
      },
    );

    test(
      'recommendations changed (422): reloaded, choices that fit kept',
      () async {
        final (h, b) = await builder();
        b.chooseProduct(acne, 52);
        b.setDays(retinol, ['tue']);
        // meanwhile the cleanser 12 and the retinol step went away
        final updated = recommendationsJson(
          steps: [
            recommendedStepJson(
              'morning',
              1,
              'Cleanse',
              products: [productJson(11, 'Foaming Cleanser')],
            ),
            recommendedStepJson(
              'evening',
              5,
              'Acne Treatment',
              products: [
                productJson(51, 'Effaclar Duo+M'),
                productJson(52, 'Blemish Control Gel'),
              ],
            ),
          ],
        );
        h.backend
          ..on(
            'PUT /me/routine',
            FakeAnswer(
              422,
              errorBody(
                'unknown_step',
                'This step is not one of your recommendations.',
              ),
            ),
          )
          ..answers['GET /me/recommendations'] = [FakeAnswer(200, updated)];

        expect(await b.save(), isFalse);

        final s = stateOf(h);
        expect(s.message, RoutineBuilder.recommendationsUpdated);
        expect(s.busy, isFalse);
        expect(s.steps.length, 2);
        expect(s.draftOf(acne)!.productId, 52, reason: 'kept');
        expect(s.draftOf(retinol), isNull);
      },
    );

    test('a product no longer suitable (422): that step asks again', () async {
      final (h, b) = await builder();
      b.chooseProduct(acne, 52);
      final updated = recommendationsJson();
      ((updated['steps']! as List)[2] as Map)['products'] = [
        productJson(51, 'Effaclar Duo+M', topPick: true),
      ];
      h.backend
        ..on(
          'PUT /me/routine',
          FakeAnswer(422, errorBody('product_not_suitable', 'Not suitable.')),
        )
        ..answers['GET /me/recommendations'] = [FakeAnswer(200, updated)];

      expect(await b.save(), isFalse);

      expect(stateOf(h).draftOf(acne)!.productGone, isTrue);
      expect(stateOf(h).draftOf(acne)!.productId, isNull);
      expect(stateOf(h).canSave, isFalse);
    });

    test(
      'a server failure: its message and the request id; nothing lost',
      () async {
        final (h, b) = await builder();
        h.backend.on(
          'PUT /me/routine',
          FakeAnswer(
            500,
            errorBody('internal_error', 'Something went wrong on our side.'),
            {'x-request-id': 'abcd1234-5678'},
          ),
        );

        expect(await b.save(), isFalse);

        expect(stateOf(h).message, 'Something went wrong on our side.');
        expect(stateOf(h).requestId, 'abcd1234-5678');
        expect(stateOf(h).includedSteps.length, 4);
        expect(stateOf(h).result, isNull);
      },
    );

    test('a double tap saves once', () async {
      final (h, b) = await builder();
      h.backend.on(
        'PUT /me/routine',
        FakeAnswer(
          200,
          routineSavedJson(routineDayJson()),
          const {},
          const Duration(milliseconds: 50),
        ),
      );
      final first = b.save();
      final second = b.save();
      expect(await second, isFalse);
      expect(await first, isTrue);
      expect(h.backend.count('PUT /me/routine'), 1);
    });
  });

  group('own product sheet (live check)', () {
    test('the server warns while ticking; a late answer never wins', () async {
      final h = await signedIn();
      h.backend
        ..on('GET /ingredients', FakeAnswer(200, ingredientsJson))
        ..serve('POST /me/routine/own-product-check', (request) {
          final ids = (request.body as Map)['ingredient_ids'] as List;
          return FakeAnswer(
            200,
            {
              'warnings': [
                if (ids.contains(2))
                  {
                    'ingredient': 'fragrance',
                    'reason': 'allergy',
                    'message': 'You told us you are allergic to fragrance.',
                  },
              ],
            },
            const {},
            // the answer about fragrance is slow
            ids.contains(2) ? const Duration(milliseconds: 200) : Duration.zero,
          );
        });
      final sheet = h.read(ownProductSheetProvider.notifier);
      await sheet.start(const {});
      OwnProductSheetState sheetState() =>
          h.container.read(ownProductSheetProvider);

      // fragrance ticked (its answer takes 200 ms), then niacinamide ticked and fragrance
      // unticked before that answer arrives: the late answer must not show a warning
      final slow = sheet.toggle(2);
      await settle();
      final fast = sheet.toggle(3); // asks about {2, 3}: slow too
      await settle();
      await sheet.toggle(2); // now only {3}: answered at once
      expect(sheetState().warnings, isEmpty);
      await Future.wait([slow, fast]); // the two late answers arrive now
      await settle();

      expect(sheetState().ticked, {3});
      expect(
        sheetState().warnings,
        isEmpty,
        reason: 'late answers are ignored',
      );

      await sheet.toggle(2);
      expect(sheetState().warnings.single.message, contains('fragrance'));
    });

    test(
      'the check failed: no warning shown, the save will check again',
      () async {
        final h = await signedIn();
        h.backend
          ..on('GET /ingredients', FakeAnswer(200, ingredientsJson))
          ..on(
            'POST /me/routine/own-product-check',
            const FakeAnswer.unreachable(),
          );
        final sheet = h.read(ownProductSheetProvider.notifier);
        await sheet.start(const {});
        await sheet.toggle(2);
        expect(h.container.read(ownProductSheetProvider).checkFailed, isTrue);
        expect(h.container.read(ownProductSheetProvider).warnings, isEmpty);
      },
    );
  });
}
