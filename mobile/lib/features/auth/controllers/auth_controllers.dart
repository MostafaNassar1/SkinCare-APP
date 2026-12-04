import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/providers.dart';
import '../data/auth_repository.dart';
import '../data/google_account_picker.dart';
import 'auth_form.dart';

/// The controllers of the account screens: they check the form, call [AuthRepository], and turn
/// failures into [AuthFormState] messages. Screens only draw the state and move on when told.
/// Signing in needs no navigation here: the router follows the session (Routes.appRedirect).

/// An account waiting for its emailed code: kept IN MEMORY only, between the sign-up / login
/// screen and the code screen (the backend wants the password again with the code, so a code
/// alone can never take over an account). Never saved on the phone.
class PendingAccount {
  const PendingAccount({
    required this.email,
    required this.password,
    required this.resendIn,
    this.notice,
    this.codeExpiresIn,
  });

  final String email;
  final String password;

  /// How long the emailed code works (unknown when no new code could be sent).
  final Duration? codeExpiresIn;

  /// "Resend code" stays off for this long.
  final Duration resendIn;

  /// Shown at the top of the code screen, e.g. "We sent a 6-digit code to ...".
  final String? notice;
}

// ---------------------------------------------------------------- sign up

class RegisterController extends Notifier<AuthFormState> {
  @override
  AuthFormState build() => const AuthFormState();

  void edited(String field) {
    if (state.hasErrors) state = state.edited(field);
  }

  /// The account to verify, or null (the state then holds the messages).
  Future<PendingAccount?> submit({
    required String fullName,
    required String email,
    required String password,
  }) async {
    if (state.busy) return null;
    final checked = AuthFormState.invalid({
      AuthField.fullName: AuthRules.name(fullName),
      AuthField.email: AuthRules.email(email),
      AuthField.password: AuthRules.newPassword(password),
    });
    if (checked.hasErrors) {
      state = checked;
      return null;
    }

    state = state.asBusy();
    try {
      final sent = await ref
          .read(authRepositoryProvider)
          .register(
            fullName: fullName.trim(),
            email: email.trim(),
            password: password,
          );
      if (!ref.mounted) return null;
      state = const AuthFormState();
      return PendingAccount(
        email: sent.email, // as the server stored it (lower case)
        password: password,
        resendIn: sent.resendAvailableIn,
        notice: sent.message,
        codeExpiresIn: sent.codeExpiresIn,
      );
    } on ApiException catch (failure) {
      if (ref.mounted) state = formErrorFor(failure);
      return null;
    }
  }
}

final registerControllerProvider =
    NotifierProvider.autoDispose<RegisterController, AuthFormState>(
      RegisterController.new,
    );

// ---------------------------------------------------------------- log in

sealed class LoginResult {
  const LoginResult();
}

/// Logged in: the router takes over.
class LoggedIn extends LoginResult {
  const LoggedIn();
}

/// The email was never verified: go to the code screen with this account.
class NeedsCode extends LoginResult {
  const NeedsCode(this.account);
  final PendingAccount account;
}

/// Not logged in: the state holds the messages.
class LoginFailed extends LoginResult {
  const LoginFailed();
}

class LoginController extends Notifier<AuthFormState> {
  @override
  AuthFormState build() => const AuthFormState();

  void edited(String field) {
    if (state.hasErrors) state = state.edited(field);
  }

  Future<LoginResult> submit({
    required String email,
    required String password,
  }) async {
    if (state.busy) return const LoginFailed();
    final checked = AuthFormState.invalid({
      AuthField.email: AuthRules.filled(email, AuthRules.emailMessage),
      AuthField.password: AuthRules.filled(password, 'Enter your password.'),
    });
    if (checked.hasErrors) {
      state = checked;
      return const LoginFailed();
    }

    state = state.asBusy();
    final auth = ref.read(authRepositoryProvider);
    try {
      await auth.login(email: email.trim(), password: password);
      if (ref.mounted) state = const AuthFormState();
      return const LoggedIn();
    } on ApiException catch (failure) {
      if (failure.code == 'email_not_verified') {
        // the password was right: send a fresh code (the old one may have expired)
        final account = await _codeFor(auth, email.trim(), password);
        if (ref.mounted) state = const AuthFormState();
        return NeedsCode(account);
      }
      if (ref.mounted) state = formErrorFor(failure);
      return const LoginFailed();
    }
  }

  /// A fresh code for an unverified account. If one was sent moments ago the user is simply
  /// asked to use it; with no connection the code screen still opens (an earlier code may work).
  Future<PendingAccount> _codeFor(
    AuthRepository auth,
    String email,
    String password,
  ) async {
    try {
      final sent = await auth.resendCode(email: email, password: password);
      return PendingAccount(
        email: sent.email,
        password: password,
        resendIn: sent.resendAvailableIn,
        notice: 'Please verify your email first. ${sent.message}',
        codeExpiresIn: sent.codeExpiresIn,
      );
    } on ApiException catch (failure) {
      final wait = failure.detail('retry_after');
      return PendingAccount(
        email: email,
        password: password,
        resendIn: Duration(seconds: wait is int ? wait : 0),
        notice: failure.code == 'code_recently_sent'
            ? 'Please verify your email first: use the code we just sent to $email.'
            : 'Please verify your email first: enter the code we sent to $email.',
      );
    }
  }
}

