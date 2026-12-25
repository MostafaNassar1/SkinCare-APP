import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../data/routine_repository.dart';

/// The routine the user is building (screens 19-24): first time and every edit, since saving IS
/// editing on the server. The rules:
/// - first time: every recommended step is in, with its Top pick;
/// - editing: each step starts as it was saved (product, own product with what was ticked, "I
///   don't have it yet", days); a recommended step that is not in the saved routine starts OUT
///   (the user adds it), so nothing joins the routine silently;
/// - a saved step that is no longer recommended is listed in [RoutineBuilderState.leaving]
///   ("removed when you save", the student's choice a, 2026-12-07);
/// - a saved product that is no longer among the safe ones is never swapped silently: the step
///   asks for a new choice ([StepDraft.productGone]) and the routine cannot be saved until then;
/// - a saved cleanser, moisturizer or sunscreen whose recommendation changed (e.g. the acne
///   cleanser after severe acne) is SWAPPED, never lost: the new step starts in, without a product,
///   with [StepDraft.replaces] = the old one, and the routine cannot be saved until the user
///   replaces it or chooses another (found in the real run of 2026-12-09, the student's choice).
/// Which product is safe, and the warnings about an own product, are decided by the server.

/// The request id is shown only for server failures (5xx), where it helps find the log line.
String? _requestIdOf(ApiException failure) =>
    (failure.status ?? 0) >= 500 ? failure.requestId : null;

/// The server's limits for an own product (OwnProductIn).
const ownProductNameMin = 2;
const ownProductNameMax = 200;
const ownProductIngredientsMax = 50;

/// The user's own product: its name and what they ticked it contains.
class OwnProduct {
  const OwnProduct({required this.name, this.ingredientIds = const {}});

  final String name;
  final Set<int> ingredientIds;
}

/// One recommended step as the user wants it.
class StepDraft {
  const StepDraft({
    required this.included,
    this.productId,
    this.own,
    this.hasProduct = true,
    this.days,
    this.productGone = false,
    this.replaces,
  });

  /// Part of the routine (false = left out; the user can bring it back).
  final bool included;

  /// The catalogue product chosen (null with [own], or when [productGone]).
  final int? productId;

  /// Or the user's own product.
  final OwnProduct? own;

  /// false = "I don't have it yet" (not counted until "I have it now").
  final bool hasProduct;

  /// The user's weekdays; null = the recommended days.
  final List<String>? days;

  /// The product saved before is no longer among the safe ones: choose another.
  final bool productGone;

  /// The saved base step (cleanse, moisturize, protect) this step takes over: shown as a swap.
  final RoutineStep? replaces;

  /// A swap still waiting for the user's choice.
  bool get swapPending => replaces != null && needsChoice;

  /// Included but without a product: the routine cannot be saved yet.
  bool get needsChoice => included && productId == null && own == null;

  StepDraft copyWith({
    bool? included,
    int? productId,
    OwnProduct? own,
    bool clearProduct = false,
    bool? hasProduct,
    List<String>? days,
    bool resetDays = false,
    bool? productGone,
  }) => StepDraft(
    included: included ?? this.included,
    productId: clearProduct ? null : (productId ?? this.productId),
    own: clearProduct ? null : (own ?? this.own),
    hasProduct: hasProduct ?? this.hasProduct,
    days: resetDays ? null : (days ?? this.days),
    productGone: productGone ?? this.productGone,
    replaces: replaces,
  );
}

/// The steps everyone needs: swapped when their recommendation changes, never just dropped.
const baseCategories = {'cleanse', 'moisturize', 'protect'};

/// Two treatments that cannot share their days (409 steps_conflict): screen 23.
class StepsConflict {
  const StepsConflict({
    required this.message,
    required this.timeOfDay,
    required this.titles,
  });

  /// The server's sentence, e.g. "Acne Treatment cannot be used on the same evenings as...".
  final String message;
  final String? timeOfDay;

  /// The steps involved, by title.
  final List<String> titles;
}

