import 'package:dio/dio.dart';

import '../network/api_client.dart';
import '../network/api_exception.dart';
import 'session_manager.dart';

/// Adds the login to every request, and renews it when it runs out.
///
/// - Signed in: the access token goes in `Authorization: Bearer ...`, refreshed 30 s before it
///   expires. Signed out: requests go without it (login, sign-up and the public lists).
/// - A 401 with the code `unauthorized` (the access token was refused) triggers ONE refresh and
///   ONE retry of the request. Any other 401, e.g. `invalid_credentials` on the login screen, is
///   just an answer for the screen.
/// - 403 `account_disabled` from any request signs the user out.
/// - A request marked [publicKey] (the account calls: login, sign-up, codes, logout) is left alone:
///   no token, no refresh, no sign-out. Logout needs this: renewing the session on the way would
///   replace the very refresh token the logout is cancelling, leaving the new one alive.
class AuthInterceptor extends Interceptor {
  AuthInterceptor(this._session, this._dio);

  final SessionManager _session;

  /// The Dio this interceptor is attached to, used to send the retried request.
  final Dio _dio;

  static const _retriedKey = 'auth_retried';

  /// `Options(extra: {AuthInterceptor.publicKey: true})`: see the class comment.
  static const publicKey = publicRequest;

  @override
  Future<void> onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    if (!_session.isSignedIn || options.extra[publicKey] == true) {
      return handler.next(options);
    }
    try {
      final token = await _session.validAccessToken();
      options.headers['Authorization'] = 'Bearer $token';
      handler.next(options);
    } on ApiException catch (failure) {
      handler.reject(_asDioError(options, failure));
    }
  }

  @override
  Future<void> onError(
    DioException err,
    ErrorInterceptorHandler handler,
  ) async {
    final response = err.response;
    if (response == null || err.requestOptions.extra[publicKey] == true) {
      return handler.next(err);
    }
    final failure = ApiException.fromResponse(response);

    if (failure.code == 'account_disabled') {
      await _session.signOutLocally(SignOutReason.disabled);
      return handler.next(err);
    }
    final options = err.requestOptions;
    final canRetry =
        failure.code == 'unauthorized' &&
        _session.isSignedIn &&
        options.extra[_retriedKey] != true;
    if (!canRetry) return handler.next(err);

    try {
      // another request may already have refreshed since this one left: only refresh when this
      // request carried the current token
      final sent = options.headers['Authorization'];
      final current = _session.accessToken;
      final token = (current != null && sent != 'Bearer $current')
          ? current
          : await _session.refresh();
      final retry = options.copyWith(
        headers: {...options.headers, 'Authorization': 'Bearer $token'},
      )..extra[_retriedKey] = true;
      handler.resolve(await _dio.fetch<Object?>(retry));
    } on ApiException catch (refreshFailure) {
      handler.next(_asDioError(options, refreshFailure));
    } on DioException catch (retryFailure) {
      handler.next(retryFailure);
    }
  }

  /// Carries an [ApiException] through Dio; ApiClient turns it back into the same exception.
  static DioException _asDioError(
    RequestOptions options,
    ApiException failure,
  ) => DioException(
    requestOptions: options,
    error: failure,
    type: DioExceptionType.unknown,
  );
}
