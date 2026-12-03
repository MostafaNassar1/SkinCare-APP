import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/app.dart';
import 'package:skincare/core/network/backend_status.dart';
import 'package:skincare/core/theme/app_theme.dart';
import 'package:skincare/features/dev/design_gallery_screen.dart';

import '../app_test.dart' show ScriptedChecker;

void main() {
  testWidgets(
    'every building block fits on a small phone (360 x 640), top to bottom',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(theme: buildAppTheme(), home: const DesignGalleryScreen()),
      );
      await tester.pumpAndSettle();

      // a level the app does not know yet is drawn too (checked on the way down: the list
      // only builds the rows that are on screen)
      await tester.dragUntilVisible(
        find.text('New level from server'),
        find.byType(ListView),
        const Offset(0, -200),
      );
      expect(find.text('New level from server'), findsOneWidget);

      await tester.dragUntilVisible(
        find.text('Show a bottom sheet'),
        find.byType(ListView),
        const Offset(0, -300),
      );
      expect(tester.takeException(), isNull); // no overflow anywhere
    },
  );

  testWidgets('the gallery opens from the connection screen in debug builds', (
    tester,
  ) async {
    await tester.pumpWidget(
      SkinCareApp(checker: ScriptedChecker([BackendStatus.connected])),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Design gallery'));
    await tester.pumpAndSettle();

    expect(find.byType(DesignGalleryScreen), findsOneWidget);
  });
}
