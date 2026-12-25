import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/features/today/screens/today_more_screens.dart';
import 'package:skincare/features/today/screens/today_screen.dart';
import 'package:skincare/features/today/screens/today_widgets.dart';

import '../../support/fake_backend.dart';
import '../../support/profile_answers.dart';
import '../../support/routine_answers.dart';
import '../../support/today_answers.dart';
import '../routine/routine_screens_test.dart' show openToday, tap;

/// Today with [todayJson]'s steps; [before] adds answers (they replace the defaults).
Future<FakeBackend> openTodayWithRoutine(
  WidgetTester tester, {
  void Function(FakeBackend backend)? before,
  Map<String, Object?>? forecast,
}) => openToday(
  tester,
  routine: todayJson(),
  before: (backend) {
    backend.answers['GET /me/skin-forecast'] = [
      FakeAnswer(200, forecast ?? forecastJson()),
    ];
    backend.answers['GET /me/location'] = [
      const FakeAnswer(200, savedLocation),
    ];
    before?.call(backend);
  },
);

Finder row(int id) => find.byKey(ValueKey('step-$id'));

/// Scrolls the list of the screen on top ([on]; Today by default) until [target] is built.
Future<void> scrollTo(
  WidgetTester tester,
  Finder target, {
  Type on = TodayScreen,
}) async {
  await tester.scrollUntilVisible(
    target,
    300,
    scrollable: find
        .descendant(of: find.byType(on), matching: find.byType(Scrollable))
        .first,
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'Today: greeting, streak, progress, real reminder times, forecast',
    (tester) async {
      await openTodayWithRoutine(tester);

      expect(
        find.text('Monday 7 December'),
        findsOneWidget,
      ); // the server's today
      expect(find.textContaining(', Aya'), findsOneWidget);
      expect(find.text('2 days'), findsOneWidget);
      expect(find.text('0 of 2 steps done'), findsOneWidget);
      expect(find.text('Morning routine'), findsOneWidget);
      // the 12-hour clock of the time sheet (real phone, 2026-12-25)
      expect(find.text('8:00 AM'), findsOneWidget);
      expect(find.text('Evening routine'), findsOneWidget);
      expect(find.text('9:00 PM'), findsOneWidget);
      expect(find.text('Skin forecast'), findsOneWidget);
      expect(find.text('11:00 AM'), findsOneWidget);
      // each time on its own line under its name (real run 2.4: the time broke off the line)
      expect(
        tester.getTopLeft(find.text('8:00 AM')).dy,
        greaterThan(tester.getBottomLeft(find.text('Morning routine')).dy - 1),
      );
      // the streak pill is a real button for screen readers (real run 2.4: it had no tap)
      expect(
        tester.getSemantics(find.byType(StreakPill)),
        isSemantics(isButton: true, hasTapAction: true),
      );
      // ...and only the streak: the greeting is not read as part of the button
      expect(
        tester.getSemantics(find.byType(StreakPill)).label,
        startsWith('Streak:'),
      );
      expect(find.byType(MoodCard), findsOneWidget);
      await scrollTo(tester, find.text('Hot, humid and strong sun'));
      expect(find.text('Blot at midday.'), findsOneWidget);
    },
  );

  testWidgets('each step says what it is: paused, waiting, not today', (
    tester,
  ) async {
    await openTodayWithRoutine(tester);
    await scrollTo(tester, row(5));

    expect(find.text('Retinol · paused', skipOffstage: false), findsOneWidget);
    expect(
      find.text('Serum · waiting for the product', skipOffstage: false),
      findsOneWidget,
    );
    expect(
      find.text('Moisturize · not today', skipOffstage: false),
      findsOneWidget,
    );
    expect(find.text('I have it now', skipOffstage: false), findsOneWidget);
  });

  testWidgets('a tick: waits for the server, then struck through and counted', (
    tester,
  ) async {
    final backend = await openTodayWithRoutine(
      tester,
      before: (backend) => backend.on(
        'POST /me/routine/steps/1/log',
        FakeAnswer(
          200,
          stepLoggedJson(todayJson(cleanseDone: true)),
          {},
          const Duration(milliseconds: 300),
        ),
      ),
    );
    await scrollTo(tester, row(1));

    await tester.tap(row(1));
    await tester.pump(const Duration(milliseconds: 50));
    // on its way: a spinner, not yet a tick
    expect(
      find.descendant(
        of: row(1),
        matching: find.byType(CircularProgressIndicator),
      ),
      findsOneWidget,
    );
    await tester.tap(row(1)); // a second tap while waiting does nothing
    await tester.pumpAndSettle();

    expect(backend.count('POST /me/routine/steps/1/log'), 1);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    final name = tester.widget<Text>(
      find.descendant(of: row(1), matching: find.text('Gentle Gel')),
    );
    expect(name.style!.decoration, TextDecoration.lineThrough);
    await tester.scrollUntilVisible(
      find.text('1 of 2 steps done'),
      -300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('1 of 2 steps done'), findsOneWidget);
  });

  testWidgets('a refused tick: the server\'s words, the step as it was', (
    tester,
  ) async {
    await openTodayWithRoutine(
      tester,
      before: (backend) => backend.on(
        'POST /me/routine/steps/1/log',
        FakeAnswer(
          409,
          errorBody('step_paused', 'This step is paused until you choose.'),
        ),
      ),
    );
    await scrollTo(tester, row(1));

    await tester.tap(row(1));
    await tester.pumpAndSettle();

    expect(find.text('This step is paused until you choose.'), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsNothing);
  });

  testWidgets('new badges: one window after another (27)', (tester) async {
    await openTodayWithRoutine(
      tester,
      before: (backend) => backend.on(
        'POST /me/routine/steps/1/log',
        FakeAnswer(
          200,
          stepLoggedJson(
            todayJson(cleanseDone: true),
            newAchievements: [
              newAchievementJson(
                2,
                '3-Day Streak',
                earnedText: 'You completed your routine 3 days in a row.',
              ),
              newAchievementJson(
                5,
                'Consistent Care',
                criteriaType: 'routine_adherence',
                criteriaValue: 20,
                earnedText: "You've ticked 20 routine steps.",
              ),
            ],
          ),
        ),
      ),
    );
    await scrollTo(tester, row(1));
    await tester.tap(row(1));
    await tester.pumpAndSettle();

    expect(find.text('New badge'), findsOneWidget);
    expect(find.text('3-Day Streak'), findsOneWidget);
    // what was done, from the server; never the goal as an order (the student's choice, 2.4)
    expect(
      find.text('You completed your routine 3 days in a row.'),
      findsOneWidget,
    );
    expect(find.text('Log your routine 3 days in a row.'), findsNothing);
    await tester.tap(find.text('Great!'));
    await tester.pumpAndSettle();
    expect(find.text('Consistent Care'), findsOneWidget);
    await tester.tap(find.text('Great!'));
    await tester.pumpAndSettle();
    expect(find.text('New badge'), findsNothing);
  });

  testWidgets('"I have it now" tells the server, then the step can be ticked', (
    tester,
  ) async {
    final backend = await openTodayWithRoutine(
      tester,
      before: (backend) => backend.on(
        'POST /me/routine/steps/3/product-ready',
        FakeAnswer(
          200,
          routineDayJson(evening: [routineStepJson(3, 'evening', 5, 'Serum')]),
        ),
      ),
    );
    await scrollTo(tester, find.text('I have it now'));

    await tester.tap(find.text('I have it now'));
    await tester.pumpAndSettle();

    expect(backend.count('POST /me/routine/steps/3/product-ready'), 1);
    expect(find.text('I have it now'), findsNothing);
    expect(find.text('Serum'), findsOneWidget);
  });

  testWidgets(
    'the forecast (29): numbers, advice, sunscreen, switch, attribution',
    (tester) async {
      await openTodayWithRoutine(tester);
      await scrollTo(tester, find.text('Hot, humid and strong sun'));
      await tester.tap(find.text('Hot, humid and strong sun'));
      await tester.pumpAndSettle();

      expect(find.byType(ForecastScreen), findsOneWidget);
      expect(find.text('31°'), findsOneWidget);
      expect(find.text('82%'), findsOneWidget);
      expect(find.text('8'), findsOneWidget);
      // no air-quality answer that day: the wind instead
      expect(find.text('Wind km/h'), findsOneWidget);
      expect(find.text('Blot at midday.'), findsOneWidget);
      expect(find.text('Wear sunscreen.'), findsOneWidget);
      expect(find.text('Daily forecast at 11:00'), findsOneWidget);
      expect(find.text('Weather data by Open-Meteo.com'), findsOneWidget);
    },
  );

  testWidgets('no forecast yet: no location says so, with a button', (
    tester,
  ) async {
    await openTodayWithRoutine(
      tester,
      forecast: forecastJson(made: false, hasLocation: false),
      before: (backend) => backend.answers['GET /me/location'] = [
        const FakeAnswer(200, noLocation),
      ],
    );
    await tap(tester, 'Your skin forecast');

    expect(find.text('No location saved yet'), findsOneWidget);
    expect(find.text('Use my location'), findsOneWidget);
    expect(find.text('Weather data by Open-Meteo.com'), findsNothing);
  });

  testWidgets(
    'streak and badges (28): earned with its date, others with progress',
    (tester) async {
      await openTodayWithRoutine(
        tester,
        before: (backend) => backend.on(
          'GET /me/achievements',
          FakeAnswer(200, [
            myAchievementJson(
              2,
              '3-Day Streak',
              criteriaValue: 3,
              progress: 3,
              earnedAt: '2026-12-01T10:00:00Z',
            ),
            myAchievementJson(3, '7-Day Streak', progress: 2),
          ]),
        ),
      );
      await tester.tap(find.text('2 days'));
      await tester.pumpAndSettle();

      expect(find.byType(StreakBadgesScreen), findsOneWidget);
      expect(find.text('days in a row'), findsOneWidget);
      expect(find.text('longest streak'), findsOneWidget);
      expect(find.text('Earned 1 Dec'), findsOneWidget);
      expect(find.text('2 of 7 days'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
    },
  );

  testWidgets('skin tips (30) from the server', (tester) async {
    await openTodayWithRoutine(
      tester,
      before: (backend) =>
          backend.on('GET /skin-tips', const FakeAnswer(200, skinTipsJson)),
    );
    await tap(tester, 'Skin tips');

    expect(find.byType(SkinTipsScreen), findsOneWidget);
    expect(find.text('Sunscreen'), findsOneWidget);
    expect(find.text('every morning'), findsOneWidget);
    expect(find.text('Even on cloudy days.'), findsOneWidget);
  });

  testWidgets(
    'the laptop server is off: Today says so, never "tell us the code"',
    (tester) async {
      await openToday(
        tester,
        before: (backend) {
          backend.serve('GET /me/routine', (_) => ngrokEndpointOffline);
        },
      );

      expect(find.text('Server offline'), findsOneWidget);
      expect(find.textContaining("isn't running"), findsOneWidget);
      expect(find.textContaining('tell us the code'), findsNothing);
      expect(find.textContaining('Ref.'), findsNothing);
      expect(find.text('Try again'), findsOneWidget);
    },
  );

  testWidgets('Today without a routine: "Get your routine"', (tester) async {
    await openToday(tester);

    expect(find.text('Get your routine'), findsOneWidget);
    expect(find.byType(TodayBanner), findsNothing);
  });

  for (final (size, scale) in [
    (const Size(360, 640), 1.0),
    (const Size(360, 640), 2.0),
    (const Size(640, 360), 1.0), // landscape
    (const Size(640, 360), 2.0),
  ]) {
    testWidgets(
      'Today, 28, 29 and 30 fit a ${size.width.toInt()} x ${size.height.toInt()} screen, text x$scale',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        await openTodayWithRoutine(
          tester,
          before: (backend) => backend
            ..on(
              'GET /me/achievements',
              FakeAnswer(200, [
                myAchievementJson(3, '7-Day Streak', progress: 2),
                myAchievementJson(4, '30-Day Streak', criteriaValue: 30),
                myAchievementJson(5, 'Consistent Care', criteriaValue: 20),
              ]),
            )
            ..on('GET /skin-tips', const FakeAnswer(200, skinTipsJson)),
        );
        expect(tester.takeException(), isNull, reason: 'Today top');
        // the whole of Today can be scrolled to, down to its last link
        await scrollTo(tester, find.text('Your skin today'));
        expect(tester.takeException(), isNull, reason: 'Today steps');

        await tester.tap(find.text('Streak and badges'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '28');
        await scrollTo(
          tester,
          find.text('Consistent Care'),
          on: StreakBadgesScreen,
        );
        await tester.pageBack();
        await tester.pumpAndSettle();

        await tester.tap(find.text('Skin tips'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '30');
        await tester.pageBack();
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.text('Hot, humid and strong sun'),
          -300,
          scrollable: find.byType(Scrollable).first,
        );
        // fully in view: a card stopped at the bottom edge sits under the tab bar
        await tester.ensureVisible(find.text('Hot, humid and strong sun'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Hot, humid and strong sun'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '29');
        await scrollTo(
          tester,
          find.text('Weather data by Open-Meteo.com'),
          on: ForecastScreen,
        );
      },
    );
  }

  testWidgets('a step row is one checkbox for screen readers', (tester) async {
    final semantics = tester.ensureSemantics();
    await openTodayWithRoutine(tester);
    await scrollTo(tester, row(1));

    expect(
      tester.getSemantics(row(1)),
      matchesSemantics(
        label: 'Cleanse\nGentle Gel',
        hasCheckedState: true,
        isChecked: false,
        hasEnabledState: true,
        isEnabled: true,
        hasTapAction: true,
        isFocusable: true,
        hasFocusAction: true,
      ),
    );
    semantics.dispose();
  });

  testWidgets(
    'cells side by side at normal text, one above the other at 200 %',
    (tester) async {
      Future<bool> sideBySide(double scale) async {
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(scale)),
              child: const Scaffold(
                body: SizedBox(
                  width: 340,
                  child: GridRows(
                    minCellWidth: 160,
                    children: [Text('first'), Text('second')],
                  ),
                ),
              ),
            ),
          ),
        );
        return tester.getTopLeft(find.text('first')).dy ==
            tester.getTopLeft(find.text('second')).dy;
      }

      expect(await sideBySide(1), isTrue);
      expect(await sideBySide(2), isFalse);
    },
  );

  test('"0 of 1 scan", "3 of 7 days" (real run 2.4: "0 of 1 scans")', () {
    expect(achievementUnit('scans_completed', 1), ' scan');
    expect(achievementUnit('scans_completed', 10), ' scans');
    expect(achievementUnit('streak_days', 7), ' days');
    expect(achievementUnit('something_new', 5), '');
  });

  testWidgets('a long air word stays on one line in its tile (real run 2.4)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await openTodayWithRoutine(
      tester,
      forecast: forecastJson(
        weather: {
          ...weatherJson(),
          'air_quality': 85,
          'air_level': 'extremely poor',
        },
      ),
    );
    await scrollTo(tester, find.text('Hot, humid and strong sun'));
    await tester.ensureVisible(find.text('Hot, humid and strong sun'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hot, humid and strong sun'));
    await tester.pumpAndSettle();

    // one line: as tall as a short value in the same style
    expect(
      tester.getSize(find.text('Extremely poor')).height,
      tester.getSize(find.text('82%')).height,
    );
  });
}