final loginControllerProvider =
    NotifierProvider.autoDispose<LoginController, AuthFormState>(
      LoginController.new,
    );

// ---------------------------------------------------------------- the code screen

class CodeState {
  const CodeState({
    this.form = const AuthFormState(),
    this.resendAt,
    this.resending = false,
    this.notice,
  });

  final AuthFormState form;

  /// "Resend code" is on from this moment (null = now).
  final DateTime? resendAt;
  final bool resending;

  /// Good news for the user ("We sent a new code to ..."); errors go in [form].
  final String? notice;

  CodeState copyWith({
    AuthFormState? form,
    DateTime? resendAt,
    bool? resending,
    String? notice,
  }) => CodeState(
    form: form ?? this.form,
    resendAt: resendAt ?? this.resendAt,
    resending: resending ?? this.resending,
    notice: notice ?? this.notice,
  );
}

/// Seconds until "Resend code" is on (0 = on). The screen redraws every second to count down.
int secondsUntil(DateTime? moment, DateTime now) {
  if (moment == null) return 0;
  final left = moment.difference(now);
  // rounded up: "1 s" is shown until the button is really on
  return left <= Duration.zero ? 0 : (left.inMilliseconds / 1000).ceil();
}

enum VerifyResult {
  /// Verified and logged in: the router takes over.
  signedIn,

  /// Verified already (e.g. on another phone): log in normally.
  alreadyVerified,

  failed,
}

class VerifyEmailController extends Notifier<CodeState> {
  VerifyEmailController(this.account);

  final PendingAccount account;

  void edited(String field) {
    if (state.form.hasErrors) {
      state = state.copyWith(form: state.form.edited(field));
    }
  }

  @override
  CodeState build() => CodeState(
    resendAt: ref.read(clockProvider)().add(account.resendIn),
    notice: account.notice,
  );

  Future<VerifyResult> verify(String code) async {
    if (state.form.busy) return VerifyResult.failed;
    final problem = AuthRules.code(code);
    if (problem != null) {
      state = state.copyWith(
        form: AuthFormState(fieldErrors: {AuthField.code: problem}),
      );
      return VerifyResult.failed;
    }

    state = state.copyWith(form: const AuthFormState(busy: true));
    try {
      await ref
          .read(authRepositoryProvider)
          .verifyEmail(
            email: account.email,
            password: account.password,
            code: code.trim(),
          );
      return VerifyResult.signedIn;
    } on ApiException catch (failure) {
      if (!ref.mounted) return VerifyResult.failed;
      if (failure.code == 'already_verified') {
        state = state.copyWith(form: const AuthFormState());
        return VerifyResult.alreadyVerified;
      }
      state = state.copyWith(form: formErrorFor(failure));
      return VerifyResult.failed;
    }
  }

  /// null when sent (or refused: see the state); [VerifyResult.alreadyVerified] → log in.
  Future<VerifyResult?> resend() async {
    final now = ref.read(clockProvider)();
    if (state.resending || secondsUntil(state.resendAt, now) > 0) return null;

    state = state.copyWith(resending: true, form: const AuthFormState());
    try {
      final sent = await ref
          .read(authRepositoryProvider)
          .resendCode(email: account.email, password: account.password);
      if (!ref.mounted) return null;
      state = CodeState(
        resendAt: ref.read(clockProvider)().add(sent.resendAvailableIn),
        notice: 'We sent a new code to ${sent.email}.',
      );
    } on ApiException catch (failure) {
      if (!ref.mounted) return null;
      if (failure.code == 'already_verified') {
        state = state.copyWith(resending: false);
        return VerifyResult.alreadyVerified;
      }
      final wait = failure.detail('retry_after');
      state = state.copyWith(
        resending: false,
        form: formErrorFor(failure),
        resendAt: wait is int
            ? ref.read(clockProvider)().add(Duration(seconds: wait))
            : null,
      );
    }
    return null;
  }
}

/// One per pending account (the same object travels from the form to the code screen).
final verifyEmailControllerProvider = NotifierProvider.autoDispose
    .family<VerifyEmailController, CodeState, PendingAccount>(
      VerifyEmailController.new,
    );

// ---------------------------------------------------------------- forgot / reset password

class ForgotPasswordController extends Notifier<AuthFormState> {
  @override
  AuthFormState build() => const AuthFormState();

  void edited(String field) {
    if (state.hasErrors) state = state.edited(field);
  }

