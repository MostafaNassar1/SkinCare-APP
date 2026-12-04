import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../../../core/config/app_config.dart';

/// Google's side of "Continue with Google": the phone's own account sheet, which returns an ID
/// token signed by Google. The backend checks that token (POST /auth/google); the app never sees
/// a Google password. An interface, so tests use a fake instead of Google.
abstract class GoogleAccountPicker {
  /// The ID token of the account the user chose, or null if they closed the sheet.
  /// Throws [GooglePickerException] when Google sign-in cannot work on this phone.
  Future<String?> pickIdToken();

  /// Forgets the chosen account in the app, so the sheet asks again next time (at logout).
  Future<void> signOut();
}

/// Google sign-in cannot run (not set up in this build, no Google services, no internet...).
class GooglePickerException implements Exception {
  const GooglePickerException(this.message);

  /// For the user.
  final String message;

  @override
  String toString() => 'GooglePickerException($message)';
}

/// The real picker: the google_sign_in plugin (Android Credential Manager).
class PluginGoogleAccountPicker implements GoogleAccountPicker {
  PluginGoogleAccountPicker(this._serverClientId);

  final String _serverClientId;
  Future<void>? _ready;

  GoogleSignIn get _google => GoogleSignIn.instance;

  Future<void> _init() => _ready ??= _google.initialize(
    // the backend's Web client: Google writes it in the token as the audience
    serverClientId: _serverClientId,
  );

  @override
  Future<String?> pickIdToken() async {
    if (_serverClientId.isEmpty) {
      throw const GooglePickerException(
        'Google sign-in is not set up in this version of the app.',
      );
    }
    try {
      await _init();
      final account = await _google.authenticate();
      final token = account.authentication.idToken;
      if (token == null) throw const GooglePickerException(_failed);
      return token;
    } on GoogleSignInException catch (error) {
      switch (error.code) {
        case GoogleSignInExceptionCode.canceled:
          return null; // the user closed the sheet: not an error
        case GoogleSignInExceptionCode.clientConfigurationError:
        case GoogleSignInExceptionCode.providerConfigurationError:
          throw const GooglePickerException(
            'Google sign-in is not available on this phone right now. '
            'You can sign up with your email instead.',
          );
        default:
          throw const GooglePickerException(_failed);
      }
    }
  }

  @override
  Future<void> signOut() async {
    if (_serverClientId.isEmpty) return;
    try {
      await _init();
      await _google.signOut();
    } on Exception {
      // nothing to forget, or no Google services: the app's own logout is what matters
    }
  }

  static const _failed = 'Google sign-in failed. Please try again.';
}

final googleAccountPickerProvider = Provider<GoogleAccountPicker>(
  (ref) => PluginGoogleAccountPicker(AppConfig.googleServerClientId),
);
