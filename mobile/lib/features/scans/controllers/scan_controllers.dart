import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/care_signal.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/providers.dart';
import '../data/scans_repository.dart';

/// The logic of the face scan (screens 42-52). The server decides everything: whether the user
/// agreed, whether a photo is good enough, what it shows and every sentence. The app takes the
/// photo, sends it once, and shows the answer.

/// Grows by one each time a scan was added or deleted, so the list and the progress read again.
class ScansChangedSignal extends Notifier<int> {
  @override
  int build() => 0;

  void changed() => state++;
}

final scansChangedSignalProvider = NotifierProvider<ScansChangedSignal, int>(
  ScansChangedSignal.new,
);

/// The scans taken in this session, by id: the result screen (48) shows the scan answered by
/// POST /me/scans without reading it again. Its photo link still ends after 10 minutes
/// ([ScanDetailController.freshPhoto]).
class JustTakenScans extends Notifier<Map<int, Scan>> {
  @override
  Map<int, Scan> build() => const {};

  void add(Scan scan) => state = {...state, scan.id: scan};
}

final justTakenScansProvider = NotifierProvider<JustTakenScans, Map<int, Scan>>(
  JustTakenScans.new,
);

/// The request id is shown only for server failures (5xx), where it helps find the log line.
String? requestIdOf(ApiException failure) =>
    (failure.status ?? 0) >= 500 ? failure.requestId : null;

// ---------- the agreement (screen 42) ----------

class ScanConsentState {
  const ScanConsentState({
    this.consent,
    this.failure,
    this.busy = false,
    this.message,
  });

  /// null until read.
  final ScanConsent? consent;

  /// Reading it failed (and nothing was read before).
  final ApiException? failure;

  /// Agreeing or withdrawing is being sent.
  final bool busy;

  /// A failed answer, shown on the screen.
  final String? message;

  bool get agreed => consent?.agreed ?? false;

  ScanConsentState copyWith({
    ScanConsent? consent,
    ApiException? failure,
    bool clearFailure = false,
    bool? busy,
    String? message,
    bool clearMessage = false,
  }) => ScanConsentState(
    consent: consent ?? this.consent,
    failure: clearFailure ? null : (failure ?? this.failure),
    busy: busy ?? this.busy,
    message: clearMessage ? null : (message ?? this.message),
  );
}

class ScanConsentController extends Notifier<ScanConsentState> {
  @override
  ScanConsentState build() {
    Future.microtask(load);
    return const ScanConsentState();
  }

  ScansRepository get _repository => ref.read(scansRepositoryProvider);

  int _load = 0;

  Future<void> load() async {
    final number = ++_load;
    try {
      final consent = await _repository.consent();
      if (ref.mounted && number == _load) {
        state = state.copyWith(consent: consent, clearFailure: true);
      }
    } on ApiException catch (failure) {
      if (ref.mounted && number == _load) {
        state = state.copyWith(failure: failure);
      }
    }
  }

  /// "I agree": records the agreement to the version shown. True when saved. When the text
  /// changed meanwhile (409 `consent_outdated`), the new text is read and shown with the
  /// server's message: the user must read it before agreeing.
  Future<bool> agree() async {
    final shown = state.consent;
    if (shown == null || state.busy) return false;
    if (shown.agreed) return true;
    state = state.copyWith(busy: true, clearMessage: true);
    try {
      final consent = await _repository.agree(shown.version);
      ++_load; // an older read must not undo the agreement on screen
      if (ref.mounted) state = state.copyWith(consent: consent, busy: false);
      return true;
    } on ApiException catch (failure) {
      if (!ref.mounted) return false;
      state = state.copyWith(busy: false, message: failure.message);
      if (failure.code == 'consent_outdated') await load();
      return false;
    }
  }

  /// No new scans; the scans already taken stay until the user deletes them. True when saved.
  Future<bool> withdraw() async {
    if (state.busy) return false;
    state = state.copyWith(busy: true, clearMessage: true);
    try {
      await _repository.withdraw();
      if (!ref.mounted) return true;
      state = state.copyWith(busy: false);
      await load();
      return true;
    } on ApiException catch (failure) {
      if (ref.mounted) {
        state = state.copyWith(busy: false, message: failure.message);
      }
      return false;
    }
  }

  /// The server refused a scan for lack of agreement (e.g. withdrawn on another phone, or a new
  /// text version): read the agreement again so the screen shows it.
  Future<void> required() => load();
}

final scanConsentProvider =
    NotifierProvider.autoDispose<ScanConsentController, ScanConsentState>(
      ScanConsentController.new,
    );

final privacyNoticeProvider = FutureProvider.autoDispose<PrivacyNotice>(
  (ref) => ref.read(scansRepositoryProvider).privacyNotice(),
  retry: (_, _) => null,
);

// ---------- sending a photo (screens 44-47) ----------

enum ScanPhase {
  /// No photo sent yet.
  idle,

  /// The photo is on its way / being analysed (screen 45).
  sending,

  /// The server's answer: [ScanSendState.result].
  done,

