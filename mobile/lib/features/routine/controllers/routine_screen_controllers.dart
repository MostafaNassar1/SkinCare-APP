import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../onboarding/data/onboarding_repository.dart';
import '../../profile/data/profile_repository.dart';
import '../data/routine_repository.dart';

/// Small helpers of the routine screens: the Today card (12), the own-product sheet (21) and
/// "Your routine is ready" (24).

/// Today's saved routine, or null when there is none yet: the Today card says "Get your routine"
/// or "Edit my routine". Refreshed (invalidated) after the routine is saved.
final savedRoutineProvider = FutureProvider.autoDispose<RoutineDay?>(
  (ref) => ref.watch(routineRepositoryProvider).today(),
);

/// Grows by one each time the routine is saved (first time or edit): Today reads it again.
class RoutineSavedSignal extends Notifier<int> {
  @override
  int build() => 0;

  void saved() => state++;
}

final routineSavedSignalProvider = NotifierProvider<RoutineSavedSignal, int>(
  RoutineSavedSignal.new,
);

/// The reminder times for screen 24; null when they cannot be read (the line is then left out).
final routineReadyRemindersProvider = FutureProvider.autoDispose<Reminders?>((
  ref,
) async {
  try {
    return await ref.watch(profileRepositoryProvider).reminders();
  } on ApiException {
    return null;
  }
});

// ---------------------------------------------------------------- 21 your own product

class OwnProductSheetState {
  const OwnProductSheetState({
    this.ingredients,
    this.loadError,
    this.ticked = const {},
    this.warnings = const [],
    this.checkFailed = false,
  });

  /// Every ingredient the user can tick (GET /ingredients); null while loading.
  final List<Ingredient>? ingredients;
  final ApiException? loadError;
  final Set<int> ticked;

  /// The server's warnings for [ticked] (pregnancy, allergy): the choice stays the user's.
  final List<IngredientWarning> warnings;

  /// The live check could not be done (no connection...): the save checks again.
  final bool checkFailed;

  bool get loading => ingredients == null && loadError == null;

  OwnProductSheetState copyWith({
    List<Ingredient>? ingredients,
    ApiException? loadError,
    bool clearLoadError = false,
    Set<int>? ticked,
    List<IngredientWarning>? warnings,
    bool? checkFailed,
  }) => OwnProductSheetState(
    ingredients: ingredients ?? this.ingredients,
    loadError: clearLoadError ? null : (loadError ?? this.loadError),
    ticked: ticked ?? this.ticked,
    warnings: warnings ?? this.warnings,
    checkFailed: checkFailed ?? this.checkFailed,
  );
}

class OwnProductSheetController extends Notifier<OwnProductSheetState> {
  @override
  OwnProductSheetState build() => const OwnProductSheetState();

  RoutineRepository get _routine => ref.read(routineRepositoryProvider);

  /// Numbers the checks: only the answer to the LAST one is shown (answers may arrive in any
  /// order when ingredients are ticked quickly).
  int _check = 0;

  /// Opens the sheet with what was ticked before (editing an own product).
  Future<void> start(Set<int> ticked) async {
    state = OwnProductSheetState(ticked: {...ticked});
    await load();
    if (ticked.isNotEmpty) await _checkTicked();
  }

  /// The ingredient list ("Try again" after a failure).
  Future<void> load() async {
    if (state.ingredients != null) return;
    state = state.copyWith(clearLoadError: true);
    try {
      final ingredients = await ref
          .read(onboardingRepositoryProvider)
          .ingredients();
      if (ref.mounted) state = state.copyWith(ingredients: ingredients);
    } on ApiException catch (failure) {
      if (ref.mounted) state = state.copyWith(loadError: failure);
    }
  }

  Future<void> toggle(int ingredientId) async {
    final ticked = {...state.ticked};
    if (!ticked.remove(ingredientId)) ticked.add(ingredientId);
    state = state.copyWith(ticked: ticked);
    await _checkTicked();
  }

  Future<void> _checkTicked() async {
    final number = ++_check;
    final ticked = state.ticked;
    if (ticked.isEmpty) {
      state = state.copyWith(warnings: const [], checkFailed: false);
      return;
    }
    try {
      final warnings = await _routine.checkOwnProduct(ticked);
      if (ref.mounted && number == _check) {
        state = state.copyWith(warnings: warnings, checkFailed: false);
      }
    } on ApiException {
      if (ref.mounted && number == _check) {
        state = state.copyWith(warnings: const [], checkFailed: true);
      }
    }
  }
}

final ownProductSheetProvider =
    NotifierProvider.autoDispose<
      OwnProductSheetController,
      OwnProductSheetState
    >(OwnProductSheetController.new);
