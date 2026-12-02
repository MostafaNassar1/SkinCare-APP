import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/core/config/app_config.dart';

void main() {
  test('debug builds may use plain http to the laptop only', () {
    for (final url in [
      'http://127.0.0.1:8000',
      'http://localhost:8000',
      'http://10.0.2.2:8000',
    ]) {
      expect(checkBaseUrl(url, isRelease: false), url);
    }
    expect(
      () => checkBaseUrl('http://192.168.1.20:8000', isRelease: false),
      throwsArgumentError,
    );
    expect(
      () => checkBaseUrl('http://api.example.org', isRelease: false),
      throwsArgumentError,
    );
  });

  test('release builds use https only', () {
    expect(
      () => checkBaseUrl('http://127.0.0.1:8000', isRelease: true),
      throwsArgumentError,
    );
    expect(
      checkBaseUrl('https://api.example.org', isRelease: true),
      'https://api.example.org',
    );
  });

  test('a trailing slash is removed', () {
    expect(
      checkBaseUrl('https://api.example.org/', isRelease: true),
      'https://api.example.org',
    );
  });

  test('anything that is not an http(s) address is refused', () {
    for (final url in [
      '',
      'api.example.org',
      'ftp://api.example.org',
      'https://',
    ]) {
      expect(
        () => checkBaseUrl(url, isRelease: false),
        throwsArgumentError,
        reason: url,
      );
    }
  });

  test('the default address is the laptop through adb reverse', () {
    expect(AppConfig.apiBaseUrl, 'http://127.0.0.1:8000');
  });
}
