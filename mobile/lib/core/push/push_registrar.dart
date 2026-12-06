import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/session_manager.dart';
import '../network/api_client.dart';
import '../network/api_exception.dart';
import '../providers.dart';
import 'push_messaging.dart';

/// Keeps the server's list of this phone's push address right (POST /me/devices):
/// - signed in and notifications allowed: the address is sent (after sign-in, when the permission
///   is given, when Firebase changes it, when the user comes back to the app). The server moves an
///   address to the last account that signed in on the phone.
/// - nobody signed in (logout, deleted account, ended session, or the app started signed out): the
///   address is deleted from Firebase. The server's next push to it is answered "not registered"
///   and the server removes the phone itself, so no signed-in request is needed at logout and an
///   offline logout is finished at the next start.
class PushRegistrar {
  PushRegistrar(this._session, this._api, this._push);

  final SessionManager _session;
  final ApiClient _api;
  final PushMessaging _push;

  String? _sentToken; // the address the server has for this login
  SessionStatus? _lastStatus;
  Future<void>? _syncing;
  Future<void> _forgetting = Future.value();
  StreamSubscription<String>? _tokenChanges;
  bool _started = false;

  void start() {
    if (_started) return;
    _started = true;
    _session.addListener(_onSession);
    _tokenChanges = _push.tokenRefreshed.listen((_) {
      _sentToken = null;
      unawaited(sync());
    });
    _onSession();
  }

  void dispose() {
    _session.removeListener(_onSession);
    unawaited(_tokenChanges?.cancel());
  }

  void _onSession() {
    final status = _session.status;
    if (status == _lastStatus) return;
    _lastStatus = status;
    if (status == SessionStatus.signedIn) {
      unawaited(sync());
    } else if (status == SessionStatus.signedOut) {
      _sentToken = null;
      _forgetting = _push.forget();
    }
  }

  /// Sends this phone's address if the server does not have it yet. One at a time; failures are
  /// tried again at the next sync (no message: pushes are a bonus, the inbox has everything).
  Future<void> sync() =>
      _syncing ??= _sync().whenComplete(() => _syncing = null);

  Future<void> _sync() async {
    await _forgetting; // never send an address that is being deleted
    if (!_session.isSignedIn || !await _push.isAllowed()) return;
    final token = await _push.token();
    if (token == null || token == _sentToken || !_session.isSignedIn) return;
    try {
      await _api.post(
        '/me/devices',
        body: {'fcm_token': token, 'platform': 'android'},
      );
      _sentToken = token;
    } on ApiException {
      // offline or refused: next time
    }
  }
}

final pushRegistrarProvider = Provider<PushRegistrar>((ref) {
  final registrar = PushRegistrar(
    ref.watch(sessionProvider),
    ref.watch(apiClientProvider),
    ref.watch(pushMessagingProvider),
  );
  ref.onDispose(registrar.dispose);
  return registrar;
});
