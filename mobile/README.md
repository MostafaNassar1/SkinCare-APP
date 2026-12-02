# SkinCare mobile app (Flutter, Android)

Phase 4-6 of the Final Year Project. The app talks only to the SkinCare backend (`../backend`).

## Requirements
- Flutter **3.47.9** (stable), Dart 3.13.7: `C:\flutter\3.47.9\flutter\bin` on PATH.
- Android SDK with platform 36/37, NDK 28.2.13676358, Java from Android Studio (`flutter config --jdk-dir`).
- Android only. iOS would need a Mac and a paid Apple account for push (future work).

## Run
```
flutter pub get
flutter run          # on the emulator or a phone connected by USB
flutter test
flutter analyze
```

## Structure
```
lib/
  main.dart            starts the app
  app.dart             root widget (theme, router)
  core/                shared: config, API client, errors, token storage, theme, router, widgets
  features/<area>/     auth, onboarding, profile, notifications, (routine, map, scan later)
    data/              models + repository (calls the API)
    controllers/       state and logic (Riverpod)
    screens/           UI only
```
Same idea as the backend layers: screen -> controller -> repository -> API client. A feature never
imports another feature's screens. The app hard-codes no skin concern, level or quiz question: they
come from the server.

## Android build settings (and why)
- `compileSdk = 37`, core library desugaring, `android.suppressUnsupportedCompileSdk=37`: needed by
  flutter_local_notifications, permission_handler and androidx.core 1.19. Phones from Android 7 work.
- Backups off (`allowBackup`, `data_extraction_rules.xml`): a login must never travel in a backup.
- Secrets never committed: `google-services.json`, signing keys (`*.jks`, `key.properties`).
