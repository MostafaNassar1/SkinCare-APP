import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/care_signal.dart';
import '../../../core/network/api_exception.dart';
import '../../profile/data/profile_repository.dart';
import '../../routine/data/routine_repository.dart';
import '../data/today_repository.dart';

/// The logic of the Today tab (screens 25-30). A tick is never shown before the server has saved
/// it: the streak and the badges are decided there, so the screen always tells the truth.

/// A one-time message for the screen (a snack bar). [id] grows, so the same text twice is shown
/// twice and an old message is never shown again after a rebuild.
class TodayNotice {
  const TodayNotice(this.id, this.text);

  final int id;
  final String text;
}

class TodayState {
  const TodayState({
    this.loaded = false,
    this.day,
    this.loadError,
    this.streak,
    this.busy = const {},
    this.notice,
    this.newAchievements = const [],
  });

  /// The first answer arrived (a routine, or none yet).
  final bool loaded;

  /// Today's routine; null when there is none yet (or before it is loaded).
  final RoutineDay? day;

  /// The routine could not be read (shown with "Try again"); only while there is nothing to show.
  final ApiException? loadError;

  /// Null when it could not be read: the streak pill is then left out.
  final Streak? streak;

  /// Steps waiting for the server (their tick circle shows it; a second tap does nothing).
  final Set<int> busy;
  final TodayNotice? notice;

  /// Badges earned by ticks, shown one after another (screen 27), oldest first.
  final List<Achievement> newAchievements;

  bool get loading => !loaded && loadError == null;
  bool get hasRoutine => day != null;

  TodayState copyWith({
    bool? loaded,
    RoutineDay? day,
    bool clearDay = false,
    ApiException? loadError,
    bool clearLoadError = false,
    Streak? streak,
    Set<int>? busy,
    TodayNotice? notice,
    List<Achievement>? newAchievements,
  }) => TodayState(
    loaded: loaded ?? this.loaded,
    day: clearDay ? null : (day ?? this.day),
    loadError: clearLoadError ? null : (loadError ?? this.loadError),
    streak: streak ?? this.streak,
    busy: busy ?? this.busy,
    notice: notice ?? this.notice,
    newAchievements: newAchievements ?? this.newAchievements,
  );
}

/// Can this step be ticked or unticked today? (The screen shows no tick circle otherwise; the
/// server checks again.) A step waiting for its product has "I have it now" instead; a paused
/// step says why.
bool canTick(RoutineDay day, RoutineStep step) =>
    day.canLog && step.scheduled && !step.paused && !step.needsProduct;

class TodayController extends Notifier<TodayState> {
  @override
  TodayState build() {
    // a routine saved, a referral answered, a pregnancy / allergy / quiz answer: steps may have
    // been paused or resumed, read today again
    ref.listen(careChangedSignalProvider, (_, _) => refresh());
    Future.microtask(load);
    return const TodayState();
  }

  RoutineRepository get _routine => ref.read(routineRepositoryProvider);
  TodayRepository get _today => ref.read(todayRepositoryProvider);

  /// Ticks run ONE AT A TIME, in the order they were tapped. Each answer carries the whole day;
  /// two at once could answer in either order and the older day would hide the newer tick.
  Future<void> _queue = Future.value();
  int _notices = 0;

  /// Codes meaning the routine changed on the server (paused, edited on another phone, no
  /// longer scheduled...): show the server's words and read the day again.
  static const _changedCodes = {
    'step_paused',
    'step_not_scheduled_today',
    'product_not_ready',
    'step_not_found',
    RoutineRepository.noRoutine,
  };

  /// The routine and the streak. A failing streak never hides the routine.
  Future<void> load() async {
    state = state.copyWith(clearLoadError: true);
    try {
      final day = await _routine.today();
      if (!ref.mounted) return;
      state = state.copyWith(
        loaded: true,
        day: day,
        clearDay: day == null,
        clearLoadError: true,
      );
    } on ApiException catch (failure) {
      if (!ref.mounted) return;
      if (state.loaded) {
        // keep what is on the screen (pull to refresh while offline)
        _notify(failure.message);
      } else {
        state = state.copyWith(loadError: failure);
      }
      return;
    }
    await _loadStreak();
  }

  /// Pull to refresh, return to the app, after the routine was saved.
  Future<void> refresh() => load();

