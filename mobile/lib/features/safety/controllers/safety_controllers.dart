import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/care_signal.dart';
import '../../../core/network/api_exception.dart';
import '../data/safety_repository.dart';

/// The logic of the safety alerts (screens 39-41). The server decides everything: whether a
/// dermatologist is recommended, which steps are paused, and every sentence. The app asks, shows
/// and sends the user's answer. An alert that cannot be read never blocks Today: it is simply
/// tried again at the next refresh.

/// The request id is shown only for server failures (5xx), where it helps find the log line.
String? _requestIdOf(ApiException failure) =>
    (failure.status ?? 0) >= 500 ? failure.requestId : null;

/// Identifies one question of the referral: the same reasons and steps are asked only once in a
/// session when the user closes the sheet without answering (the Today card keeps it reachable).
String _askKey(Referral referral) => [
  for (final reason in referral.reasons) reason.code,
  '|',
  for (final step in referral.pausedSteps) '${step.id}',
].join(',');

class SafetyState {
  const SafetyState({
    this.referral,
    this.pausedForSafety = PausedForSafety.none,
    this.choosing = false,
    this.message,
    this.requestId,
    this.closedAsk,
  });

  /// null until read (or while it cannot be read).
  final Referral? referral;
  final PausedForSafety pausedForSafety;

  /// The referral answer is being sent.
  final bool choosing;

  /// Shown in the referral sheet (a failed answer).
  final String? message;
  final String? requestId;

  /// The question the user closed without answering ([_askKey]).
  final String? closedAsk;

  /// Open screen 39 by itself now: the server asks, and this question was not closed already.
  bool get askNow {
    final r = referral;
    return r != null && r.needsChoice && closedAsk != _askKey(r);
  }

  SafetyState copyWith({
    Referral? referral,
    PausedForSafety? pausedForSafety,
    bool? choosing,
    String? message,
    String? requestId,
    bool clearMessage = false,
    String? closedAsk,
  }) => SafetyState(
    referral: referral ?? this.referral,
    pausedForSafety: pausedForSafety ?? this.pausedForSafety,
    choosing: choosing ?? this.choosing,
    message: clearMessage ? null : (message ?? this.message),
    requestId: clearMessage ? null : (requestId ?? this.requestId),
    closedAsk: closedAsk ?? this.closedAsk,
  );
}

class SafetyController extends Notifier<SafetyState> {
  @override
  SafetyState build() {
    // a pregnancy, allergy or quiz answer, a saved routine: steps may have been paused or resumed
    ref.listen(careChangedSignalProvider, (_, _) => load());
    Future.microtask(load);
    return const SafetyState();
  }

  SafetyRepository get _repository => ref.read(safetyRepositoryProvider);

  /// Numbers the loads: only the LAST one's answers are kept (a refresh can start while another
  /// is still running, and the older answers must never hide the newer ones).
  int _load = 0;

  /// Both alerts at once. A failing one keeps what was shown before.
  Future<void> load() async {
    final number = ++_load;
    final referral = _repository.referral();
    // awaited below; ignore() only stops an early failure from counting as uncaught meanwhile
    final paused = _repository.pausedForSafety()..ignore();
    try {
      final answer = await referral;
      if (ref.mounted && number == _load) {
        state = state.copyWith(referral: answer);
      }
    } on ApiException {
      // tried again at the next refresh
    }
    try {
      final answer = await paused;
      if (ref.mounted && number == _load) {
        state = state.copyWith(pausedForSafety: answer);
      }
    } on ApiException {
      // idem
    }
  }

  Future<void> refresh() => load();

  /// Screen 39's buttons: pause (recommended) or continue the treatment steps. True when saved;
  /// Today then reads the routine again (paused steps changed).
  Future<bool> choose(String choice) async {
    if (state.choosing) return false;
    state = state.copyWith(choosing: true, clearMessage: true);
    // taken now: Today must hear of the answer even if the alert was closed meanwhile
    final care = ref.read(careChangedSignalProvider.notifier);
    try {
      final answer = await _repository.chooseReferral(choice);
      if (ref.mounted) {
        ++_load; // a load started before this answer must not bring the question back
        state = state.copyWith(referral: answer, choosing: false);
      }
      care.changed(); // Today reads its steps again (and so does this controller)
      return true;
    } on ApiException catch (failure) {
      if (!ref.mounted) return false;
      state = state.copyWith(
        choosing: false,
        message: failure.message,
        requestId: _requestIdOf(failure),
      );
      // nothing to choose about any more (a new scan or quiz answer in the meantime)
      if (failure.code == 'no_referral') await load();
      return false;
    }
  }

  /// Screen 39 was closed without an answer: the steps stay paused (the server's default) and it
  /// does not open again by itself for the same question; the Today card still offers it.
  void closedWithoutAnswer() {
    final r = state.referral;
    if (r == null || !r.needsChoice) return;
    state = state.copyWith(closedAsk: _askKey(r), clearMessage: true);
  }

  /// The sheet is opened again from the Today card: no old failure message.
  void clearMessage() => state = state.copyWith(clearMessage: true);
}

final safetyProvider =
    NotifierProvider.autoDispose<SafetyController, SafetyState>(
      SafetyController.new,
    );
