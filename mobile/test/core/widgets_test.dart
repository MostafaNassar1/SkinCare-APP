import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/core/network/api_exception.dart';
import 'package:skincare/core/theme/app_theme.dart';
import 'package:skincare/core/widgets/app_tab_bar.dart';
import 'package:skincare/core/widgets/app_tag.dart';
import 'package:skincare/core/widgets/code_input.dart';
import 'package:skincare/core/widgets/icon_circle.dart';
import 'package:skincare/core/widgets/level_tag.dart';
import 'package:skincare/core/widgets/message_card.dart';
import 'package:skincare/core/widgets/state_views.dart';
import 'package:skincare/core/widgets/tone.dart';

import 'theme_test.dart' show contrast;

Future<void> show(WidgetTester tester, Widget child) {
  return tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: Padding(padding: const EdgeInsets.all(20), child: child),
      ),
    ),
  );
}

int filledDots(WidgetTester tester) => find
    .byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.endsWith('-on'),
    )
    .evaluate()
    .length;

void main() {
  group('tones', () {
    test('every tone is readable: text 4.5:1, icons 3:1 on its background', () {
      for (final tone in Tone.values) {
        expect(
          contrast(tone.foreground, tone.background),
          greaterThanOrEqualTo(4.5),
          reason: '$tone text',
        );
        expect(
          contrast(tone.icon, tone.background),
          greaterThanOrEqualTo(3),
          reason: '$tone icon',
        );
      }
    });
  });

  group('LevelTag', () {
    testWidgets('known levels: dots and the word', (tester) async {
      for (final (level, dots) in [
        ('mild', 1),
        ('moderate', 2),
        ('severe', 3),
      ]) {
        await show(tester, LevelTag(level));
        expect(
          find.text(level[0].toUpperCase() + level.substring(1)),
          findsOneWidget,
        );
        expect(filledDots(tester), dots, reason: level);
      }
    });

    testWidgets(
      'a level the app does not know yet is still shown, without dots',
      (tester) async {
        await show(tester, const LevelTag('very_mild'));

        expect(find.text('Very mild'), findsOneWidget);
        expect(filledDots(tester), 0);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('grows with large text instead of cutting the word', (
      tester,
    ) async {
      Future<double> heightAt(double scale) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(),
            home: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(scale)),
              child: const Scaffold(
                body: Align(
                  alignment: Alignment.topLeft,
                  child: LevelTag('mild'),
                ),
              ),
            ),
          ),
        );
        return tester.getSize(find.byType(LevelTag)).height;
      }

      expect(await heightAt(1), 24, reason: 'normal size unchanged');
      // 12 px text at 200 % is ~32 px tall: a 24 px tag cut it (real run, 2026-12-07)
      expect(await heightAt(2), greaterThan(30));
    });

    testWidgets('screen readers hear the level, not three dots', (
      tester,
    ) async {
      await show(tester, const LevelTag('moderate'));

      expect(find.bySemanticsLabel('Level: Moderate'), findsOneWidget);
    });
  });

  group('MessageCard', () {
    testWidgets('shows the title, message and action', (tester) async {
      var tapped = false;
      await show(
        tester,
        MessageCard(
          kind: MessageKind.alert,
          title: 'Please have this spot checked',
          message: 'See a dermatologist soon.',
          action: FilledButton(
            onPressed: () => tapped = true,
            child: const Text('Find a clinic'),
          ),
        ),
      );

      expect(find.text('Please have this spot checked'), findsOneWidget);
      expect(find.text('See a dermatologist soon.'), findsOneWidget);
      await tester.tap(find.text('Find a clinic'));
      expect(tapped, isTrue);
    });

    test('red is used for alerts only', () {
      for (final kind in MessageKind.values) {
        expect(
          kind.tone == Tone.alert,
          kind == MessageKind.alert,
          reason: '$kind',
        );
      }
    });
  });

  testWidgets('AppTag and IconCircle use their tone', (tester) async {
    await show(
      tester,
      const Row(
        children: [
          AppTag('Top pick', icon: Icons.star_rounded, tone: Tone.peach),
          IconCircle(Icons.spa_rounded),
        ],
      ),
    );

    expect(
      tester.widget<Text>(find.text('Top pick')).style!.color,
      Tone.peach.foreground,
    );
    expect(tester.getSize(find.byType(IconCircle)), const Size(40, 40));
  });

  testWidgets(
    'the bottom bar: the Scan circle sits above its label, every tab has a label',
    (tester) async {
      var tapped = -1;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
            bottomNavigationBar: AppTabBar(
              currentIndex: 0,
              onTap: (i) => tapped = i,
            ),
          ),
        ),
      );

      final circle = tester.getRect(find.byIcon(Icons.photo_camera_rounded));
      final label = tester.getRect(find.text('Scan'));
      expect(circle.bottom, lessThanOrEqualTo(label.top));
      expect((circle.center.dx - label.center.dx).abs(), lessThan(1));
      for (final name in ['Today', 'Calendar', 'Scan', 'Map', 'Profile']) {
        expect(find.text(name), findsOneWidget);
      }
      expect(tester.takeException(), isNull); // no overflow

      await tester.tap(find.byIcon(Icons.photo_camera_rounded));
      expect(tapped, 2);
    },
  );

  testWidgets('with 200 % text a tag grows around its word', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: const Scaffold(
          body: Center(child: AppTag('Automatic', tone: Tone.teal)),
        ),
      ),
    );

    // the height the word needs (a fixed height squeezes its box too, so compare with this)
    final needed = tester
        .renderObject<RenderParagraph>(find.text('Automatic'))
        .getMinIntrinsicHeight(double.infinity);
    expect(
      tester.getSize(find.byType(AppTag)).height,
      greaterThanOrEqualTo(needed),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a long help line under a field wraps instead of ending in …', (
    tester,
  ) async {
    // the test font draws every letter as a wide square: 600 wide gives about 4 lines
    tester.view.physicalSize = const Size(600, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const help = 'Follows your phone. Reminders and the forecast use it.';
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: const Scaffold(
          body: TextField(decoration: InputDecoration(helperText: help)),
        ),
      ),
    );

    final line = tester.renderObject<RenderParagraph>(find.text(help));
    expect(line.didExceedMaxLines, isFalse);
  });

  for (final width in [412.0, 320.0]) {
    testWidgets(
      'the bottom bar at 200 % text on a $width dp phone: one line each, no overflow, Scan under its circle',
      (tester) async {
        tester.view.physicalSize = Size(width, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
            home: Scaffold(
              bottomNavigationBar: AppTabBar(currentIndex: 0, onTap: (_) {}),
            ),
          ),
        );

        expect(tester.takeException(), isNull); // no overflow
        final oneLine = tester.getSize(find.text('Today')).height;
        for (final name in ['Today', 'Calendar', 'Scan', 'Map', 'Profile']) {
          expect(tester.getSize(find.text(name)).height, oneLine, reason: name);
        }
        final circle = tester.getRect(find.byIcon(Icons.photo_camera_rounded));
        expect(
          circle.bottom,
          lessThanOrEqualTo(tester.getRect(find.text('Scan')).top),
        );
        // still larger than normal text: people who need big text get some of it
        expect(
          tester.renderObject<RenderParagraph>(find.text('Map')).textScaler,
          const TextScaler.linear(1.3),
        );
      },
    );
  }

  group('state views', () {
    testWidgets('empty state: title, message and next step', (tester) async {
      await show(
        tester,
        EmptyState(
          icon: Icons.event_available_rounded,
          title: 'No appointments yet',
          message: 'Add one to get reminders.',
          action: FilledButton(
            onPressed: () {},
            child: const Text('Find a clinic'),
          ),
        ),
      );

      expect(find.text('No appointments yet'), findsOneWidget);
      expect(find.text('Find a clinic'), findsOneWidget);
    });

    testWidgets('error state: short reference and Try again', (tester) async {
      var retried = 0;
      await show(
        tester,
        ErrorState(requestId: '4f2a91c0d1e24b7f', onRetry: () => retried++),
      );

      expect(find.text('Something went wrong'), findsOneWidget);
      expect(find.text('Ref. 4f2a91c0'), findsOneWidget);
      await tester.tap(find.text('Try again'));
      expect(retried, 1);
    });

    testWidgets('error state for a failure: server offline', (tester) async {
      await show(
        tester,
        ErrorState.forFailure(
          const ApiException(
            code: ApiException.serverOffline,
            message: "The SkinCare server isn't running right now.",
            status: 404,
            requestId: 'abcdef0123',
          ),
          onRetry: () {},
        ),
      );

      expect(find.text('Server offline'), findsOneWidget);
      expect(
        find.text("The SkinCare server isn't running right now."),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.cloud_off_rounded), findsOneWidget);
      expect(find.textContaining('Ref.'), findsNothing);
      expect(find.text('Try again'), findsOneWidget);
    });

    testWidgets(
      'error state for a failure: a server crash shows its reference',
      (tester) async {
        await show(
          tester,
          ErrorState.forFailure(
            const ApiException(
              code: 'internal_error',
              message: 'Something went wrong. Please try again.',
              status: 500,
              requestId: '4f2a91c0d1e24b7f',
            ),
            onRetry: () {},
          ),
        );

        expect(find.text('Something went wrong'), findsOneWidget);
        expect(find.text('Ref. 4f2a91c0'), findsOneWidget);
      },
    );

    testWidgets('error state without a reference', (tester) async {
      await show(tester, ErrorState(onRetry: () {}));

      expect(find.textContaining('Ref.'), findsNothing);
    });
  });

  group('CodeInput', () {
    Finder field() => find.byKey(const ValueKey('code-field'));

    testWidgets('digits appear in the boxes, completed once at 6', (
      tester,
    ) async {
      final completed = <String>[];
      await show(tester, CodeInput(onCompleted: completed.add));

      await tester.enterText(field(), '4829');
      await tester.pump();
      for (final d in ['4', '8', '2', '9']) {
        expect(find.text(d), findsOneWidget);
      }
      expect(completed, isEmpty);

      await tester.enterText(field(), '482917');
      await tester.pump();
      expect(completed, ['482917']);
    });

    testWidgets('a pasted code keeps only digits, at most 6', (tester) async {
      final changes = <String>[];
      await show(tester, CodeInput(onChanged: changes.add));

      await tester.enterText(field(), 'Code: 731 905 22');
      await tester.pump();

      final value = tester.widget<TextField>(field()).controller!.text;
      expect(value, '731905');
    });

    testWidgets('the boxes turn red on a wrong code', (tester) async {
      await show(tester, const CodeInput(hasError: true));

      final boxes = tester.widgetList<Container>(
        find.descendant(
          of: find.byType(CodeInput),
          matching: find.byType(Container),
        ),
      );
      final borders = boxes
          .map((c) => c.decoration)
          .whereType<BoxDecoration>()
          .map((d) => (d.border as Border?)?.top.color)
          .whereType<Color>()
          .toSet();
      expect(borders, {Tone.alert.foreground});
    });
  });
}
