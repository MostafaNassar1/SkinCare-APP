import 'dart:convert';

import '../../../core/network/api_exception.dart';

/// The fields of the account screens, named as the backend names them (so a server validation
/// error lands under the right box).
abstract final class AuthField {
  static const fullName = 'full_name';
  static const email = 'email';
  static const password = 'password';
  static const newPassword = 'new_password';
  static const code = 'code';
}

/// The same rules as the backend (app/schemas/auth.py), checked on the phone first so most
/// mistakes are shown at once, without a request. The server still checks everything.
abstract final class AuthRules {
  static const passwordMinLength = 8;
  static const passwordMaxBytes = 72; // bcrypt's limit
  static const nameMaxLength = 150;
  static const emailMaxLength = 255;

  // deliberately loose: the server (and the email itself) decide; this only catches typos
  static final _email = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');
  static final _code = RegExp(r'^\d{6}$');

  static const nameMessage = 'Enter your name.';
  static const emailMessage = 'Enter a valid email address.';
  static const passwordShort = 'Use at least $passwordMinLength characters.';
  static const passwordLong = 'This password is too long.';
  static const codeMessage = 'Enter the 6-digit code from the email.';

  static String? name(String value) {
    final name = value.trim();
    if (name.isEmpty) return nameMessage;
    if (name.length > nameMaxLength) return 'This name is too long.';
    return null;
  }

  static String? email(String value) {
    final email = value.trim();
    if (email.length > emailMaxLength || !_email.hasMatch(email)) {
      return emailMessage;
    }
    return null;
  }

  /// A NEW password (sign-up, reset). Spaces count: passwords are never trimmed.
  static String? newPassword(String value) {
    if (value.length < passwordMinLength) return passwordShort;
    if (utf8.encode(value).length > passwordMaxBytes) return passwordLong;
    return null;
  }

  /// The login form only checks that something was typed: anything else gets the server's
  /// "Incorrect email or password", so the app never hints which part was wrong.
  static String? filled(String value, String message) =>
      value.trim().isEmpty ? message : null;

  static String? code(String value) =>
      _code.hasMatch(value.trim()) ? null : codeMessage;
}

/// What an account screen shows: a busy button, messages under fields, a message for the form.
class AuthFormState {
  const AuthFormState({
    this.busy = false,
    this.fieldErrors = const {},
    this.message,
    this.requestId,
  });

  final bool busy;

  /// Field name ([AuthField]) → message shown under that box.
  final Map<String, String> fieldErrors;

  /// A message for the whole form (wrong login, no internet...).
  final String? message;

  /// Shown with server failures (5xx), so the request can be found in the log.
  final String? requestId;

  bool get hasErrors => fieldErrors.isNotEmpty || message != null;

  AuthFormState asBusy() => const AuthFormState(busy: true);

  /// The user changed [field]: its message, and the form's, have done their job.
  AuthFormState edited(String field) => AuthFormState(
    busy: busy,
    fieldErrors: {
      for (final MapEntry(:key, :value) in fieldErrors.entries)
        if (key != field) key: value,
    },
  );

  static AuthFormState invalid(Map<String, String?> checks) => AuthFormState(
    fieldErrors: {
      for (final MapEntry(:key, :value) in checks.entries) key: ?value,
    },
  );
}

/// Turns a backend failure into what the form shows. Decided on the error CODE only, never on
/// the text. Unknown codes show the server's own message (it is written for people).
AuthFormState formErrorFor(ApiException failure) {
  String? field;
  String text = failure.message;

  switch (failure.code) {
    case 'validation_error':
      return _validationErrors(failure);
    case 'email_taken':
      field = AuthField.email;
      text = 'An account with this email already exists. Log in instead.';
    case 'email_undeliverable':
      field = AuthField.email;
      text = "This email address can't receive emails. Please check it.";
    case 'invalid_credentials':
      text = 'Incorrect email or password.';
    case 'invalid_code':
      field = AuthField.code;
      text = wrongCodeMessage(failure.detail('attempts_left'));
    case 'code_expired':
      field = AuthField.code;
      text = 'This code has expired. Ask for a new one.';
    case 'code_recently_sent':
      text = waitMessage(failure.detail('retry_after'));
  }

  final serverFault = (failure.status ?? 0) >= 500;
  return field != null
      ? AuthFormState(fieldErrors: {field: text})
      : AuthFormState(
          message: text,
          requestId: serverFault ? failure.requestId : null,
        );
}

String wrongCodeMessage(Object? attemptsLeft) {
  if (attemptsLeft is! int) return 'Incorrect code.';
  if (attemptsLeft <= 0) return 'Incorrect code. Ask for a new one.';
  return 'Incorrect code. $attemptsLeft '
      '${attemptsLeft == 1 ? 'try' : 'tries'} left.';
}

String waitMessage(Object? seconds) => seconds is int
    ? 'Please wait $seconds seconds before asking for a new code.'
    : 'Please wait a moment before asking for a new code.';

/// The backend's 422 list `[{field, message, type}]` → our own wording under each box (the
/// server's wording is pydantic's, written for developers).
AuthFormState _validationErrors(ApiException failure) {
  const wording = {
    AuthField.fullName: AuthRules.nameMessage,
    AuthField.email: AuthRules.emailMessage,
    AuthField.password: AuthRules.passwordShort,
    AuthField.newPassword: AuthRules.passwordShort,
    AuthField.code: AuthRules.codeMessage,
  };
  final fields = <String, String>{};
  final details = failure.details;
  if (details is List) {
    for (final item in details) {
      if (item is! Map<String, dynamic>) continue;
      final field = item['field'];
      if (field is! String || !wording.containsKey(field)) continue;
      final tooLong =
          '${item['type']}'.contains('too_long') ||
          '${item['message']}'.contains('bytes');
      fields[field] =
          tooLong &&
              (field == AuthField.password || field == AuthField.newPassword)
          ? AuthRules.passwordLong
          : wording[field]!;
    }
  }
  return fields.isEmpty
      ? const AuthFormState(
          message: 'Some fields are invalid. Please check them.',
        )
      : AuthFormState(fieldErrors: fields);
}