class RoutineBuilderState {
  const RoutineBuilderState({
    this.recommendations,
    this.saved,
    this.loadError,
    this.drafts = const {},
    this.leaving = const [],
    this.busy = false,
    this.message,
    this.requestId,
    this.conflict,
    this.result,
    this.ownWarnings = const {},
  });

  /// null while loading (or when loading failed: [loadError]).
  final Recommendations? recommendations;

  /// The routine saved before (null = the first time).
  final RoutineDay? saved;
  final ApiException? loadError;

  /// One per recommended step.
  final Map<StepKey, StepDraft> drafts;

  /// Saved steps that are no longer recommended: removed when the routine is saved.
  final List<RoutineStep> leaving;

  /// Saving.
  final bool busy;

  /// Shown above the button (a failed save, or the recommendations were updated).
  final String? message;
  final String? requestId;

  /// Set by a 409 steps_conflict: show screen 23.
  final StepsConflict? conflict;

  /// Set once saved: show "Your routine is ready" (screen 24) with the warnings.
  final RoutineSaved? result;

  /// The server's warnings about each own product's ticked ingredients (allergy, pregnancy),
  /// shown on its review row and asked about before saving.
  final Map<StepKey, List<IngredientWarning>> ownWarnings;

  bool get loading => recommendations == null && loadError == null;

  /// Editing a saved routine (not the first time).
  bool get editing => saved != null;

  List<RecommendedStep> get steps => recommendations?.steps ?? const [];

  StepDraft? draftOf(StepKey key) => drafts[key];

  /// The included steps, in the recommended order.
  List<RecommendedStep> get includedSteps => [
    for (final step in steps)
      if (drafts[step.key]?.included ?? false) step,
  ];

  /// Included steps still waiting for a product choice.
  List<RecommendedStep> get stepsNeedingChoice => [
    for (final step in steps)
      if (drafts[step.key]?.needsChoice ?? false) step,
  ];

  bool get canSave =>
      recommendations != null &&
      !busy &&
      includedSteps.isNotEmpty &&
      stepsNeedingChoice.isEmpty;

  RoutineBuilderState copyWith({
    Recommendations? recommendations,
    RoutineDay? saved,
    ApiException? loadError,
    bool clearLoadError = false,
    Map<StepKey, StepDraft>? drafts,
    List<RoutineStep>? leaving,
    bool? busy,
    String? message,
    String? requestId,
    bool clearMessage = false,
    StepsConflict? conflict,
    bool clearConflict = false,
    RoutineSaved? result,
    Map<StepKey, List<IngredientWarning>>? ownWarnings,
  }) => RoutineBuilderState(
    recommendations: recommendations ?? this.recommendations,
    saved: saved ?? this.saved,
    loadError: clearLoadError ? null : (loadError ?? this.loadError),
    drafts: drafts ?? this.drafts,
    leaving: leaving ?? this.leaving,
    busy: busy ?? this.busy,
    message: clearMessage ? null : (message ?? this.message),
    requestId: clearMessage ? null : (requestId ?? this.requestId),
    conflict: clearConflict ? null : (conflict ?? this.conflict),
    result: result ?? this.result,
    ownWarnings: ownWarnings ?? this.ownWarnings,
  );

  /// The warnings of the included steps' own products, in the recommended order.
  List<(RecommendedStep, IngredientWarning)> get includedOwnWarnings => [
    for (final step in includedSteps)
      if (drafts[step.key]?.own != null)
        for (final warning
            in ownWarnings[step.key] ?? const <IngredientWarning>[])
          (step, warning),
  ];
}

/// The drafts for [recommendations]: [current] choices first (after a reload), then the saved
/// routine, then the first-time defaults.
Map<StepKey, StepDraft> draftsFor(
  Recommendations recommendations,
  RoutineDay? saved, [
  Map<StepKey, StepDraft>? current,
]) {
  final savedByKey = <StepKey, RoutineStep>{
    for (final step in saved?.steps ?? const <RoutineStep>[])
      if (step.key != null) step.key!: step,
  };
  final swaps = _swaps(recommendations, saved);
  return {
    for (final step in recommendations.steps)
      step.key: _keepSafeProduct(
        step,
        current?[step.key] ??
            (swaps[step.key] != null
                ? StepDraft(included: true, replaces: swaps[step.key])
                : _fromSaved(step, savedByKey[step.key], saved)),
      ),
  };
}

