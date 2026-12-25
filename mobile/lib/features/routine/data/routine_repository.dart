import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/providers.dart';

/// The recommendations (GET /me/recommendations), the saved routine (GET /me/routine) and saving
/// it (PUT /me/routine). Every text (concerns, steps, products, messages) comes from the server;
/// which product is safe for the user is decided there too, never in the app.

/// Every weekday the server knows, in order (the 7-bit mask of the backend, Monday first).
const weekdays = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];

List<String> _strings(Object? list) => [
  for (final item in list! as List) item as String,
];

/// A visible concern and what the routine does for it (screen 19).
class Concern {
  const Concern({
    required this.name,
    required this.displayName,
    required this.severity,
    required this.sources,
    required this.about,
    required this.routineFocus,
    required this.expect,
    required this.advice,
  });

  factory Concern.fromJson(Json json) => Concern(
    name: json['name'] as String,
    displayName: json['display_name'] as String,
    severity: json['severity'] as String,
    sources: _strings(json['sources']),
    about: json['about'] as String?,
    routineFocus: json['routine_focus'] as String,
    expect: json['expect'] as String?,
    advice: json['advice'] as String?,
  );

  final String name;
  final String displayName;

  /// mild / moderate / severe (shown by LevelTag).
  final String severity;

  /// Who reported it: "photo" (the latest scan), "quiz", or both.
  final List<String> sources;
  final String? about;
  final String routineFocus;
  final String? expect;
  final String? advice;
}

/// A real product as the app shows it. Never a shop: only "Available in pharmacies".
class Product {
  const Product({
    required this.id,
    required this.brand,
    required this.name,
    required this.imageUrl,
    required this.directions,
    required this.whereToBuy,
    this.keyIngredients = const [],
    this.topPick = false,
  });

  factory Product.fromJson(Json json) => Product(
    id: (json['id'] as num).toInt(),
    brand: json['brand'] as String,
    name: json['name'] as String,
    imageUrl: json['image_url'] as String?,
    directions: json['directions'] as String,
    whereToBuy: (json['where_to_buy'] as Json)['label'] as String,
    keyIngredients: json['key_ingredients'] == null
        ? const []
        : _strings(json['key_ingredients']),
    topPick: json['top_pick'] as bool? ?? false,
  );

  final int id;
  final String brand;
  final String name;

  /// Our own copy of the brand's picture; null until it is uploaded.
  final String? imageUrl;
  final String directions;

  /// "Available in pharmacies".
  final String whereToBuy;

  /// e.g. "Niacinamide 15%" (recommendations only).
  final List<String> keyIngredients;

  /// The first safe product of its step.
  final bool topPick;
}

/// The key of a step: the server knows a step by its time of day + mapping id.
typedef StepKey = ({String timeOfDay, int mappingId});

/// One step of the recommended routine, with every product that is safe for the user, best first.
class RecommendedStep {
  const RecommendedStep({
    required this.timeOfDay,
    required this.mappingId,
    required this.category,
    required this.title,
    required this.productType,
    required this.description,
    required this.days,
    required this.concerns,
    required this.products,
  });

  factory RecommendedStep.fromJson(Json json) => RecommendedStep(
    timeOfDay: json['time_of_day'] as String,
    mappingId: (json['mapping_id'] as num).toInt(),
    category: json['step_category'] as String,
    title: json['title'] as String,
    productType: json['product_type'] as String,
    description: json['description'] as String?,
    days: _strings(json['days']),
    concerns: _strings(json['concerns']),
    products: [
      for (final product in json['products'] as List)
        Product.fromJson(product as Json),
    ],
  );

  /// morning / evening.
  final String timeOfDay;
  final int mappingId;

  /// cleanse / treat / moisturize / protect...
  final String category;
  final String title;
  final String productType;
  final String? description;

  /// Recommended weekdays, e.g. ["mon", "wed", "fri"].
  final List<String> days;

  /// The concerns it serves; empty = a base step for everyone.
  final List<String> concerns;
  final List<Product> products;

  StepKey get key => (timeOfDay: timeOfDay, mappingId: mappingId);

  Product? productById(int id) {
    for (final product in products) {
      if (product.id == id) return product;
    }
    return null;
  }
}

/// A step left out of the recommendations, with the reason in the server's words.
class SkippedStep {
  const SkippedStep({
    required this.timeOfDay,
    required this.title,
    required this.reason,
    required this.message,
  });

