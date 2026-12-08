import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/app.dart';
import 'package:skincare/core/auth/token_store.dart';
import 'package:skincare/core/providers.dart';
import 'package:skincare/core/push/push_messaging.dart';
import 'package:skincare/core/theme/app_images.dart';
import 'package:skincare/core/widgets/message_card.dart';
import 'package:skincare/features/auth/data/google_account_picker.dart';
import 'package:skincare/features/onboarding/screens/onboarding_screens.dart';

import '../../support/fake_backend.dart';
import '../../support/fake_google.dart';
import '../../support/fake_push.dart';
import 'onboarding_test.dart'
    show ingredient, ingredientsJson, quizJson, resultJson;

/// A signed-in user whose skin quiz is missing: the app opens on the quiz.
FakeBackend quizBackend({Map<String, Object?>? result}) => FakeBackend()
  ..on(
    'POST /auth/refresh',
    const FakeAnswer(200, {
      'access_token': 'a2',
      'refresh_token': 'r2',
      'token_type': 'bearer',
      'expires_in': 900,
    }),
  )
  ..on(
    'GET /me/profile',
    const FakeAnswer(200, {
      'id': 1,
      'skin': {'skin_quiz_up_to_date': false},
    }),
  )
  ..on('GET /skin-quiz', FakeAnswer(200, quizJson()))
  ..on('POST /me/skin-quiz', FakeAnswer(200, result ?? resultJson()))
  ..on('GET /ingredients', FakeAnswer(200, ingredientsJson))
  ..on(
    'GET /me/allergies',
    const FakeAnswer(200, {'ingredients': [], 'other_allergies_notes': null}),
  )
  ..on(
    'PUT /me/allergies',
    const FakeAnswer(200, {'ingredients': [], 'other_allergies_notes': null}),
  );

