import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/core/theme/app_theme.dart';
import 'package:skincare/features/routine/screens/routine_widgets.dart';

void main() {
  testWidgets('day chips stay small pills in a wide column', (tester) async {
    // The review screen puts the chips in a column that stretches its children: in the real run
    // (2026-12-07) every chip grew to the full width, one day per line.
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: const Scaffold(
          body: SizedBox(
            width: 360,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DayChips(['mon', 'wed', 'fri']),
              ],
            ),
          ),
        ),
      ),
    );

    for (final day in ['Mo', 'Tu', 'We', 'Th', 'Fr', 'Sa', 'Su']) {
      final chip = find
          .ancestor(of: find.text(day), matching: find.byType(Container))
          .first;
      expect(tester.getSize(chip).width, lessThan(60), reason: day);
    }
    // all 7 on one line at normal text size
    expect(
      tester.getTopLeft(find.text('Su')).dy,
      tester.getTopLeft(find.text('Mo')).dy,
    );
  });
}
