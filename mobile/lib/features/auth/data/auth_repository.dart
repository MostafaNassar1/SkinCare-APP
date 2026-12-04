import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/session_manager.dart';
import '../../../core/network/api_client.dart';
import '../../../core/providers.dart';
import 'google_account_picker.dart';

/// The backend's answer when a 6-digit code was emailed (sign-up, "Resend code").
class CodeSent {
  const CodeSent({
    required this.email,
    required this.message,
    required this.codeExpiresIn,
    required this.resendAvailableIn,
  });

  factory CodeSent.fromJson(Json json) => CodeSent(
    email: json['email'] as String,
    message: json['message'] as String,
    codeExpiresIn: Duration(seconds: (json['code_expires_in'] as num).toInt()),
    resendAvailableIn: Duration(
      seconds: (json['resend_available_in'] as num).toInt(),
    ),
  );

  final String email;
  final String message;
  final Duration codeExpiresIn;

  /// "Resend code" stays off until then.
  final Duration resendAvailableIn;
}

/// Every account call of the email sign-up and login (backend: app/routes/auth_routes.py).
/// Failures come out as ApiException; the controllers turn them into messages.
///
/// All of them are PUBLIC requests: they never carry or renew the login (see AuthInterceptor).
class AuthRepository {
  AuthRepository(this._api, this._session, this._google);

  final ApiClient _api;
  final SessionManager _session;
  final GoogleAccountPicker _google;

  /// Creates an UNVERIFIED account and emails a code. No login yet.
  Future<CodeSent> register({
    required String fullName,
    required String email,
    required String password,
  }) async => CodeSent.fromJson(
    (await _api.post(
      '/auth/register',
      body: {'full_name': fullName, 'email': email, 'password': password},
      public: true,
    ))!,
  );

  /// The code from the email (+ the same email and password: the code alone is not enough) →
  /// verified and logged in.
  Future<void> verifyEmail({
    required String email,
    required String password,
    required String code,
  }) => _signInWith('/auth/verify-email', {
    'email': email,
    'password': password,
    'code': code,
  });

  Future<CodeSent> resendCode({
    required String email,
    required String password,
  }) async => CodeSent.fromJson(
    (await _api.post(
      '/auth/resend-verification',
      body: {'email': email, 'password': password},
      public: true,
    ))!,
  );

  /// 403 `email_not_verified` for an account whose code was never entered.
  Future<void> login({required String email, required String password}) =>
      _signInWith('/auth/login', {'email': email, 'password': password});

  /// Always the same answer, whether or not the email has an account (never reveals it).
  Future<void> forgotPassword({required String email}) async {
    await _api.post(
      '/auth/forgot-password',
      body: {'email': email},
      public: true,
    );
  }

  /// New password from the emailed code: every other device is logged out, this one logged in.
  Future<void> resetPassword({
    required String email,
    required String code,
    required String newPassword,
  }) => _signInWith('/auth/reset-password', {
    'email': email,
    'code': code,
    'new_password': newPassword,
  });

  /// Forgets the login on this phone FIRST (instant, works offline, and nothing can renew the
  /// session in the meantime), then asks the server to cancel the refresh token. If that request
  /// fails (no internet), the token simply runs out on the server (30 days); the phone has
  /// forgotten it either way.
  Future<void> logout() async {
    final refreshToken = _session.refreshTokenForLogout;
    await _session.signOutLocally();
    // so "Continue with Google" shows the account sheet again (another account may be chosen)
    await _google.signOut();
    if (refreshToken == null) return;
    try {
      await _api.post(
        '/auth/logout',
        body: {'refresh_token': refreshToken},
        public: true,
      );
    } on Exception {
      // already signed out on the phone; nothing for the user to do
    }
  }

  /// "Continue with Google": Google's ID token → logged in (new account, existing account, or a
  /// password account linked: the backend decides, see google_auth_controller.py). Returns
  /// whether the account is new to the app. Throws ApiException like the other calls.
  Future<bool> google(String idToken) async {
    final answer = await _api.post(
      '/auth/google',
      body: {'id_token': idToken},
      public: true,
    );
    await _session.signIn(TokenPair.fromJson(answer!));
    return answer['is_new_user'] == true;
  }

  Future<void> _signInWith(String path, Json body) async {
    final answer = await _api.post(path, body: body, public: true);
    // the refresh token is saved on the phone before the app uses the login
    await _session.signIn(TokenPair.fromJson(answer!));
  }
}

final authRepositoryProvider = Provider<AuthRepository>(
  (ref) => AuthRepository(
    ref.watch(apiClientProvider),
    ref.watch(sessionProvider),
    ref.watch(googleAccountPickerProvider),
  ),
);
