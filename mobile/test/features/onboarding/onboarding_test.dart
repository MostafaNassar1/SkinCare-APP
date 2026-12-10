import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/core/auth/profile_gate.dart';
import 'package:skincare/core/auth/session_manager.dart';
import 'package:skincare/core/care_signal.dart';
import 'package:skincare/core/network/api_exception.dart';
import 'package:skincare/core/router/app_router.dart';
import 'package:skincare/features/onboarding/controllers/onboarding_controllers.dart';
import 'package:skincare/features/onboarding/data/onboarding_repository.dart';

import '../../support/fake_backend.dart';
import '../auth/auth_test_support.dart';

/// A short quiz in the server's format (the real one has 11 questions).
Map<String, Object?> quizJson({bool withSun = true}) => {
  'version': 3,
  'questions': [
    {
      'id': 'after_washing',
      'text': 'How does your skin feel an hour after washing?',
      'options': [
        {'id': 'tight', 'label': 'Tight'},
        {'id': 'all_shiny', 'label': 'Shiny all over'},
      ],
    },
    {
      'id': 'redness',
      'text': 'How often is your face red?',
      'options': [
        {'id': 'rarely', 'label': 'Rarely'},
        {'id': 'often', 'label': 'Often'},
      ],
    },
    if (withSun)
      {
        'id': 'sun',
        'text': 'What happens in the sun?',
        'options': [
          {'id': 'type_1', 'label': 'Always burns'},
          {'id': 'type_3', 'label': 'Sometimes burns'},
        ],
      },
    if (!withSun)
      {
        'id': 'severe_acne',
        'text': 'Painful, deep spots?',
        'options': [
          {'id': 'no', 'label': 'No'},
          {'id': 'yes', 'label': 'Yes'},
        ],
      },
  ],
};

Map<String, Object?> resultJson() => {
  'skin_type': 'oily',
  'fitzpatrick_scale': 3,
  'is_pregnant_or_breastfeeding': false,
  'redness': 'moderate',
  'dark_spots': null,
  'severe_acne': false,
  'changing_spot': false,
  'completed_at': '2026-12-04T10:00:00Z',
  'oil_score': 5,
  'dry_score': 0,
  'summary': {
    'skin_type_label': 'Oily',
    'skin_type_description': 'Your skin makes more oil than average.',
    'skin_tone_label': 'Type 3',
    'skin_tone_description': 'Type 3 of 6 on the Fitzpatrick scale.',
    'concerns': [
      {'name': 'redness', 'display_name': 'Redness', 'severity': 'moderate'},
      {'name': 'oiliness', 'display_name': 'Oiliness', 'severity': 'mild'},
    ],
    'dermatologist_message': null,
    'changing_spot_warning': 'Please show this spot to a dermatologist.',
  },
};

Map<String, Object?> ingredient(int id, String name, String kind) => {
  'id': id,
  'name': name,
  'description': null,
  'avoid_during_pregnancy': false,
  'kind': kind,
};

final ingredientsJson = [
  ingredient(1, 'Retinol', 'active'),
  ingredient(2, 'fragrance', 'allergen'),
  ingredient(3, 'Niacinamide', 'active'),
  ingredient(4, 'Lanolin', 'allergen'),
];

/// Lets the fake backend answer (its answers go through Dio's timers): at most ~1 s.
Future<void> settle([bool Function()? done]) async {
  for (var i = 0; i < 100; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
    if (done == null ? i >= 4 : done()) return;
  }
}

Future<AuthHarness> signedIn() async {
  final h = AuthHarness();
  h.backend.on(
    'GET /me/profile',
    const FakeAnswer(200, {
      'id': 7,
      'skin': {'skin_quiz_up_to_date': false},
    }),
  );
  await h.session.signIn(
    const TokenPair(accessToken: 'a', refreshToken: 'r', expiresIn: 900),
  );
  return h;
}

