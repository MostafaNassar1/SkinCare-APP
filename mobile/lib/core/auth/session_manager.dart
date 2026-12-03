import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../network/api_exception.dart';
import 'token_store.dart';

enum SessionStatus {
  /// Still reading the saved login (the splash screen).
  unknown,
  signedIn,
  signedOut,
}

/// Why the user was signed out: the app says something different for each.
enum SignOutReason { none, userChoice, expired, disabled }

/// Tokens as the backend gives them (POST /auth/login, verify-email, google, refresh...).
class TokenPair {
  const TokenPair({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresIn,
  });

  factory TokenPair.fromJson(Map<String, dynamic> json) {
    final access = json['access_token'],
        refresh = json['refresh_token'],
        expires = json['expires_in'];
    if (access is! String || refresh is! String || expires is! int) {
      throw const ApiException(
        code: ApiException.unexpectedResponse,
        message: 'Something went wrong. Please try again.',
      );
    }
    return TokenPair(
      accessToken: access,
      refreshToken: refresh,
      expiresIn: expires,
    );
  }

  final String accessToken;
  final String refreshToken;

  /// Seconds the access token lives (900 = 15 minutes).
  final int expiresIn;
}

/// The login of this phone (Phase 4 plan, "tokens"):
/// - the refresh token is kept in [TokenStore] (encrypted), the access token only in memory;
/// - one refresh at a time: requests that need a new token while a refresh runs wait for it;
/// - the new refresh token is saved BEFORE it is used, so a crash can never leave the phone with
///   only the old one (which the backend would treat as stolen);
/// - only an ended session (`invalid_refresh_token`) or a disabled account signs the user out; no
///   connection, a timeout or a server error keep the session.
class SessionManager extends ChangeNotifier {
  SessionManager({
    required this._store,
    required this._refreshDio,
    DateTime Function()? clock,
  }) : _now = clock ?? DateTime.now;

  final TokenStore _store;

  /// A Dio WITHOUT the auth interceptor: a refresh must never wait for itself.
  final Dio _refreshDio;
  final DateTime Function() _now;

  /// Refresh this long before the access token expires, so a request does not fail first.
  static const earlyRefresh = Duration(seconds: 30);

  SessionStatus _status = SessionStatus.unknown;
  SignOutReason _reason = SignOutReason.none;
  String? _accessToken;
  DateTime? _accessExpiresAt;
  String? _refreshToken;
  Future<String>? _refreshing;

  SessionStatus get status => _status;
  SignOutReason get signOutReason => _reason;
  bool get isSignedIn => _status == SessionStatus.signedIn;
  String? get accessToken => _accessToken;

  /// True when the access token is missing or about to expire.
  bool get needsRefresh =>
      _accessToken == null ||
      _accessExpiresAt == null ||
      !_now().isBefore(_accessExpiresAt!.subtract(earlyRefresh));

  /// At app start: signed in if a refresh token was saved. The access token is fetched by the
  /// first request that needs it (works offline: the app still opens on its saved data).
  Future<void> restore() async {
    _refreshToken = await _store.readRefreshToken();
    _set(
      _refreshToken == null ? SessionStatus.signedOut : SessionStatus.signedIn,
    );
  }

  /// After login, email verification, Google sign-in or a password reset.
  Future<void> signIn(TokenPair tokens) async {
    await _store.saveRefreshToken(
      tokens.refreshToken,
    ); // saved before anything uses it
    _refreshToken = tokens.refreshToken;
    _useAccessToken(tokens);
    _reason = SignOutReason.none;
    _set(SessionStatus.signedIn);
  }

  /// A valid access token, refreshing first when needed. Several callers at once share ONE
  /// refresh (the backend would treat a second use of the same refresh token as theft).
  Future<String> validAccessToken() async {
    if (!needsRefresh) return _accessToken!;
    return refresh();
  }

  /// Exchange the refresh token for a new pair (POST /auth/refresh), once for all callers.
  Future<String> refresh() =>
      _refreshing ??= _refresh().whenComplete(() => _refreshing = null);

  Future<String> _refresh() async {
    final token = _refreshToken;
    if (token == null) throw sessionEnded;
    final Response<Object?> response;
    try {
      response = await _refreshDio.post<Object?>(
        '/auth/refresh',
        data: {'refresh_token': token},
      );
    } on DioException catch (error) {
      final failure = ApiException.fromDio(error);
      if (failure.code == 'invalid_refresh_token') {
        await signOutLocally(SignOutReason.expired);
        throw sessionEnded;
      }
      if (failure.code == 'account_disabled') {
        await signOutLocally(SignOutReason.disabled);
      }
      // no connection or a server error: keep the session, the request can be tried again (if the
      // answer was lost, the backend accepts the same refresh token again for 30 seconds)
      throw failure;
    }
    final data = response.data;
    if (data is! Map<String, dynamic>) {
      throw const ApiException(
        code: ApiException.unexpectedResponse,
        message: 'Something went wrong. Please try again.',
      );
    }
    final tokens = TokenPair.fromJson(data);
    if (_refreshToken != token) {
      // signed out (or signed in again) while this refresh was on its way: throw it away
      throw sessionEnded;
    }
    await _store.saveRefreshToken(
      tokens.refreshToken,
    ); // before the new access token is used
    _refreshToken = tokens.refreshToken;
    _useAccessToken(tokens);
    return tokens.accessToken;
  }

  /// Forget the login on this phone. Always works, even offline (the server side of a logout,
  /// POST /auth/logout and the push device, is done by the auth feature before calling this).
  Future<void> signOutLocally([
    SignOutReason reason = SignOutReason.userChoice,
  ]) async {
    _refreshToken = null;
    _accessToken = null;
    _accessExpiresAt = null;
    _reason = reason;
    await _store.clear();
    _set(SessionStatus.signedOut);
  }

  /// The refresh token, for POST /auth/logout (which revokes it on the server).
  String? get refreshTokenForLogout => _refreshToken;

  static const sessionEnded = ApiException(
    code: 'session_ended',
    message: 'Your session has ended. Please log in again.',
    status: 401,
  );

  void _useAccessToken(TokenPair tokens) {
    _accessToken = tokens.accessToken;
    _accessExpiresAt = _now().add(Duration(seconds: tokens.expiresIn));
  }

  void _set(SessionStatus status) {
    _status = status;
    notifyListeners();
  }
}