Future<void> openOnQuiz(WidgetTester tester, FakeBackend backend) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        tokenStoreProvider.overrideWithValue(MemoryTokenStore('r1')),
        httpAdapterProvider.overrideWithValue(backend),
        googleAccountPickerProvider.overrideWithValue(FakeGooglePicker()),
        pushMessagingProvider.overrideWithValue(FakePush()),
      ],
      child: const SkinCareApp(),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> tap(WidgetTester tester, String label) async {
  await tester.ensureVisible(find.text(label).last);
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

/// Answers the 3 test questions and sends them.
Future<void> answerQuiz(WidgetTester tester) async {
  await tap(tester, 'Shiny all over');
  await tap(tester, 'Next');
  await tap(tester, 'Often');
  await tap(tester, 'Next');
  await tap(tester, 'Sometimes burns');
  await tap(tester, 'See my result');
}

Map<String, Object?> resultWithoutAlerts({List<Object?> concerns = const []}) {
  final result = resultJson();
  final summary =
      Map<String, Object?>.of(result['summary']! as Map<String, Object?>)
        ..['changing_spot_warning'] = null
        ..['concerns'] = concerns;
  return {...result, 'summary': summary};
}

bool nextEnabled(WidgetTester tester) =>
    tester
        .widget<FilledButton>(find.widgetWithText(FilledButton, 'Next'))
        .onPressed !=
    null;

void main() {
  testWidgets('the whole first-time setup: quiz → result → allergies → app', (
    tester,
  ) async {
    final backend = quizBackend();
    await openOnQuiz(tester, backend);

    // 8: one question per screen, the server's words
    expect(find.text('Skin quiz'), findsOneWidget);
    expect(find.text('1 of 3'), findsOneWidget);
    expect(
      find.text('How does your skin feel an hour after washing?'),
      findsOneWidget,
    );
    expect(nextEnabled(tester), isFalse, reason: 'no answer yet');

    await tap(tester, 'Shiny all over');
    expect(nextEnabled(tester), isTrue);
    await tap(tester, 'Next');
    expect(find.text('2 of 3'), findsOneWidget);

    // back (button or Android's back) keeps the answer
    await tap(tester, 'Back');
    expect(find.text('1 of 3'), findsOneWidget);
    expect(nextEnabled(tester), isTrue);
    await tap(tester, 'Next');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('1 of 3'), findsOneWidget, reason: 'Android back');
    await tap(tester, 'Next');

    await tap(tester, 'Often');
    await tap(tester, 'Next');
    await tap(tester, 'Sometimes burns');
    await tap(tester, 'See my result');
    expect(backend.count('POST /me/skin-quiz'), 1);

    // 9: the result in the server's words; an alert hides the photo
    expect(find.byType(SkinResultScreen), findsOneWidget);
    expect(find.text('Oily'), findsOneWidget);
    expect(find.text('Type 3'), findsOneWidget);
    expect(find.text('Redness'), findsOneWidget);
    expect(find.text('Moderate'), findsOneWidget);
    expect(
      find.widgetWithText(
        MessageCard,
        'Please show this spot to a dermatologist.',
      ),
      findsOneWidget,
    );
    expect(find.image(const AssetImage(AppImages.serumSwatches)), findsNothing);

    await tap(tester, 'Continue');

    // 10: allergies, saved as the whole list
    expect(find.byType(AllergiesScreen), findsOneWidget);
    expect(find.text('Common allergens'), findsOneWidget);
    await tap(tester, 'fragrance');
    await tester.enterText(
      find.byKey(const ValueKey('allergy-notes')),
      'Nickel',
    );
    await tap(tester, 'Save');
    final put = backend.seen.lastWhere((r) => r.path == '/me/allergies');
    expect(put.body, {
      'ingredient_ids': [2],
      'other_allergies_notes': 'Nickel',
    });

    // 11: explained, no Android prompt here; then into the app
    expect(find.text('Your daily skin forecast'), findsOneWidget);
    await tap(tester, 'Continue');
    expect(find.byType(OnboardingReadyScreen), findsNothing);
    expect(find.text('Today'), findsWidgets);
  });

  testWidgets('a result without alerts shows the photo; no concern found', (
    tester,
  ) async {
    await openOnQuiz(tester, quizBackend(result: resultWithoutAlerts()));
    await answerQuiz(tester);

    expect(
      find.image(const AssetImage(AppImages.serumSwatches)),
      findsOneWidget,
    );
    expect(find.byType(MessageCard), findsNothing);
    expect(find.textContaining('no visible concern'), findsOneWidget);
  });

  testWidgets('a severe concern: the dermatologist alert, never "healthy"', (
    tester,
  ) async {
    final result = resultWithoutAlerts(
      concerns: [
        {'name': 'acne', 'display_name': 'Acne', 'severity': 'severe'},
      ],
    );
    (result['summary']! as Map<String, Object?>)['dermatologist_message'] =
        'Some of your concerns look severe. Please see a dermatologist.';
    await openOnQuiz(tester, quizBackend(result: result));
    await answerQuiz(tester);

    expect(
      find.widgetWithText(
        MessageCard,
        'Some of your concerns look severe. Please see a dermatologist.',
      ),
      findsOneWidget,
    );
    expect(find.text('Severe'), findsOneWidget);
    expect(find.image(const AssetImage(AppImages.serumSwatches)), findsNothing);
    expect(find.textContaining('healthy'), findsNothing);
  });

  testWidgets('the quiz could not load: "No connection", then Try again', (
    tester,
  ) async {
    final backend = quizBackend();
    backend.answers['GET /skin-quiz'] = [
      const FakeAnswer.unreachable(),
      FakeAnswer(200, quizJson()),
    ];
    await openOnQuiz(tester, backend);

    expect(find.text('No connection'), findsOneWidget);
    expect(find.text('Log out'), findsOneWidget, reason: 'a way out');

    await tap(tester, 'Try again');
    expect(find.text('1 of 3'), findsOneWidget);
  });

  testWidgets('a failed send: the message, the answers kept', (tester) async {
    final backend = quizBackend();
    backend.answers['POST /me/skin-quiz'] = [
      FakeAnswer(500, errorBody('internal_error', 'Something went wrong.')),
    ];
    await openOnQuiz(tester, backend);

    await answerQuiz(tester);

    expect(find.byType(SkinResultScreen), findsNothing);
    expect(find.text('Something went wrong.'), findsOneWidget);
    expect(find.text('3 of 3'), findsOneWidget);
  });

  testWidgets(
    'allergies: "Show all", and a ticked ingredient is never hidden',
    (tester) async {
      final many = [
        for (var i = 0; i < 9; i++) ingredient(10 + i, 'Active $i', 'active'),
      ];
      final backend = quizBackend()
        ..answers['GET /ingredients'] = [FakeAnswer(200, many)]
        ..answers['GET /me/allergies'] = [
          FakeAnswer(200, {
            'ingredients': [many[8]],
            'other_allergies_notes': 'Latex',
          }),
        ];
      await openOnQuiz(tester, backend);
      await answerQuiz(tester);
      await tap(tester, 'Continue');

      expect(find.text('Active 5'), findsOneWidget);
      expect(find.text('Active 6'), findsNothing);
      expect(find.text('Active 8'), findsOneWidget, reason: 'ticked before');
      expect(find.text('Latex'), findsOneWidget, reason: 'saved notes');
      expect(find.text('Common allergens'), findsNothing, reason: 'none sent');

      await tap(tester, 'Show all 9');
      expect(find.text('Active 6'), findsOneWidget);
      expect(find.text('Show all 9'), findsNothing);
    },
  );

  testWidgets(
    'screen readers hear "Question N of M", not the bar\'s percentage',
    (tester) async {
      final semantics = tester.ensureSemantics();
      await openOnQuiz(tester, quizBackend());

      expect(find.bySemanticsLabel('Question 1 of 3'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Quiz progress')), findsNothing);
      // the bar's value ("33%") is not read on its own
      final bar = tester.getSemantics(find.byType(LinearProgressIndicator));
      expect(bar.label, 'Question 1 of 3');
      expect(bar.value, isEmpty);

      await tap(tester, 'Shiny all over');
      await tap(tester, 'Next');
      expect(find.bySemanticsLabel('Question 2 of 3'), findsOneWidget);
      semantics.dispose();
    },
  );

  group('every onboarding screen fits a small phone (360 x 640)', () {
    testWidgets('quiz, result, allergies, forecast', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final result = resultWithoutAlerts(
        concerns: [
          {
            'name': 'redness',
            'display_name': 'Redness',
            'severity': 'moderate',
          },
          {
            'name': 'dark_spots',
            'display_name': 'Dark spots',
            'severity': 'mild',
          },
          {'name': 'oiliness', 'display_name': 'Oiliness', 'severity': 'mild'},
        ],
      );
      await openOnQuiz(tester, quizBackend(result: result));
      expect(tester.takeException(), isNull);

      await answerQuiz(tester);
      expect(find.byType(SkinResultScreen), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tap(tester, 'Continue');
      expect(tester.takeException(), isNull);

      await tap(tester, 'Save');
      expect(find.byType(OnboardingReadyScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