void main() {
  group('repository', () {
    test('the quiz: questions and answers as the server words them', () async {
      final h = await signedIn();
      h.backend.on('GET /skin-quiz', FakeAnswer(200, quizJson()));

      final quiz = await h.read(onboardingRepositoryProvider).quiz();

      expect(quiz.version, 3);
      expect(quiz.questions.map((q) => q.id), [
        'after_washing',
        'redness',
        'sun',
      ]);
      expect(quiz.questions[1].text, 'How often is your face red?');
      expect(quiz.questions[1].options.last.label, 'Often');
    });

    test('sending the answers returns the result in words', () async {
      final h = await signedIn();
      h.backend.on('POST /me/skin-quiz', FakeAnswer(200, resultJson()));

      final result = await h.read(onboardingRepositoryProvider).submitQuiz({
        'after_washing': 'all_shiny',
        'redness': 'often',
      });

      expect(h.lastBody('POST /me/skin-quiz'), {
        'answers': {'after_washing': 'all_shiny', 'redness': 'often'},
      });
      expect(result.skinTypeLabel, 'Oily');
      expect(result.skinToneLabel, 'Type 3');
      expect(result.concerns.map((c) => '${c.displayName} ${c.severity}'), [
        'Redness moderate',
        'Oiliness mild',
      ]);
      expect(result.dermatologistMessage, isNull);
      expect(result.changingSpotWarning, contains('dermatologist'));
    });

    test('an answer in an unexpected shape is one clear error', () async {
      final h = await signedIn();
      h.backend.on('POST /me/skin-quiz', const FakeAnswer(200, {'oops': 1}));

      await expectLater(
        h.read(onboardingRepositoryProvider).submitQuiz({}),
        throwsA(
          isA<ApiException>().having(
            (e) => e.code,
            'code',
            ApiException.unexpectedResponse,
          ),
        ),
      );
    });

    test('allergies: read, and saved as the whole list', () async {
      final h = await signedIn();
      h.backend
        ..on('GET /ingredients', FakeAnswer(200, ingredientsJson))
        ..on(
          'PUT /me/allergies',
          FakeAnswer(200, {
            'ingredients': [ingredientsJson[1], ingredientsJson[0]],
            'other_allergies_notes': 'Nickel',
          }),
        );
      final repository = h.read(onboardingRepositoryProvider);

      final ingredients = await repository.ingredients();
      final saved = await repository.saveAllergies({2, 1}, 'Nickel');

      expect(ingredients.where((i) => i.isAllergen).map((i) => i.id), [2, 4]);
      expect(h.lastBody('PUT /me/allergies'), {
        'ingredient_ids': [1, 2],
        'other_allergies_notes': 'Nickel',
      });
      expect(saved.ingredientIds, {1, 2});
      expect(saved.notes, 'Nickel');
    });
  });

  group('skin quiz', () {
    late AuthHarness h;
    setUp(() async => h = await signedIn());

    SkinQuizController quiz() => h.read(skinQuizControllerProvider.notifier);
    QuizState state() => h.container.read(skinQuizControllerProvider);

    Future<void> answerAll() async {
      quiz().choose('all_shiny');
      quiz().next();
      quiz().choose('often');
      quiz().next();
      quiz().choose('type_3');
    }

    test('one question at a time; back keeps the answers', () async {
      h.backend.on('GET /skin-quiz', FakeAnswer(200, quizJson()));
      expect(h.read(skinQuizControllerProvider).loading, isTrue);
      await settle(() => !state().loading);

      expect(state().question!.id, 'after_washing');
      expect(quiz().next(), isFalse, reason: 'not answered yet');

      quiz().choose('tight');
      expect(quiz().next(), isTrue);
      expect(state().question!.id, 'redness');
      expect(quiz().back(), isTrue);
      expect(state().chosen, 'tight');
      expect(quiz().back(), isFalse, reason: 'first question');

      quiz().choose('not-an-option');
      expect(state().chosen, 'tight');
    });

    test('every answer is sent at the end; the result is kept', () async {
      h.backend
        ..on('GET /skin-quiz', FakeAnswer(200, quizJson()))
        ..on('POST /me/skin-quiz', FakeAnswer(200, resultJson()));
      h.read(skinQuizControllerProvider);
      await settle(() => !state().loading);

      quiz().choose('all_shiny');
      quiz().next();
      quiz().choose('often');
      quiz().next();
      expect(state().isLast, isTrue);
      expect(await quiz().submit(), isFalse, reason: 'last one unanswered');
      expect(h.backend.count('POST /me/skin-quiz'), 0);
      expect(h.container.read(careChangedSignalProvider), 0);

      quiz().choose('type_3');
      expect(quiz().next(), isFalse, reason: 'no question after the last');
      expect(await quiz().submit(), isTrue);
      // new answers can bring a referral or pause unsafe products: Today reads again
      expect(h.container.read(careChangedSignalProvider), 1);

      expect(h.lastBody('POST /me/skin-quiz'), {
        'answers': {
          'after_washing': 'all_shiny',
          'redness': 'often',
          'sun': 'type_3',
        },
      });
      expect(state().result!.skinTypeLabel, 'Oily');
    });

    test('loading failed: the error, then "Try again" works', () async {
      h.backend
        ..on('GET /skin-quiz', const FakeAnswer.unreachable())
        ..on('GET /skin-quiz', FakeAnswer(200, quizJson()));
      h.read(skinQuizControllerProvider);
      await settle(() => !state().loading);

      expect(state().loadError!.isConnectionProblem, isTrue);

      await quiz().load();
      expect(state().loadError, isNull);
      expect(state().question!.id, 'after_washing');
    });

    test(
      'questions changed on the server: keep what fits, ask what is new',
      () async {
        h.backend
          ..on('GET /skin-quiz', FakeAnswer(200, quizJson()))
          ..on('GET /skin-quiz', FakeAnswer(200, quizJson(withSun: false)))
          ..on(
            'POST /me/skin-quiz',
            FakeAnswer(
              422,
              errorBody('validation_error', 'Invalid answers.', [
                {'field': 'answers', 'message': 'Missing: severe_acne'},
              ]),
            ),
          );
        h.read(skinQuizControllerProvider);
        await settle(() => !state().loading);
        await answerAll();

        expect(await quiz().submit(), isFalse);

        expect(state().message, SkinQuizController.questionsUpdated);
        expect(state().answers, {
          'after_washing': 'all_shiny',
          'redness': 'often',
        });
        expect(state().question!.id, 'severe_acne');
        expect(state().busy, isFalse);
        expect(state().result, isNull);
      },
    );

    test(
      'a server failure: its message and request id; a double tap sends once',
      () async {
        h.backend
          ..on('GET /skin-quiz', FakeAnswer(200, quizJson()))
          ..on(
            'POST /me/skin-quiz',
            FakeAnswer(
              500,
              errorBody('internal_error', 'Something went wrong.'),
              const {'x-request-id': 'abcdef12-3456'},
              const Duration(milliseconds: 20),
            ),
          );
        h.read(skinQuizControllerProvider);
        await settle(() => !state().loading);
        await answerAll();

        final sent = await Future.wait([quiz().submit(), quiz().submit()]);

        expect(sent, [false, false]);
        expect(h.backend.count('POST /me/skin-quiz'), 1);
        expect(state().message, 'Something went wrong.');
        expect(state().requestId, 'abcdef12-3456');
        expect(state().busy, isFalse);

        quiz().choose('type_1');
        expect(state().message, isNull, reason: 'cleared by a new answer');
      },
    );
  });

  group('allergies', () {
    late AuthHarness h;
    setUp(() async => h = await signedIn());

    AllergiesController allergies() =>
        h.read(allergiesControllerProvider.notifier);
    AllergiesState state() => h.container.read(allergiesControllerProvider);

    void serveLists({Object? saved}) => h.backend
      ..on('GET /ingredients', FakeAnswer(200, ingredientsJson))
      ..on(
        'GET /me/allergies',
        FakeAnswer(
          200,
          saved ?? {'ingredients': const [], 'other_allergies_notes': null},
        ),
      );

    test('two groups by name; what was declared before is ticked', () async {
      serveLists(
        saved: {
          'ingredients': [ingredientsJson[3]],
          'other_allergies_notes': 'Nickel',
        },
      );
      h.read(allergiesControllerProvider);
      await settle(() => !state().loading);

      expect(state().allergens.map((i) => i.name), ['fragrance', 'Lanolin']);
      expect(state().actives.map((i) => i.name), ['Niacinamide', 'Retinol']);
      expect(state().selected, {4});
      expect(state().notes, 'Nickel');
    });

    test('ticks and notes are saved at once; empty notes = none', () async {
      serveLists();
      h.backend.on(
        'PUT /me/allergies',
        const FakeAnswer(200, {
          'ingredients': [],
          'other_allergies_notes': null,
        }),
      );
      h.read(allergiesControllerProvider);
      await settle(() => !state().loading);

      allergies()
        ..toggle(2)
        ..toggle(1)
        ..toggle(1)
        ..setNotes('   ');
      expect(await allergies().save(), isTrue);

      expect(h.lastBody('PUT /me/allergies'), {
        'ingredient_ids': [2],
        'other_allergies_notes': null,
      });
      // a new allergy pauses the products containing it: Today reads again
      expect(h.container.read(careChangedSignalProvider), 1);
    });

    test('nothing ticked is a valid answer (saved as an empty list)', () async {
      serveLists();
      h.backend.on(
        'PUT /me/allergies',
        const FakeAnswer(200, {
          'ingredients': [],
          'other_allergies_notes': null,
        }),
      );
      h.read(allergiesControllerProvider);
      await settle(() => !state().loading);

      expect(await allergies().save(), isTrue);
      expect(h.lastBody('PUT /me/allergies')['ingredient_ids'], isEmpty);
    });

    test('notes over the server limit: a message, nothing sent', () async {
      serveLists();
      h.read(allergiesControllerProvider);
      await settle(() => !state().loading);

      allergies().setNotes('x' * (allergyNotesMaxLength + 1));

      expect(await allergies().save(), isFalse);
      expect(state().message, AllergiesController.notesTooLong);
      expect(h.container.read(careChangedSignalProvider), 0);
      expect(h.backend.count('PUT /me/allergies'), 0);
    });

    test('loading failed: the error, then "Try again" works', () async {
      h.backend
        ..on('GET /ingredients', const FakeAnswer.unreachable())
        ..on('GET /ingredients', FakeAnswer(200, ingredientsJson))
        ..on(
          'GET /me/allergies',
          const FakeAnswer(200, {
            'ingredients': [],
            'other_allergies_notes': null,
          }),
        );
      h.read(allergiesControllerProvider);
      await settle(() => !state().loading);
      expect(state().loadError!.isConnectionProblem, isTrue);

      await allergies().load();

      expect(state().loadError, isNull);
      expect(state().ingredients, hasLength(4));
    });
  });

  test('the end of onboarding opens the app', () async {
    final h = await signedIn();
    final gate = h.read(profileGateProvider);
    await settle(() => gate.state != GateState.loading);
    expect(gate.state, GateState.needsQuiz);

    h.read(onboardingFinisherProvider).finish();

    expect(gate.state, GateState.ready);
  });
}
