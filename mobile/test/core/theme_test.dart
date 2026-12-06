import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/core/theme/app_colors.dart';
import 'package:skincare/core/theme/app_theme.dart';

/// WCAG 2 contrast ratio between two opaque colours.
double contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  final theme = buildAppTheme();

  test('every text colour is readable (WCAG AA, at least 4.5:1)', () {
    // [text colour, background it is used on]
    final pairs = <String, (Color, Color)>{
      'ink on white': (AppColors.ink, AppColors.surface),
      'ink on background': (AppColors.ink, AppColors.background),
      'muted on white': (AppColors.muted, AppColors.surface),
      'muted on background': (AppColors.muted, AppColors.background),
      'teal links on white': (AppColors.teal, AppColors.surface),
      'teal links on background': (AppColors.teal, AppColors.background),
      'white on teal buttons': (Colors.white, AppColors.teal),
      'white on alert buttons': (Colors.white, AppColors.alert),
      'alert on its soft card': (AppColors.alert, AppColors.alertSoft),
      'warn on its soft card': (AppColors.warn, AppColors.warnSoft),
      'success on its soft card': (AppColors.success, AppColors.successSoft),
      'teal dark on mist': (AppColors.tealDark, AppColors.mist),
      'muted on mist (unread notifications)': (AppColors.muted, AppColors.mist),
      'ink on mist (unread notifications)': (AppColors.ink, AppColors.mist),
      'Top pick text on peach': (AppColors.peachText, AppColors.peachSoft),
      'ink on peach dots': (AppColors.ink, AppColors.peach),
    };
    for (final MapEntry(key: name, value: (fg, bg)) in pairs.entries) {
      expect(contrast(fg, bg), greaterThanOrEqualTo(4.5), reason: name);
    }
  });

  test('the peach accent is too light for text, so no text style uses it', () {
    expect(contrast(AppColors.peach, AppColors.surface), lessThan(4.5));
    final styles = theme.textTheme;
    for (final style in [
      styles.headlineMedium,
      styles.titleLarge,
      styles.titleMedium,
      styles.titleSmall,
      styles.bodyLarge,
      styles.bodyMedium,
      styles.bodySmall,
      styles.labelLarge,
      styles.labelMedium,
      styles.labelSmall,
    ]) {
      expect(style!.color, isNot(AppColors.peach));
    }
  });

  test('the design: Figtree, teal, cloud background, alert red as the error colour', () {
    expect(theme.textTheme.bodyLarge!.fontFamily, 'Figtree');
    expect(theme.colorScheme.primary, AppColors.teal);
    expect(theme.scaffoldBackgroundColor, AppColors.background);
    expect(theme.colorScheme.error, AppColors.alert);
    expect(theme.brightness, Brightness.light);
  });

  test('text sizes of the deck (slide 5)', () {
    final t = theme.textTheme;
    // titles in the Lora serif (design v2), everything else in Figtree
    expect(t.headlineLarge!.fontFamily, 'Lora');
    expect(t.headlineMedium!.fontFamily, 'Lora');
    expect(t.headlineMedium!.fontSize, 28);
    expect(t.titleLarge!.fontFamily, 'Figtree');
    expect(t.titleLarge!.fontSize, 20);
    expect(t.titleMedium!.fontSize, 16);
    expect(t.bodyLarge!.fontSize, 15);
    expect(t.bodyMedium!.fontSize, 13);
    expect(t.labelSmall!.fontSize, 11.5);
  });

  testWidgets('buttons are 52 px tall (easy to tap)', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Column(
            children: [
              FilledButton(onPressed: () {}, child: const Text('Primary')),
              OutlinedButton(onPressed: () {}, child: const Text('Secondary')),
            ],
          ),
        ),
      ),
    );

    expect(tester.getSize(find.byType(FilledButton)).height, 52);
    expect(tester.getSize(find.byType(OutlinedButton)).height, 52);
  });

  testWidgets('our extra colours are reachable from any screen', (
    tester,
  ) async {
    late AppPalette palette;
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Builder(
          builder: (context) {
            palette = AppPalette.of(context);
            return const SizedBox();
          },
        ),
      ),
    );

    expect(palette.warn, AppColors.warn);
    expect(palette.alertSoft, AppColors.alertSoft);
  });

  testWidgets('a ticked chip has white text on teal (readable), others ink', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Row(
            children: [
              FilterChip(
                label: const Text('On'),
                selected: true,
                onSelected: (_) {},
              ),
              FilterChip(
                label: const Text('Off'),
                selected: false,
                onSelected: (_) {},
              ),
            ],
          ),
        ),
      ),
    );

    Color? colourOf(String label) => tester
        .renderObject<RenderParagraph>(find.text(label))
        .text
        .style
        ?.color;

    expect(colourOf('On'), Colors.white);
    expect(contrast(Colors.white, AppColors.teal), greaterThanOrEqualTo(4.5));
    expect(colourOf('Off'), AppColors.ink);
  });
}
