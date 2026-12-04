import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/providers.dart';

/// The skin quiz, its result and the allergy list: what the first-time setup (onboarding) reads
/// and saves. Every text (questions, answers, skin type, concerns, messages) comes from the
/// server; the app hard-codes none of them.

class QuizOption {
  const QuizOption({required this.id, required this.label});

  factory QuizOption.fromJson(Json json) =>
      QuizOption(id: json['id'] as String, label: json['label'] as String);

  final String id;
  final String label;
}

class QuizQuestion {
  const QuizQuestion({
    required this.id,
    required this.text,
    required this.options,
  });

  factory QuizQuestion.fromJson(Json json) => QuizQuestion(
    id: json['id'] as String,
    text: json['text'] as String,
    options: [
      for (final option in json['options'] as List)
        QuizOption.fromJson(option as Json),
    ],
  );

  final String id;
  final String text;
  final List<QuizOption> options;

  bool hasOption(String optionId) => options.any((o) => o.id == optionId);
}

class SkinQuiz {
  const SkinQuiz({required this.version, required this.questions});

  factory SkinQuiz.fromJson(Json json) => SkinQuiz(
    version: (json['version'] as num).toInt(),
    questions: [
      for (final question in json['questions'] as List)
        QuizQuestion.fromJson(question as Json),
    ],
  );

  final int version;
  final List<QuizQuestion> questions;
}

/// A visible concern the quiz found, e.g. Redness, moderate.
class FoundConcern {
  const FoundConcern({
    required this.name,
    required this.displayName,
    required this.severity,
  });

  factory FoundConcern.fromJson(Json json) => FoundConcern(
    name: json['name'] as String,
    displayName: json['display_name'] as String,
    severity: json['severity'] as String,
  );

  final String name;
  final String displayName;

  /// mild / moderate / severe (shown by LevelTag; an unknown level is shown as its word).
  final String severity;
}

/// "Your skin profile": the saved quiz result in the server's words.
class SkinResult {
  const SkinResult({
    required this.skinTypeLabel,
    required this.skinTypeDescription,
    required this.skinToneLabel,
    required this.skinToneDescription,
    required this.concerns,
    required this.dermatologistMessage,
    required this.changingSpotWarning,
  });

  factory SkinResult.fromJson(Json json) {
    final summary = json['summary'] as Json;
    return SkinResult(
      skinTypeLabel: summary['skin_type_label'] as String,
      skinTypeDescription: summary['skin_type_description'] as String,
      skinToneLabel: summary['skin_tone_label'] as String,
      skinToneDescription: summary['skin_tone_description'] as String,
      concerns: [
        for (final concern in summary['concerns'] as List)
          FoundConcern.fromJson(concern as Json),
      ],
      dermatologistMessage: summary['dermatologist_message'] as String?,
      changingSpotWarning: summary['changing_spot_warning'] as String?,
    );
  }

  final String skinTypeLabel;
  final String skinTypeDescription;
  final String skinToneLabel;
  final String skinToneDescription;

  /// Most severe first.
  final List<FoundConcern> concerns;

  /// A severe concern: see a dermatologist (alert style).
  final String? dermatologistMessage;

  /// A changing spot was reported: shown FIRST (alert style).
  final String? changingSpotWarning;
}

/// An ingredient the user can be allergic to.
class Ingredient {
  const Ingredient({
    required this.id,
    required this.name,
    required this.description,
    required this.isAllergen,
  });

  factory Ingredient.fromJson(Json json) => Ingredient(
    id: (json['id'] as num).toInt(),
    name: json['name'] as String,
    description: json['description'] as String?,
    isAllergen: json['kind'] == 'allergen',
  );

  final int id;
  final String name;
  final String? description;

  /// A common cause of product allergies (e.g. Fragrance); otherwise a skincare active
  /// (e.g. Retinol). Shown as two groups.
  final bool isAllergen;
}

class Allergies {
  const Allergies({required this.ingredientIds, required this.notes});

  factory Allergies.fromJson(Json json) => Allergies(
    ingredientIds: {
      for (final ingredient in json['ingredients'] as List)
        ((ingredient as Json)['id'] as num).toInt(),
    },
    notes: json['other_allergies_notes'] as String?,
  );

  final Set<int> ingredientIds;

  /// Allergies to things that are not in the list (free text, kept for the user).
  final String? notes;
}

class OnboardingRepository {
  OnboardingRepository(this._api);

  final ApiClient _api;

  /// The current questions (GET /skin-quiz).
  Future<SkinQuiz> quiz() async =>
      _parse('/skin-quiz', await _api.getMap('/skin-quiz'), SkinQuiz.fromJson);

  /// Saves the answers {question id: option id}; retaking replaces the previous answers.
  Future<SkinResult> submitQuiz(Map<String, String> answers) async => _parse(
    '/me/skin-quiz',
    await _api.post('/me/skin-quiz', body: {'answers': answers}),
    SkinResult.fromJson,
  );

  /// Every ingredient (GET /ingredients, public).
  Future<List<Ingredient>> ingredients() async {
    final list = await _api.getList('/ingredients');
    try {
      return [for (final item in list) Ingredient.fromJson(item as Json)];
    } on TypeError {
      throw _unexpected('/ingredients');
    }
  }

  Future<Allergies> allergies() async => _parse(
    '/me/allergies',
    await _api.getMap('/me/allergies'),
    Allergies.fromJson,
  );

  /// Replaces the whole allergy list (the screen is saved at once, never half).
  Future<Allergies> saveAllergies(Set<int> ingredientIds, String? notes) async =>
      _parse(
        '/me/allergies',
        await _api.put(
          '/me/allergies',
          body: {
            'ingredient_ids': ingredientIds.toList()..sort(),
            'other_allergies_notes': notes,
          },
        ),
        Allergies.fromJson,
      );

  /// A 200 answer that is not what the server promises: one clear error, never a crash.
  static T _parse<T>(String path, Json? json, T Function(Json) read) {
    try {
      return read(json!);
    } on TypeError {
      throw _unexpected(path);
    }
  }

  static ApiException _unexpected(String path) => ApiException(
    code: ApiException.unexpectedResponse,
    message: 'Something went wrong. Please try again.',
    details: {'path': path},
  );
}

final onboardingRepositoryProvider = Provider<OnboardingRepository>(
  (ref) => OnboardingRepository(ref.watch(apiClientProvider)),
);