  /// The photo was refused (422 `photo_refused`): [ScanSendState.problems], take another.
  refused,

  /// The agreement is missing (403 `scan_consent_required`): show screen 42, then send the SAME
  /// photo again ([ScanSender.retry]).
  needsConsent,

  /// Nothing came back (no connection, server offline, scans unavailable...): the same photo
  /// can be sent again.
  failed,
}

class ScanSendState {
  const ScanSendState({
    this.phase = ScanPhase.idle,
    this.result,
    this.problems = const [],
    this.failure,
    this.sent = 0,
  });

  final ScanPhase phase;

  /// The share of the photo already sent (0-1) while [ScanPhase.sending]; 1 = the server is
  /// looking at it.
  final double sent;
  final NewScan? result;
  final List<PhotoProblem> problems;
  final ApiException? failure;

  /// The photo kept in memory can be sent again (never for a refused photo: it would be refused
  /// again).
  bool get canRetry =>
      phase == ScanPhase.failed || phase == ScanPhase.needsConsent;
}

class ScanSender extends Notifier<ScanSendState> {
  @override
  ScanSendState build() => const ScanSendState();

  /// The photo being sent, in MEMORY only (never written on the phone), forgotten once the
  /// scan is saved, refused, or the screen is left.
  Uint8List? _photo;

  /// Sends [photo]. A second call while one is on its way does nothing (a double tap sends once).
  Future<void> send(Uint8List photo) async {
    if (state.phase == ScanPhase.sending) return;
    _photo = photo;
    await _send();
  }

  /// Sends the same photo again (after a failure, or after agreeing on screen 42).
  Future<void> retry() async {
    if (state.phase == ScanPhase.sending || !state.canRetry || _photo == null) {
      return;
    }
    await _send();
  }

  /// Back to the camera: the photo is forgotten.
  void reset() {
    if (state.phase == ScanPhase.sending) return;
    _photo = null;
    state = const ScanSendState();
  }

  Future<void> _send() async {
    final photo = _photo!;
    state = const ScanSendState(phase: ScanPhase.sending);
    // taken now: Today and the lists must hear of the scan even if the screen closed meanwhile
    final care = ref.read(careChangedSignalProvider.notifier);
    final scans = ref.read(scansChangedSignalProvider.notifier);
    try {
      final result = await ref
          .read(scansRepositoryProvider)
          .scan(
            photo,
            onSent: (share) {
              if (ref.mounted && state.phase == ScanPhase.sending) {
                state = ScanSendState(phase: ScanPhase.sending, sent: share);
              }
            },
          );
      _photo = null;
      ref.read(justTakenScansProvider.notifier).add(result.scan);
      // new concerns: recommendations, referral and paused steps may have changed
      care.changed();
      scans.changed();
      if (ref.mounted) {
        state = ScanSendState(phase: ScanPhase.done, result: result);
      }
    } on ApiException catch (failure) {
      if (!ref.mounted) return;
      final problems = PhotoProblem.of(failure);
      if (problems.isNotEmpty) {
        _photo = null;
        state = ScanSendState(
          phase: ScanPhase.refused,
          problems: problems,
          failure: failure,
        );
      } else if (failure.code == 'scan_consent_required') {
        state = ScanSendState(phase: ScanPhase.needsConsent, failure: failure);
      } else {
        state = ScanSendState(phase: ScanPhase.failed, failure: failure);
      }
    }
  }
}

final scanSenderProvider =
    NotifierProvider.autoDispose<ScanSender, ScanSendState>(ScanSender.new);

// ---------- the list (screen 49) ----------

class ScansListState {
  const ScansListState({
    this.scans,
    this.nextBeforeId,
    this.failure,
    this.loadingMore = false,
    this.deleting,
    this.message,
  });

  /// null until the first page is read.
  final List<ScanSummary>? scans;
  final int? nextBeforeId;

  /// The first page could not be read.
  final ApiException? failure;
  final bool loadingMore;

  /// The scan being deleted.
  final int? deleting;

  /// A failed delete or page, shown in a snack bar.
  final String? message;

  bool get hasMore => nextBeforeId != null;
}

class ScansListController extends Notifier<ScansListState> {
  @override
  ScansListState build() {
    ref.listen(scansChangedSignalProvider, (_, _) => refresh());
    Future.microtask(refresh);
    return const ScansListState();
  }

  ScansRepository get _repository => ref.read(scansRepositoryProvider);

  int _load = 0;

  /// The first page again (keeps what is shown while it is read).
  Future<void> refresh() async {
    final number = ++_load;
    try {
      final page = await _repository.list();
      if (!ref.mounted || number != _load) return;
      state = ScansListState(
        scans: page.scans,
        nextBeforeId: page.nextBeforeId,
      );
    } on ApiException catch (failure) {
      if (!ref.mounted || number != _load) return;
      state = state.scans == null
          ? ScansListState(failure: failure)
          : ScansListState(
              scans: state.scans,
              nextBeforeId: state.nextBeforeId,
              message: failure.message,
            );
    }
  }

