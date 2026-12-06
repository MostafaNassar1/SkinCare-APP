import 'dart:async';

import '../auth/profile_gate.dart';
import '../auth/session_manager.dart';
import 'push_messaging.dart';

/// Opens a tapped notification once the app is ready for it: signed in and past the skin quiz
/// (a tap can start the app, before the saved login is even read). A tap on a phone where nobody
/// is signed in any more is dropped: it belonged to the account that logged out.
class PushTapHandler {
  PushTapHandler(this._session, this._gate, this._push, {required this.open});

  final SessionManager _session;
  final ProfileGate _gate;
  final PushMessaging _push;

  /// Shows the notification (marks it read, opens the inbox).
  final void Function(PushMessage message) open;

  PushMessage? _pending;
  StreamSubscription<PushMessage>? _taps;

  Future<void> start() async {
    _session.addListener(_tryOpen);
    _gate.addListener(_tryOpen);
    _taps = _push.tapped.listen(_onTap);
    final launch = await _push.takeLaunchTap();
    if (launch != null) _onTap(launch);
  }

  void dispose() {
    _session.removeListener(_tryOpen);
    _gate.removeListener(_tryOpen);
    unawaited(_taps?.cancel());
  }

  void _onTap(PushMessage message) {
    _pending = message;
    _tryOpen();
  }

  void _tryOpen() {
    final message = _pending;
    if (message == null) return;
    if (_session.status == SessionStatus.signedOut) {
      _pending = null;
      return;
    }
    if (!_session.isSignedIn || _gate.state != GateState.ready) return;
    _pending = null;
    open(message);
  }
}
