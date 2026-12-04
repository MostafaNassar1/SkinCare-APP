import 'package:flutter/foundation.dart';

/// Where the backend is. Set at build time, never written in the code:
///   flutter run --dart-define=API_BASE_URL=https://api.example.org
/// The default suits development: the phone's 127.0.0.1:8000 is the laptop's port 8000 through
/// `adb reverse tcp:8000 tcp:8000` (USB phone or emulator), so no port is opened on the network.
class AppConfig {
  AppConfig._();

  static const String _defaultBaseUrl = 'http://127.0.0.1:8000';

  /// The backend's Google "Web" client ID (backend GOOGLE_CLIENT_IDS): Google writes it as the
  /// audience of the ID tokens, which is what the backend checks. A client ID is public (it ships
  /// inside every app that uses Google sign-in); only a client SECRET is private, and none is used.
  /// The Android client (package + signing fingerprint) is registered in the same Google Cloud
  /// project; nothing of it is needed here. Empty = the Google button explains it is not set up.
  static const String googleServerClientId = String.fromEnvironment(
    'GOOGLE_SERVER_CLIENT_ID',
    defaultValue: '234927050582-sa712agtprbdgkjjhnmg1nss3cfeo059.apps.googleusercontent.com',
  );

  static final String apiBaseUrl = checkBaseUrl(
    const String.fromEnvironment('API_BASE_URL', defaultValue: _defaultBaseUrl),
    isRelease: kReleaseMode,
  );
}

/// Refuses an address the app must never use. Plain http would send passwords and login tokens
/// readable by anyone on the network, so it is accepted only in debug builds and only for the
/// laptop (Android's own rule, in src/debug, says the same: the two protect each other).
String checkBaseUrl(String value, {required bool isRelease}) {
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.host.isEmpty ||
      !(uri.isScheme('https') || uri.isScheme('http'))) {
    throw ArgumentError.value(
      value,
      'API_BASE_URL',
      'must be an http(s) address',
    );
  }
  if (uri.isScheme('http')) {
    const laptop = {'127.0.0.1', 'localhost', '10.0.2.2'};
    if (isRelease || !laptop.contains(uri.host)) {
      throw ArgumentError.value(
        value,
        'API_BASE_URL',
        'plain http is only for the laptop in debug builds; use https',
      );
    }
  }
  // no trailing slash, so paths can be added as '$apiBaseUrl/health'
  return value.endsWith('/') ? value.substring(0, value.length - 1) : value;
}
