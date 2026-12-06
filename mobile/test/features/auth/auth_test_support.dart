import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/core/auth/session_manager.dart';
import 'package:skincare/core/auth/token_store.dart';
import 'package:skincare/core/providers.dart';
import 'package:skincare/core/push/push_messaging.dart';
import 'package:skincare/features/auth/data/google_account_picker.dart';

import '../../support/fake_backend.dart';
import '../../support/fake_google.dart';
import '../../support/fake_push.dart';

/// A ProviderContainer wired to a [FakeBackend], phone storage in memory and a clock the test
/// moves by hand.
class AuthHarness {
  /// [overrides]: more replaced providers (e.g. the phone's location in the profile tests).
  AuthHarness({List<Override> overrides = const []}) {
    container = ProviderContainer(
      overrides: [
        tokenStoreProvider.overrideWithValue(store),
        httpAdapterProvider.overrideWithValue(backend),
        googleAccountPickerProvider.overrideWithValue(google),
        pushMessagingProvider.overrideWithValue(push),
        clockProvider.overrideWithValue(() => now),
        ...overrides,
      ],
    );
    addTearDown(container.dispose);
  }

  final backend = FakeBackend();
  final google = FakeGooglePicker();
  final push = FakePush();
  final store = MemoryTokenStore();
  DateTime now = DateTime.utc(2026, 12, 4, 10);
  late final ProviderContainer container;

  SessionManager get session => container.read(sessionProvider);

  /// Keeps an autoDispose provider alive for the whole test.
  T read<T>(ProviderListenable<T> provider) {
    container.listen(provider, (_, _) {});
    return container.read(provider);
  }

  /// The body the app sent with the last request to [route].
  Map<String, dynamic> lastBody(String route) =>
      backend.seen.lastWhere((r) => '${r.method} ${r.path}' == route).body
          as Map<String, dynamic>;
}

/// The backend's answer with a login (UserAuthResponse).
Map<String, Object?> tokens({
  String access = 'access-1',
  String refresh = 'refresh-1',
  int expiresIn = 900,
}) => {
  'access_token': access,
  'refresh_token': refresh,
  'token_type': 'bearer',
  'expires_in': expiresIn,
  'user': {
    'id': 7,
    'full_name': 'Lea',
    'email': 'lea@example.com',
    'email_verified': true,
    'auth_provider': 'email',
    'created_at': '2026-12-04T10:00:00Z',
  },
};

/// The backend's CodeSentResponse.
Map<String, Object?> codeSent({
  String email = 'lea@example.com',
  int resendIn = 60,
}) => {
  'email': email,
  'message': 'We sent a 6-digit code to $email.',
  'code_expires_in': 600,
  'resend_available_in': resendIn,
};
