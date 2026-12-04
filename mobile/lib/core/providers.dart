import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'auth/auth_interceptor.dart';
import 'auth/session_manager.dart';
import 'auth/token_store.dart';
import 'config/app_config.dart';
import 'network/api_client.dart';

/// The shared building blocks, one of each for the whole app. Tests override [tokenStoreProvider]
/// and [httpAdapterProvider] to run without a phone's storage or a network.

final tokenStoreProvider = Provider<TokenStore>((ref) => SecureTokenStore());

/// null = the real network.
final httpAdapterProvider = Provider<HttpClientAdapter?>((ref) => null);

Dio _dio(Ref ref) {
  final dio = createDio(AppConfig.apiBaseUrl);
  final adapter = ref.watch(httpAdapterProvider);
  if (adapter != null) dio.httpClientAdapter = adapter;
  return dio;
}

/// The login of this phone. It is a ChangeNotifier: the router listens to it (Part 3.3).
final sessionProvider = Provider<SessionManager>((ref) {
  final session = SessionManager(
    store: ref.watch(tokenStoreProvider),
    refreshDio: _dio(ref),
  );
  ref.onDispose(session.dispose);
  return session;
});

final apiClientProvider = Provider<ApiClient>((ref) {
  final dio = _dio(ref);
  dio.interceptors.add(AuthInterceptor(ref.watch(sessionProvider), dio));
  return ApiClient(dio);
});

/// "Now", replaceable in tests (countdowns, e.g. "Resend code in 42 s").
final clockProvider = Provider<DateTime Function()>((ref) => DateTime.now);
