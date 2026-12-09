import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/providers.dart';
import '../../routine/data/routine_repository.dart';

/// The safety alerts (screens 39-41): the dermatologist referral and the steps paused because
/// their product became unsafe. Every sentence comes from the server.

/// Why a dermatologist is recommended: a concern that became severe, or a changing spot.
class ReferralReason {
  const ReferralReason({required this.code, required this.message});

  factory ReferralReason.fromJson(Json json) => ReferralReason(
    code: json['code'] as String,
    message: json['message'] as String,
  );

  /// A concern name (e.g. "acne") or "changing_spot".
  final String code;
  final String message;
}

/// A treatment step paused for the referral.
class PausedStep {
  const PausedStep({
    required this.id,
    required this.timeOfDay,
    required this.title,
  });

  factory PausedStep.fromJson(Json json) => PausedStep(
    id: (json['id'] as num).toInt(),
    timeOfDay: json['time_of_day'] as String,
    title: json['title'] as String,
  );

  final int id;
  final String timeOfDay;
  final String title;
}

/// GET/PUT /me/referral.
class Referral {
  const Referral({
    required this.reasons,
    required this.choice,
    required this.needsChoice,
    required this.pausedSteps,
    required this.message,
  });

  factory Referral.fromJson(Json json) => Referral(
    reasons: [
      for (final reason in json['reasons'] as List)
        ReferralReason.fromJson(reason as Json),
    ],
    choice: json['choice'] as String?,
    needsChoice: json['needs_choice'] as bool,
    pausedSteps: [
      for (final step in json['paused_steps'] as List)
        PausedStep.fromJson(step as Json),
    ],
    message: json['message'] as String?,
  );

  static const pause = 'pause';
  static const continueTreatment = 'continue';

  /// Empty = no referral now (the steps may still be paused: [message] says so).
  final List<ReferralReason> reasons;

  /// pause / continue; null = not answered yet (the steps are paused meanwhile).
  final String? choice;

  /// Ask the user now (screen 39 with its two buttons).
  final bool needsChoice;
  final List<PausedStep> pausedSteps;

  /// What to tell the user; null = nothing to show.
  final String? message;

  /// Something to show on Today: the question, or what was chosen (with "Change my answer").
  bool get hasNews => message != null;
}

/// Why a step's product is not safe any more.
class SafetyProblem {
  const SafetyProblem({
    required this.reason,
    required this.ingredient,
    required this.message,
  });

  factory SafetyProblem.fromJson(Json json) => SafetyProblem(
    reason: json['reason'] as String,
    ingredient: json['ingredient'] as String,
    message: json['message'] as String,
  );

  /// pregnancy / allergy.
  final String reason;
  final String ingredient;

  /// e.g. "Contains Retinol, which is not advised during pregnancy or breastfeeding."
  final String message;
}

/// A step paused because its product became unsafe (screen 40).
class UnsafeStep {
  const UnsafeStep({
    required this.id,
    required this.mappingId,
    required this.timeOfDay,
    required this.title,
    required this.productName,
    required this.imageUrl,
    required this.problems,
    required this.canChooseAnother,
    required this.note,
  });

  factory UnsafeStep.fromJson(Json json) => UnsafeStep(
    id: (json['id'] as num).toInt(),
    mappingId: (json['mapping_id'] as num?)?.toInt(),
    timeOfDay: json['time_of_day'] as String,
    title: json['title'] as String,
    productName: json['product_name'] as String?,
    imageUrl: json['image_url'] as String?,
    problems: [
      for (final problem in json['problems'] as List)
        SafetyProblem.fromJson(problem as Json),
    ],
    canChooseAnother: json['can_choose_another'] as bool,
    note: json['note'] as String?,
  );

  final int id;

  /// The recommendation step it was saved from; null when its rule is gone (the step then
  /// leaves the routine at the next save).
  final int? mappingId;
  final String timeOfDay;
  final String title;
  final String? productName;
  final String? imageUrl;
  final List<SafetyProblem> problems;

  /// False when the recommendations offer no safe product for this step any more (e.g. every
  /// anti-aging product is a retinoid during pregnancy): the step can only be removed.
  final bool canChooseAnother;

  /// The server's reason why there is nothing else to choose (null when [canChooseAnother]).
  final String? note;

  /// The step's recommendation (also what "Remove" leaves out); null when its rule is gone.
  StepKey? get key =>
      mappingId == null ? null : (timeOfDay: timeOfDay, mappingId: mappingId!);
}

/// GET /me/routine/paused.
class PausedForSafety {
  const PausedForSafety({required this.steps, required this.message});

  factory PausedForSafety.fromJson(Json json) => PausedForSafety(
    steps: [
      for (final step in json['steps'] as List)
        UnsafeStep.fromJson(step as Json),
    ],
    message: json['message'] as String?,
  );

  static const none = PausedForSafety(steps: [], message: null);

  final List<UnsafeStep> steps;

  /// e.g. "These steps are paused because their product is not safe for you..."
  final String? message;

  bool get any => steps.isNotEmpty;
}

class SafetyRepository {
  const SafetyRepository(this._api);

  final ApiClient _api;

  Future<Referral> referral() async => _parse(
    '/me/referral',
    await _api.getMap('/me/referral'),
    Referral.fromJson,
  );

  /// Pause (recommended) or continue; the answer is the referral as it is now. 409 `no_referral`
  /// when there is nothing to choose about any more.
  Future<Referral> chooseReferral(String choice) async => _parse(
    '/me/referral',
    await _api.put('/me/referral', body: {'choice': choice}),
    Referral.fromJson,
  );

  Future<PausedForSafety> pausedForSafety() async => _parse(
    '/me/routine/paused',
    await _api.getMap('/me/routine/paused'),
    PausedForSafety.fromJson,
  );

  /// A 200 answer that is not what the server promises: one clear error, never a crash.
  static T _parse<T>(String path, Json? json, T Function(Json) read) {
    try {
      return read(json!);
    } on TypeError {
      throw ApiException(
        code: ApiException.unexpectedResponse,
        message: 'Something went wrong. Please try again.',
        details: {'path': path},
      );
    }
  }
}

final safetyRepositoryProvider = Provider<SafetyRepository>(
  (ref) => SafetyRepository(ref.watch(apiClientProvider)),
);