  factory SkippedStep.fromJson(Json json) => SkippedStep(
    timeOfDay: json['time_of_day'] as String,
    title: json['title'] as String,
    reason: json['reason'] as String,
    message: json['message'] as String,
  );

  final String timeOfDay;
  final String title;

  /// pregnancy / allergy / sensitive_skin / no_safe_product.
  final String reason;
  final String message;
}

class Recommendations {
  const Recommendations({
    required this.concerns,
    required this.steps,
    required this.skipped,
    required this.seeDermatologist,
    required this.changingSpotWarning,
    required this.disclaimer,
  });

  factory Recommendations.fromJson(Json json) => Recommendations(
    concerns: [
      for (final concern in json['concerns'] as List)
        Concern.fromJson(concern as Json),
    ],
    steps: [
      for (final step in json['steps'] as List)
        RecommendedStep.fromJson(step as Json),
    ],
    skipped: [
      for (final step in json['skipped'] as List)
        SkippedStep.fromJson(step as Json),
    ],
    seeDermatologist: _strings(json['see_dermatologist']),
    changingSpotWarning: json['changing_spot_warning'] as String?,
    disclaimer: json['disclaimer'] as String,
  );

  final List<Concern> concerns;
  final List<RecommendedStep> steps;
  final List<SkippedStep> skipped;

  /// Severe concerns (names): show the dermatologist referral.
  final List<String> seeDermatologist;

  /// A changing spot was reported: shown FIRST (alert style).
  final String? changingSpotWarning;
  final String disclaimer;

  RecommendedStep? stepByKey(StepKey key) {
    for (final step in steps) {
      if (step.key == key) return step;
    }
    return null;
  }
}

/// An ingredient by id and name (a step's active, or one ticked for an own product).
class IngredientRef {
  const IngredientRef({required this.id, required this.name});

  factory IngredientRef.fromJson(Json json) => IngredientRef(
    id: (json['id'] as num).toInt(),
    name: json['name'] as String,
  );

  final int id;
  final String name;
}

/// A step of the saved routine as it applies on one day.
class RoutineStep {
  const RoutineStep({
    required this.id,
    required this.mappingId,
    required this.timeOfDay,
    required this.stepOrder,
    required this.category,
    required this.title,
    required this.description,
    required this.productType,
    required this.days,
    required this.scheduled,
    required this.product,
    required this.ownProductName,
    required this.ownProductIngredients,
    required this.needsProduct,
    required this.paused,
    required this.pauseReason,
    required this.done,
  });

  factory RoutineStep.fromJson(Json json) => RoutineStep(
    id: (json['id'] as num).toInt(),
    mappingId: (json['mapping_id'] as num?)?.toInt(),
    timeOfDay: json['time_of_day'] as String,
    stepOrder: (json['step_order'] as num).toInt(),
    category: json['step_category'] as String,
    title: json['title'] as String,
    description: json['description'] as String?,
    productType: json['product_type'] as String,
    days: _strings(json['days']),
    scheduled: json['scheduled'] as bool,
    product: json['product'] == null
        ? null
        : Product.fromJson(json['product'] as Json),
    ownProductName: json['own_product_name'] as String?,
    ownProductIngredients: [
      for (final ingredient in json['own_product_ingredients'] as List)
        IngredientRef.fromJson(ingredient as Json),
    ],
    needsProduct: json['needs_product'] as bool,
    paused: json['paused'] as bool,
    pauseReason: json['pause_reason'] as String?,
    done: json['done'] as bool,
  );

  final int id;

  /// The recommendation it was saved from (null: its rule no longer exists).
  final int? mappingId;
  final String timeOfDay;
  final int stepOrder;
  final String category;
  final String title;
  final String? description;
  final String productType;
  final List<String> days;

  /// Part of this day (e.g. retinol only on its nights; not while waiting for the product).
  final bool scheduled;

  /// The catalogue product chosen, or null for an own product.
  final Product? product;
  final String? ownProductName;

  /// What the user ticked their own product contains (sent back unchanged when editing).
  final List<IngredientRef> ownProductIngredients;

  /// "I don't have it yet": not counted until "I have it now".
  final bool needsProduct;
  final bool paused;

  /// referral / safety (null when not paused).
  final String? pauseReason;
  final bool done;

  StepKey? get key =>
      mappingId == null ? null : (timeOfDay: timeOfDay, mappingId: mappingId!);
}

/// The saved routine on one day (today by default).
class RoutineDay {
  const RoutineDay({
    required this.date,
    required this.isToday,
    required this.canLog,
    required this.routineId,
    required this.morning,
    required this.evening,
    required this.scheduledCount,
    required this.doneCount,
    required this.complete,
  });