  Future<void> _loadStreak() async {
    try {
      final streak = await _today.streak();
      if (ref.mounted) state = state.copyWith(streak: streak);
    } on ApiException {
      // the pill keeps its last value (or stays hidden)
    }
  }

  /// Tick a step that is not done, untick one that is.
  Future<void> toggle(RoutineStep step) {
    final day = state.day;
    if (day == null || state.busy.contains(step.id) || !canTick(day, step)) {
      return Future.value();
    }
    final done = step.done;
    return _run(step.id, () async {
      final answer = done
          ? await _routine.unlogStep(step.id)
          : await _routine.logStep(step.id);
      return (answer.day, answer.newBadges);
    });
  }

  /// "I have it now": the step counts from today on.
  Future<void> productReady(RoutineStep step) {
    if (state.day == null ||
        state.busy.contains(step.id) ||
        !step.needsProduct) {
      return Future.value();
    }
    return _run(step.id, () async {
      final day = await _routine.productReady(step.id);
      return (day, const <Achievement>[]);
    });
  }

  Future<void> _run(
    int stepId,
    Future<(RoutineDay, List<Achievement>)> Function() call,
  ) {
    state = state.copyWith(busy: {...state.busy, stepId});
    final job = _queue.then((_) async {
      if (!ref.mounted) return;
      final wasComplete = state.day?.complete;
      try {
        final (day, badges) = await call();
        if (!ref.mounted) return;
        state = state.copyWith(
          day: day,
          newAchievements: [...state.newAchievements, ...badges],
        );
        // the streak only changes when today becomes complete or stops being complete
        if (day.complete != wasComplete) await _loadStreak();
      } on ApiException catch (failure) {
        if (!ref.mounted) return;
        // nothing was shown before the answer, so the step simply stays as it was
        _notify(failure.message);
        if (_changedCodes.contains(failure.code)) await _reloadDay();
      } finally {
        if (ref.mounted) {
          state = state.copyWith(busy: {...state.busy}..remove(stepId));
        }
      }
    });
    _queue = job;
    return job;
  }

  /// After a "the routine changed" answer: read it again, quietly.
  Future<void> _reloadDay() async {
    try {
      final day = await _routine.today();
      if (ref.mounted) state = state.copyWith(day: day, clearDay: day == null);
    } on ApiException {
      // the message is already shown; pull to refresh tries again
    }
  }

  void _notify(String text) {
    state = state.copyWith(notice: TodayNotice(++_notices, text));
  }

  /// The badge on screen was closed ("Great!"): the next one, if any.
  void achievementShown() {
    if (state.newAchievements.isEmpty) return;
    state = state.copyWith(newAchievements: state.newAchievements.sublist(1));
  }
}

final todayProvider = NotifierProvider.autoDispose<TodayController, TodayState>(
  TodayController.new,
);

/// Screen 28: the streak and every badge with progress, read together.
final streakAndBadgesProvider =
    FutureProvider.autoDispose<(Streak, List<MyAchievement>)>((ref) async {
      final repository = ref.watch(todayRepositoryProvider);
      final streak = repository.streak();
      final achievements = repository.achievements();
      return (await streak, await achievements);
    });

/// Screen 29 and the forecast card of screen 26.
final skinForecastProvider = FutureProvider.autoDispose<SkinForecast>(
  (ref) => ref.watch(todayRepositoryProvider).forecast(),
);

/// Screen 30.
final skinTipsProvider = FutureProvider.autoDispose<List<SkinTip>>(
  (ref) => ref.watch(todayRepositoryProvider).tips(),
);

/// The first name for "Good morning, Aya"; null when the profile cannot be read (the greeting
/// then has no name).
final greetingNameProvider = FutureProvider.autoDispose<String?>((ref) async {
  try {
    final profile = await ref.watch(profileRepositoryProvider).profile();
    final first = profile.fullName.trim().split(RegExp(r'\s+')).first;
    return first.isEmpty ? null : first;
  } on ApiException {
    return null;
  }
});

/// The Reminder card of screen 25 shows the user's real reminder times; null when they cannot be
/// read (the card is then left out, never invented).
final todayRemindersProvider = FutureProvider.autoDispose<Reminders?>((
  ref,
) async {
  try {
    return await ref.watch(profileRepositoryProvider).reminders();
  } on ApiException {
    return null;
  }
});
