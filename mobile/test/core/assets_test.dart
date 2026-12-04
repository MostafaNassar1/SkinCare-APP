import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/core/theme/app_images.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('every photo the app uses is bundled', () async {
    for (final path in AppImages.all) {
      final data = await rootBundle.load(path);
      expect(data.lengthInBytes, greaterThan(1000), reason: path);
    }
  });

  test('every photo is credited, and only photos the app has', () async {
    final credits = await rootBundle.loadString('assets/photos/CREDITS.md');
    for (final path in AppImages.all) {
      final file = path.split('/').last;
      expect(
        credits,
        contains('$file - '),
        reason: '$file must be in CREDITS.md',
      );
    }
    final credited = RegExp(
      r'^(\S+\.webp) - ',
      multiLine: true,
    ).allMatches(credits).map((m) => m[1]).toSet();
    expect(credited, AppImages.all.map((p) => p.split('/').last).toSet());
    expect(credits, contains('Unsplash License'));
  });

  test('the fonts travel with their licences', () async {
    expect(
      await rootBundle.loadString('assets/fonts/OFL.txt'),
      contains('Open Font License'),
    );
    expect(
      await rootBundle.loadString('assets/fonts/Lora-OFL.txt'),
      contains('Open Font License'),
    );
  });
}