/// Saved base steps that are no longer recommended, each matched with the new recommended step
/// of the same kind and time of day that the saved routine does not have yet.
Map<StepKey, RoutineStep> _swaps(
  Recommendations recommendations,
  RoutineDay? saved,
) {
  if (saved == null) return const {};
  final savedKeys = {
    for (final step in saved.steps)
      if (step.key != null) step.key!,
  };
  final gone = [
    for (final step in saved.steps)
      if (baseCategories.contains(step.category) &&
          (step.key == null || recommendations.stepByKey(step.key!) == null))
        step,
  ];
  final swaps = <StepKey, RoutineStep>{};
  for (final step in recommendations.steps) {
    if (!baseCategories.contains(step.category) ||
        savedKeys.contains(step.key)) {
      continue;
    }
    final old = gone.where(
      (s) => s.timeOfDay == step.timeOfDay && s.category == step.category,
    );
    if (old.isEmpty) continue;
    swaps[step.key] = old.first;
    gone.remove(old.first);
  }
  return swaps;
}

StepDraft _fromSaved(
  RecommendedStep step,
  RoutineStep? saved,
  RoutineDay? day,
) {
  final topPick = step.products.isEmpty ? null : step.products.first.id;
  if (saved == null) {
    // first time: in, with the Top pick; editing: a step the routine does not have starts out
    return StepDraft(included: day == null, productId: topPick);
  }
  final sameDays =
      saved.days.toSet().containsAll(step.days) &&
      step.days.toSet().containsAll(saved.days);
  return StepDraft(
    included: true,
    productId: saved.product?.id,
    own: saved.ownProductName == null
        ? null
        : OwnProduct(
            name: saved.ownProductName!,
            ingredientIds: {for (final i in saved.ownProductIngredients) i.id},
          ),
    hasProduct: !saved.needsProduct,
    days: sameDays ? null : _ordered(saved.days),
  );
}

/// A catalogue product that is no longer among the step's safe products is never kept.
StepDraft _keepSafeProduct(RecommendedStep step, StepDraft draft) {
  final id = draft.productId;
  if (id == null || step.productById(id) != null) return draft;
  return draft.copyWith(clearProduct: true, productGone: true);
}

List<String> _ordered(Iterable<String> days) => [
  for (final day in weekdays)
    if (days.contains(day)) day,
];

class RoutineBuilder extends Notifier<RoutineBuilderState> {
  @override
  RoutineBuilderState build() {
    _firstLoad = Future.microtask(load);
    return const RoutineBuilderState();
  }

  late Future<void> _firstLoad;

  RoutineRepository get _repository => ref.read(routineRepositoryProvider);

  static const recommendationsUpdated =
      'Your recommendations were updated. Please check your routine and save again.';
  static const chooseProducts = 'Choose a product for every step first.';
  static const chooseSwaps =
      'Some products changed: replace them or choose another before saving.';

  /// The recommendations and the saved routine, both at once ("Try again" after a failure).
  Future<void> load() async {
    if (state.recommendations != null) return;
    state = state.copyWith(clearLoadError: true);
    // both requests at once; the second one's failure is still caught by its own await
    final recommendationsRequest = _repository.recommendations();
    final savedRequest = _repository.today()..ignore();
    try {
      final recommendations = await recommendationsRequest;
      final saved = await savedRequest;
      if (!ref.mounted) return;
      state = state.copyWith(
        recommendations: recommendations,
        saved: saved,
        drafts: draftsFor(recommendations, saved),
        leaving: _leaving(recommendations, saved),
      );
      // a saved own product may break a pregnancy / allergy declared since: show it on its row
      unawaited(_checkOwnProducts().catchError((Object _) {}));
    } on ApiException catch (failure) {
      if (ref.mounted) state = state.copyWith(loadError: failure);
    }
  }

  int _checkNumber = 0;

