import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'core/push/push_messaging.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Firebase for push notifications; without it (no Google services) the app runs without pushes
  await FirebasePushMessaging.instance.start();
  // the fonts' licences (SIL OFL 1.1) must travel with them, and the photos are credited: all of
  // them appear on the app's licences page
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      'Figtree font',
    ], await rootBundle.loadString('assets/fonts/OFL.txt'));
    yield LicenseEntryWithLineBreaks([
      'Lora font',
    ], await rootBundle.loadString('assets/fonts/Lora-OFL.txt'));
    yield LicenseEntryWithLineBreaks([
      'Photos (Unsplash License)',
    ], await rootBundle.loadString('assets/photos/CREDITS.md'));
  });
  runApp(const ProviderScope(child: SkinCareApp()));
}