  factory RoutineDay.fromJson(Json json) => RoutineDay(
    date: DateTime.parse(json['date'] as String),
    isToday: json['is_today'] as bool,
    canLog: json['can_log'] as bool,
    routineId: (json['routine_id'] as num).toInt(),
    morning: [
      for (final step in json['morning'] as List)
        RoutineStep.fromJson(step as Json),
    ],
    evening: [
      for (final step in json['evening'] as List)
        RoutineStep.fromJson(step as Json),
    ],
    scheduledCount: (json['scheduled_count'] as num).toInt(),
    doneCount: (json['done_count'] as num).toInt(),
    complete: json['complete'] as bool,
  );

  /// The day (a date: only year, month and day are meaningful).
  final DateTime date;
  final bool isToday;
  final bool canLog;
  final int routineId;
  final List<RoutineStep> morning;
  final List<RoutineStep> evening;
  final int scheduledCount;
  final int doneCount;
  final bool complete;

  List<RoutineStep> get steps => [...morning, ...evening];
}

/// A warning about the user's own product (the choice stays theirs).
class OwnProductWarning {
  const OwnProductWarning({
    required this.stepTitle,
    required this.ingredient,
    required this.reason,
    required this.message,
  });

  factory OwnProductWarning.fromJson(Json json) => OwnProductWarning(
    stepTitle: json['step_title'] as String,
    ingredient: json['ingredient'] as String,
    reason: json['reason'] as String,
    message: json['message'] as String,
  );

  final String stepTitle;
  final String ingredient;

  /// pregnancy / allergy.
  final String reason;
  final String message;
}

/// A warning about one ticked ingredient of an own product (the live check of screen 21).
class IngredientWarning {
  const IngredientWarning({
    required this.ingredient,
    required this.reason,
    required this.message,
  });

  factory IngredientWarning.fromJson(Json json) => IngredientWarning(
    ingredient: json['ingredient'] as String,
    reason: json['reason'] as String,
    message: json['message'] as String,
  );

  final String ingredient;

  /// pregnancy / allergy.
  final String reason;
  final String message;
}

/// A step the server put on other days so it never shares a day with a clashing product, and
/// why (e.g. the acne gel on Tue/Thu/Sat/Sun, away from the retinol). The app only shows it.
class KeptApart {
  const KeptApart({
    required this.stepTitle,
    required this.productName,
    required this.days,
    required this.message,
  });

  factory KeptApart.fromJson(Json json) => KeptApart(
    stepTitle: json['step_title'] as String,
    productName: json['product_name'] as String,
    days: [for (final day in json['days'] as List) day as String],
    message: json['message'] as String,
  );

  final String stepTitle;
  final String productName;
  final List<String> days;

  /// The server's sentence, with the reason.
  final String message;
}

class RoutineSaved {
  const RoutineSaved({
    required this.day,
    required this.warnings,
    this.keptApart = const [],
  });

  factory RoutineSaved.fromJson(Json json) => RoutineSaved(
    day: RoutineDay.fromJson(json['day'] as Json),
    warnings: [
      for (final warning in json['warnings'] as List)
        OwnProductWarning.fromJson(warning as Json),
    ],
    keptApart: [
      for (final kept in json['kept_apart'] as List)
        KeptApart.fromJson(kept as Json),
    ],
  );

  /// Today's routine, ready for the screen.
  final RoutineDay day;
  final List<OwnProductWarning> warnings;

  /// Steps the server moved to other days, with the reason (screen 24 says it).
  final List<KeptApart> keptApart;
}

/// A badge (GET /achievements, and the ones a tick just earned). Its texts come from the server.
class Achievement {
  const Achievement({
    required this.id,
    required this.title,
    required this.description,
    required this.iconUrl,
    required this.criteriaType,
    required this.criteriaValue,
    this.earnedText,
  });

  factory Achievement.fromJson(Json json) => Achievement(
    id: (json['id'] as num).toInt(),
    title: json['title'] as String,
    description: json['description'] as String?,
    iconUrl: json['icon_url'] as String?,
    criteriaType: json['criteria_type'] as String,
    criteriaValue: (json['criteria_value'] as num).toInt(),
    earnedText: json['earned_text'] as String?,
  );

  final int id;
  final String title;

  /// The goal, e.g. "Log your routine 3 days in a row." (for badges still to earn).
  final String? description;