  /// Asks the server for the warnings of every included own product with ticked ingredients
  /// (the same rule as the save's warnings, never copied into the app). An older answer never
  /// replaces a newer one. Throws the request's failure.
  Future<void> _checkOwnProducts() async {
    final number = ++_checkNumber;
    final requests = <StepKey, Future<List<IngredientWarning>>>{
      for (final step in state.includedSteps)
        if (state.drafts[step.key]?.own case final own?
            when own.ingredientIds.isNotEmpty)
          step.key: _repository.checkOwnProduct(own.ingredientIds),
    };
    for (final request in requests.values) {
      request.ignore(); // each failure is still caught by its own await below
    }
    final warnings = <StepKey, List<IngredientWarning>>{};
    for (final MapEntry(:key, :value) in requests.entries) {
      warnings[key] = await value;
    }
    if (!ref.mounted || number != _checkNumber) return;
    state = state.copyWith(ownWarnings: warnings);
  }

  /// Before saving: the own products' warnings as the server sees them NOW, so the user can go
  /// back before anything is saved (the student's request, 2026-12-25: the warning used to appear
  /// only after saving, with no way to cancel). A failed check returns none: the save checks
  /// again, and screen 24 then shows its warnings.
  Future<List<(RecommendedStep, IngredientWarning)>>
  warningsBeforeSave() async {
    if (!state.canSave) return const [];
    state = state.copyWith(busy: true, clearMessage: true, clearConflict: true);
    try {
      await _checkOwnProducts();
    } on ApiException {
      return const [];
    } finally {
      if (ref.mounted) state = state.copyWith(busy: false);
    }
    return ref.mounted ? state.includedOwnWarnings : const [];
  }

  /// Saved steps no longer recommended, except those swapped (shown on their new step).
  static List<RoutineStep> _leaving(
    Recommendations recommendations,
    RoutineDay? saved,
  ) {
    final swapped = _swaps(recommendations, saved).values.toSet();
    return [
      for (final step in saved?.steps ?? const <RoutineStep>[])
        if ((step.key == null ||
                recommendations.stepByKey(step.key!) == null) &&
            !swapped.contains(step))
          step,
    ];
  }

  void _update(StepKey key, StepDraft Function(StepDraft) change) {
    final draft = state.drafts[key];
    if (draft == null || state.busy) return;
    state = state.copyWith(
      drafts: {...state.drafts, key: change(draft)},
      clearMessage: true,
      clearConflict: true,
    );
  }

  /// Adds the step back to the routine, or leaves it out.
  void include(StepKey key, bool included) =>
      _update(key, (draft) => draft.copyWith(included: included));

  /// Screen 40's "Remove": the review opens with this step already left out, and the user saves
  /// (so every other change the save brings is seen first: steps no longer recommended, other
  /// paused steps). Waits for the first load; a step the recommendations no longer have is
  /// already listed as leaving.
  Future<void> leaveOut(StepKey key) async {
    await _firstLoad;
    if (ref.mounted) include(key, false);
  }

  /// One of the step's safe products (never another one).
  void chooseProduct(StepKey key, int productId) {
    final step = state.recommendations?.stepByKey(key);
    if (step?.productById(productId) == null) return;
    _update(
      key,
      (draft) => StepDraft(
        included: true,
        productId: productId,
        hasProduct: draft.hasProduct,
        days: draft.days,
        replaces: draft.replaces,
      ),
    );
  }

  /// The swap card's "Replace": the new step's Top pick.
  void replaceWithTopPick(StepKey key) {
    final step = state.recommendations?.stepByKey(key);
    if (step == null || step.products.isEmpty) return;
    chooseProduct(key, step.products.first.id);
  }

  /// The user's own product; false (nothing changes) when it breaks the server's limits.
  bool useOwnProduct(StepKey key, String name, Set<int> ingredientIds) {
    final trimmed = name.trim();
    if (trimmed.length < ownProductNameMin ||
        trimmed.length > ownProductNameMax ||
        ingredientIds.length > ownProductIngredientsMax) {
      return false;
    }
    _update(
      key,
      (draft) => StepDraft(
        included: true,
        own: OwnProduct(name: trimmed, ingredientIds: {...ingredientIds}),
        hasProduct: draft.hasProduct,
        days: draft.days,
        replaces: draft.replaces,
      ),
    );
    unawaited(_checkOwnProducts().catchError((Object _) {}));
    return true;
  }