  /// The next older page (scrolled to the end). One at a time.
  Future<void> loadMore() async {
    final before = state.nextBeforeId;
    if (before == null || state.loadingMore) return;
    final number = _load;
    state = ScansListState(
      scans: state.scans,
      nextBeforeId: before,
      loadingMore: true,
    );
    try {
      final page = await _repository.list(beforeId: before);
      if (!ref.mounted || number != _load) return; // refreshed meanwhile
      state = ScansListState(
        scans: [...?state.scans, ...page.scans],
        nextBeforeId: page.nextBeforeId,
      );
    } on ApiException catch (failure) {
      if (!ref.mounted || number != _load) return;
      state = ScansListState(
        scans: state.scans,
        nextBeforeId: before,
        message: failure.message,
      );
    }
  }

  /// Deletes a scan (asked first by the screen). True when gone, also when it was already
  /// deleted (e.g. on another phone).
  Future<bool> delete(int id) async {
    if (state.deleting != null) return false;
    state = ScansListState(
      scans: state.scans,
      nextBeforeId: state.nextBeforeId,
      deleting: id,
    );
    final deleted = await ref.read(scanDeleterProvider).delete(id);
    if (!ref.mounted) return deleted == null;
    state = ScansListState(
      scans: deleted == null
          ? [...?state.scans?.where((s) => s.id != id)]
          : state.scans,
      nextBeforeId: state.nextBeforeId,
      message: deleted?.message,
    );
    return deleted == null;
  }

  void clearMessage() => state = ScansListState(
    scans: state.scans,
    nextBeforeId: state.nextBeforeId,
    loadingMore: state.loadingMore,
    deleting: state.deleting,
  );
}

final scansListProvider =
    NotifierProvider.autoDispose<ScansListController, ScansListState>(
      ScansListController.new,
    );

/// Deleting a scan, shared by the list and the scan's own page. Returns null when the scan is
/// gone (404 `scan_not_found` counts as gone), else the failure.
class ScanDeleter {
  ScanDeleter(this.ref);

  final Ref ref;

  Future<ApiException?> delete(int id) async {
    // taken now: the signals must fire even if the screen closed meanwhile
    final care = ref.read(careChangedSignalProvider.notifier);
    final scans = ref.read(scansChangedSignalProvider.notifier);
    try {
      await ref.read(scansRepositoryProvider).delete(id);
    } on ApiException catch (failure) {
      if (failure.code != 'scan_not_found') return failure;
    }
    // the latest scan decides the concerns: the advice and the referral may change
    care.changed();
    scans.changed();
    return null;
  }
}

final scanDeleterProvider = Provider<ScanDeleter>(ScanDeleter.new);

// ---------- one scan (screens 47, 48, 50) ----------

class ScanDetailState {
  const ScanDetailState({this.scan, this.failure, this.gone = false});

  final Scan? scan;

  /// Reading it failed (and nothing was read before).
  final ApiException? failure;

  /// Deleted (here or on another phone): the screen goes back.
  final bool gone;
}

class ScanDetailController extends Notifier<ScanDetailState> {
  ScanDetailController(this.id);

  final int id;

  @override
  ScanDetailState build() {
    // the scan just taken: shown from the scan's own answer, no request
    final taken = ref.read(justTakenScansProvider)[id];
    if (taken != null) return ScanDetailState(scan: taken);
    Future.microtask(load);
    return const ScanDetailState();
  }

  int _load = 0;

  Future<void> load() async {
    final number = ++_load;
    try {
      final scan = await ref.read(scansRepositoryProvider).get(id);
      if (ref.mounted && number == _load) state = ScanDetailState(scan: scan);
    } on ApiException catch (failure) {
      if (!ref.mounted || number != _load) return;
      if (failure.code == 'scan_not_found') {
        state = const ScanDetailState(gone: true);
      } else if (state.scan == null) {
        state = ScanDetailState(failure: failure);
      }
      // a scan already shown stays: only its photo link may be old
    }
  }

  /// The photo link lasts 10 minutes: before showing the photo again (back to the app, the
  /// picture failed to load), a link about to end is replaced by a new one.
  Future<void> freshPhoto() async {
    final scan = state.scan;
    if (scan == null || scan.photo.usableAt(ref.read(clockProvider)())) return;
    await load();
  }

  /// Deletes this scan (asked first by the screen): null when gone, else the failure.
  Future<ApiException?> delete() async {
    final failure = await ref.read(scanDeleterProvider).delete(id);
    if (failure == null && ref.mounted) {
      state = const ScanDetailState(gone: true);
    }
    return failure;
  }
}

final scanDetailProvider = NotifierProvider.autoDispose
    .family<ScanDetailController, ScanDetailState, int>(
      ScanDetailController.new,
    );

// ---------- progress (screen 51) ----------

final scanProgressProvider = FutureProvider.autoDispose
    .family<ScanProgress, int>((ref, days) {
      ref.watch(scansChangedSignalProvider);
      return ref.read(scansRepositoryProvider).progress(days: days);
    }, retry: (_, _) => null);
