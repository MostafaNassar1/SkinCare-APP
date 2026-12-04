import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Where the refresh token is kept between app starts. Only the refresh token: the access token
/// lives in memory and dies with the app (it lasts 15 minutes anyway).
abstract class TokenStore {
  Future<String?> readRefreshToken();
  Future<void> saveRefreshToken(String token);
  Future<void> clear();
}

/// Android: encrypted with AES-GCM, the key protected by the Android Keystore (it never leaves
/// the phone's secure hardware). The app is excluded from backups (Step 1), so the token never
/// travels to Google Drive or a new phone. If the key is ever lost, the storage is reset and the
/// user simply logs in again.
class SecureTokenStore implements TokenStore {
  SecureTokenStore([FlutterSecureStorage? storage])
    : _storage =
          storage ?? const FlutterSecureStorage(aOptions: AndroidOptions());

  static const _key = 'refresh_token';
  final FlutterSecureStorage _storage;

  @override
  Future<String?> readRefreshToken() => _storage.read(key: _key);

  @override
  Future<void> saveRefreshToken(String token) =>
      _storage.write(key: _key, value: token);

  @override
  Future<void> clear() => _storage.delete(key: _key);
}

/// For tests (and nothing else).
class MemoryTokenStore implements TokenStore {
  MemoryTokenStore([this.token]);

  String? token;

  @override
  Future<String?> readRefreshToken() async => token;

  @override
  Future<void> saveRefreshToken(String token) async => this.token = token;

  @override
  Future<void> clear() async => token = null;
}