  /// The email to reset (trimmed), or null. The answer is the same whether or not the email has
  /// an account, so the next screen never says "account not found".
  Future<String?> submit(String email) async {
    if (state.busy) return null;
    final problem = AuthRules.email(email);
    if (problem != null) {
      state = AuthFormState(fieldErrors: {AuthField.email: problem});
      return null;
    }
    state = state.asBusy();
    try {
      await ref
          .read(authRepositoryProvider)
          .forgotPassword(email: email.trim());
      if (ref.mounted) state = const AuthFormState();
      return email.trim();
    } on ApiException catch (failure) {
      if (ref.mounted) state = formErrorFor(failure);
      return null;
    }
  }
}

final forgotPasswordControllerProvider =
    NotifierProvider.autoDispose<ForgotPasswordController, AuthFormState>(
      ForgotPasswordController.new,
    );

/// The backend's wait between two codes (email_code_resend_seconds). Forgot-password does not
/// say it (its answer never changes), and a too-early request silently sends nothing, so the app
/// waits the same time before offering "Resend code".
const resetResendWait = Duration(seconds: 60);

class ResetPasswordController extends Notifier<CodeState> {
  ResetPasswordController(this.email);

  final String email;

  void edited(String field) {
    if (state.form.hasErrors) {
      state = state.copyWith(form: state.form.edited(field));
    }
  }

  @override
  CodeState build() => CodeState(
    resendAt: ref.read(clockProvider)().add(resetResendWait),
    notice: 'If an account exists for $email, we sent it a 6-digit code.',
  );

  /// true = new password saved and logged in (every other device is logged out).
  Future<bool> reset({
    required String code,
    required String newPassword,
  }) async {
    if (state.form.busy) return false;
    final checked = AuthFormState.invalid({
      AuthField.code: AuthRules.code(code),
      AuthField.newPassword: AuthRules.newPassword(newPassword),
    });
    if (checked.hasErrors) {
      state = state.copyWith(form: checked);
      return false;
    }

    state = state.copyWith(form: const AuthFormState(busy: true));
    try {
      await ref
          .read(authRepositoryProvider)
          .resetPassword(
            email: email,
            code: code.trim(),
            newPassword: newPassword,
          );
      return true;
    } on ApiException catch (failure) {
      if (ref.mounted) state = state.copyWith(form: formErrorFor(failure));
      return false;
    }
  }

  Future<void> resend() async {
    final now = ref.read(clockProvider)();
    if (state.resending || secondsUntil(state.resendAt, now) > 0) return;
    state = state.copyWith(resending: true, form: const AuthFormState());
    try {
      await ref.read(authRepositoryProvider).forgotPassword(email: email);
      if (!ref.mounted) return;
      state = CodeState(
        resendAt: ref.read(clockProvider)().add(resetResendWait),
        notice: 'If an account exists for $email, we sent it a new code.',
      );
    } on ApiException catch (failure) {
      if (ref.mounted) {
        state = state.copyWith(resending: false, form: formErrorFor(failure));
      }
    }
  }
}

final resetPasswordControllerProvider = NotifierProvider.autoDispose
    .family<ResetPasswordController, CodeState, String>(
      ResetPasswordController.new,
    );

// ---------------------------------------------------------------- continue with Google

class GoogleSignInController extends Notifier<AuthFormState> {
  @override
  AuthFormState build() => const AuthFormState();

  /// true = logged in (the router moves on: the quiz for a new account, else the tabs).
  /// Closing Google's sheet is not an error: nothing is shown.
  Future<bool> signIn() async {
    if (state.busy) return false;
    state = state.asBusy();
    try {
      final idToken = await ref.read(googleAccountPickerProvider).pickIdToken();
      if (idToken == null) {
        if (ref.mounted) state = const AuthFormState();
        return false;
      }
      await ref.read(authRepositoryProvider).google(idToken);
      if (ref.mounted) state = const AuthFormState();
      return true;
    } on GooglePickerException catch (failure) {
      if (ref.mounted) state = AuthFormState(message: failure.message);
      return false;
    } on ApiException catch (failure) {
      if (ref.mounted) state = googleErrorFor(failure);
      return false;
    }
  }

  /// The message has been shown (e.g. in a snack bar).
  void dismiss() {
    if (!state.busy) state = const AuthFormState();
  }
}

/// The backend's Google answers (app/services/google_auth_service.py and
/// controllers/google_auth_controller.py) in words for the user.
AuthFormState googleErrorFor(ApiException failure) => switch (failure.code) {
  'google_account_mismatch' => const AuthFormState(
    message:
        'This email is already linked to a different Google account. Use that '
        'Google account, or log in with your email and password.',
  ),
  'google_email_not_verified' => const AuthFormState(
    message:
        "This Google account's email is not verified, so it can't be used here. "
        'You can sign up with your email instead.',
  ),
  'invalid_google_token' => const AuthFormState(
    message: 'Google sign-in failed. Please try again.',
  ),
  _ => formErrorFor(failure),
};

final googleSignInControllerProvider =
    NotifierProvider.autoDispose<GoogleSignInController, AuthFormState>(
      GoogleSignInController.new,
    );