  /// "I have it" / "I don't have it yet".
  void setHasProduct(StepKey key, bool hasProduct) =>
      _update(key, (draft) => draft.copyWith(hasProduct: hasProduct));

  /// The user's days (at least one); null = back to the recommended days.
  void setDays(StepKey key, Iterable<String>? days) {
    if (days == null) {
      _update(key, (draft) => draft.copyWith(resetDays: true));
      return;
    }
    final ordered = _ordered(days);
    if (ordered.isEmpty) return;
    final step = state.recommendations?.stepByKey(key);
    final recommended =
        step != null && _ordered(step.days).join() == ordered.join();
    _update(
      key,
      (draft) => recommended
          ? draft.copyWith(resetDays: true)
          : draft.copyWith(days: ordered),
    );
  }

  /// The clash has been read (screen 23 closed).
  void dismissConflict() => state = state.copyWith(clearConflict: true);

  /// What PUT /me/routine receives: the included steps, in the recommended order.
  List<StepChoiceBody> body() => [
    for (final step in state.includedSteps)
      () {
        final draft = state.drafts[step.key]!;
        return StepChoiceBody(
          key: step.key,
          productId: draft.own == null ? draft.productId : null,
          ownProductName: draft.own?.name,
          ownIngredientIds: draft.own?.ingredientIds.toList() ?? const [],
          hasProduct: draft.hasProduct,
          days: draft.days,
        );
      }(),
  ];

  /// Saves the routine; true when saved ([RoutineBuilderState.result] is then set).
  Future<bool> save() async {
    if (state.busy || state.recommendations == null) return false;
    if (state.stepsNeedingChoice.isNotEmpty) {
      final swap = state.stepsNeedingChoice.any(
        (s) => state.drafts[s.key]?.replaces != null,
      );
      state = state.copyWith(message: swap ? chooseSwaps : chooseProducts);
      return false;
    }
    if (state.includedSteps.isEmpty) return false;
    state = state.copyWith(busy: true, clearMessage: true, clearConflict: true);
    try {
      final result = await _repository.save(body());
      if (!ref.mounted) return false;
      state = state.copyWith(busy: false, result: result);
      return true;
    } on ApiException catch (failure) {
      if (!ref.mounted) return false;
      switch (failure.code) {
        case 'steps_conflict':
          state = state.copyWith(
            busy: false,
            conflict: StepsConflict(
              message: failure.message,
              timeOfDay: failure.detail('time_of_day') as String?,
              titles: [
                for (final title
                    in (failure.detail('steps') as List?) ?? const [])
                  '$title',
              ],
            ),
          );
        case 'unknown_step' || 'product_not_suitable':
          // the recommendations changed since they were loaded (a new quiz answer, an allergy
          // saved on another phone...): load them again, keep what still fits
          await _recommendationsChanged();
        default:
          state = state.copyWith(
            busy: false,
            message: failure.message,
            requestId: _requestIdOf(failure),
          );
      }
      return false;
    }
  }

  Future<void> _recommendationsChanged() async {
    try {
      final recommendations = await _repository.recommendations();
      if (!ref.mounted) return;
      state = state.copyWith(
        busy: false,
        recommendations: recommendations,
        drafts: draftsFor(recommendations, state.saved, state.drafts),
        leaving: _leaving(recommendations, state.saved),
        message: recommendationsUpdated,
      );
    } on ApiException catch (failure) {
      if (ref.mounted) {
        state = state.copyWith(
          busy: false,
          message: failure.message,
          requestId: _requestIdOf(failure),
        );
      }
    }
  }
}

/// Kept while the recommendation screens are open (they share the choices).
final routineBuilderProvider =
    NotifierProvider.autoDispose<RoutineBuilder, RoutineBuilderState>(
      RoutineBuilder.new,
    );
