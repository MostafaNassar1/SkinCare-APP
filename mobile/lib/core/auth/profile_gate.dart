import 'dart:async';

import 'package:flutter/foundation.dart';

import '../device/device_time_zone.dart';
import '../network/api_client.dart';
import '../network/api_exception.dart';
import 'session_manager.dart';

enum GateState {
  /// Signed out, or not checked yet.
  idle,

  /// Asking the backend (the splash screen stays).
  loading,

  /// The skin quiz was never taken, or questions were added since (`skin_quiz_up_to_date`).
  needsQuiz,

  /// Into the app.
  ready,
}

/// After every sign-in, asks the backend once whether the skin quiz is up to date
/// (GET /me/profile → skin.skin_quiz_up_to_date) and tells the router.
///
/// Without a connection the user is NOT kept out: the app opens on the tabs and the quiz is asked
/// the next time the profile is read. The server decides; the app hard-codes no quiz version.
///
/// It also keeps the profile's time zone in step with the phone's ([timeZone]): reminders and the
/// 11:00 forecast are sent in that zone, so a user who travels gets them at the right hour.
class ProfileGate extends ChangeNotifier {
  ProfileGate(this._session, this._api, {this.timeZone}) {
    _session.addListener(_onSessionChanged);
    _onSessionChanged();
  }

  final SessionManager _session;
  final ApiClient _api;

  /// null = no sync (unit tests of the gate alone).
  final DeviceTimeZone? timeZone;

  GateState _state = GateState.idle;
  GateState get state => _state;

  /// Bumped on every sign-in / sign-out, so an answer for an older session is ignored.
  int _generation = 0;

  void _onSessionChanged() {
    if (_session.isSignedIn) {
      if (_state == GateState.idle) _load();
    } else if (_state != GateState.idle) {
      _generation += 1;
      _set(GateState.idle);
    }
  }

  Future<void> _load() async {
    final generation = ++_generation;
    _set(GateState.loading);
    GateState next;
    try {
      final profile = await _api.getMap('/me/profile');
      final skin = profile['skin'];
      final upToDate =
          skin is Map<String, dynamic> && skin['skin_quiz_up_to_date'] == true;
      next = upToDate ? GateState.ready : GateState.needsQuiz;
      unawaited(_syncTimeZone(profile['timezone'], generation));
    } on ApiException catch (failure) {
      if (failure.code == 'session_ended' ||
          failure.code == 'account_disabled') {
        return; // signed out: the session already told the router
      }
      // offline or a server problem: open the app anyway
      next = GateState.ready;
    }
    if (generation == _generation && _session.isSignedIn) _set(next);
  }

  /// Sends the phone's zone when it differs from the saved one. Quiet: any failure (offline, a
  /// zone the server does not know) leaves the saved zone, and it is tried again at the next start.
  Future<void> _syncTimeZone(Object? saved, int generation) async {
    final zone = await timeZone?.current();
    if (zone == null || zone == saved) return;
    if (generation != _generation || !_session.isSignedIn) return;
    try {
      await _api.patch('/me/profile', body: {'timezone': zone});
    } on ApiException {
      // the saved zone stays
    }
  }

  /// Called by the skin quiz (Step 6) once the answers are saved.
  void quizCompleted() {
    if (_session.isSignedIn) _set(GateState.ready);
  }

  void _set(GateState state) {
    if (_state == state) return;
    _state = state;
    notifyListeners();
  }

  @override
  void dispose() {
    _session.removeListener(_onSessionChanged);
    super.dispose();
  }
}