  /// Only in a badge JUST earned: what the user did, e.g. "You completed your routine 3 days in
  /// a row." (the server's words; null = nothing said under the title).
  final String? earnedText;
  final String? iconUrl;

  /// What is counted: streak_days / routine_adherence / scans_completed (others shown plainly).
  final String criteriaType;

  /// The goal, e.g. 7 (days in a row).
  final int criteriaValue;
}

/// The answer to ticking or unticking a step: the updated day and the badges this tick earned.
class StepLogged {
  const StepLogged({required this.day, required this.newBadges});

  factory StepLogged.fromJson(Json json) => StepLogged(
    day: RoutineDay.fromJson(json['day'] as Json),
    newBadges: [
      for (final badge in json['new_achievements'] as List)
        Achievement.fromJson(badge as Json),
    ],
  );

  final RoutineDay day;
  final List<Achievement> newBadges;
}

/// One step as it is sent to PUT /me/routine.
class StepChoiceBody {
  const StepChoiceBody({
    required this.key,
    this.productId,
    this.ownProductName,
    this.ownIngredientIds = const [],
    this.hasProduct = true,
    this.days,
  });

  final StepKey key;
  final int? productId;
  final String? ownProductName;
  final List<int> ownIngredientIds;
  final bool hasProduct;

  /// null = the recommended days.
  final List<String>? days;

  Json toJson() => {
    'time_of_day': key.timeOfDay,
    'mapping_id': key.mappingId,
    if (ownProductName != null)
      'own_product': {
        'name': ownProductName,
        'ingredient_ids': [...ownIngredientIds]..sort(),
      }
    else
      'product_id': productId,
    'has_product': hasProduct,
    'days': ?days,
  };
}

class RoutineRepository {
  RoutineRepository(this._api);

  final ApiClient _api;

  static const noRoutine = 'no_routine';

  Future<Recommendations> recommendations() async => _parse(
    '/me/recommendations',
    await _api.getMap('/me/recommendations'),
    Recommendations.fromJson,
  );

  /// Today's routine; null when the user has not saved one yet (404 no_routine).
  Future<RoutineDay?> today() async {
    try {
      return _parse<RoutineDay>(
        '/me/routine',
        await _api.getMap('/me/routine'),
        RoutineDay.fromJson,
      );
    } on ApiException catch (failure) {
      if (failure.code == noRoutine) return null;
      rethrow;
    }
  }

  /// Saves the whole routine (first time and every edit: a new version on the server).
  Future<RoutineSaved> save(List<StepChoiceBody> steps) async => _parse(
    '/me/routine',
    await _api.put(
      '/me/routine',
      body: {
        'steps': [for (final step in steps) step.toJson()],
      },
    ),
    RoutineSaved.fromJson,
  );

  /// The warnings for an own product's ticked ingredients, while they are ticked (nothing is
  /// saved; the same rule as the save's warnings, decided by the server).
  Future<List<IngredientWarning>> checkOwnProduct(Set<int> ingredientIds) =>
      _api
          .post(
            '/me/routine/own-product-check',
            body: {'ingredient_ids': ingredientIds.toList()..sort()},
            repeatable: true, // nothing is saved
          )
          .then(
            (json) => _parse(
              '/me/routine/own-product-check',
              json,
              (json) => [
                for (final warning in json['warnings'] as List)
                  IngredientWarning.fromJson(warning as Json),
              ],
            ),
          );

  /// Ticks a step as done TODAY (the server knows which day that is for the user).
  Future<StepLogged> logStep(int stepId) async => _parse(
    '/me/routine/steps/$stepId/log',
    // a second tick of the same step and day changes nothing on the server
    await _api.post('/me/routine/steps/$stepId/log', repeatable: true),
    StepLogged.fromJson,
  );

  /// Unticks a step of today (tapped by mistake). Badges already earned are kept.
  Future<StepLogged> unlogStep(int stepId) async => _parse(
    '/me/routine/steps/$stepId/log',
    await _api.delete('/me/routine/steps/$stepId/log'),
    StepLogged.fromJson,
  );

  /// "I have it now": the step counts from today on.
  Future<RoutineDay> productReady(int stepId) async => _parse(
    '/me/routine/steps/$stepId/product-ready',
    await _api.post('/me/routine/steps/$stepId/product-ready'),
    RoutineDay.fromJson,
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

final routineRepositoryProvider = Provider<RoutineRepository>(
  (ref) => RoutineRepository(ref.watch(apiClientProvider)),
);
