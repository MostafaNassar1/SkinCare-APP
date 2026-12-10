import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/core/device/file_sharer.dart';
import 'package:skincare/core/providers.dart';
import 'package:skincare/features/calendar/data/calendar_repository.dart';
import 'package:skincare/features/calendar/screens/calendar_screen.dart';
import 'package:skincare/features/calendar/screens/calendar_widgets.dart';
import 'package:skincare/features/calendar/screens/event_screen.dart';

import '../../support/calendar_answers.dart';
import '../../support/fake_backend.dart';
import '../../support/fake_device.dart';
import '../../support/today_answers.dart';
import '../routine/routine_screens_test.dart' show openToday, tap, lastBody;

/// The app on 4 December 2026 (10:00), Calendar tab open with [month].
Future<(FakeBackend, FakeSharer)> openCalendar(
  WidgetTester tester, {
  Map<String, Object?>? month,
  FakeAnswer? answer,
}) async {
  final sharer = FakeSharer();
  final backend = await openToday(
    tester,
    routine: todayJson(),
    overrides: [
      clockProvider.overrideWithValue(() => DateTime(2026, 12, 4, 10)),
      fileSharerProvider.overrideWithValue(sharer),
    ],
    before: (backend) => backend
      ..on(
        'GET /me/calendar',
        answer ?? FakeAnswer(200, month ?? deckMonthJson()),
      )
      ..on('GET /me/calendar.ics', const FakeAnswer(200, icsText, icsHeaders)),
  );
  await tester.tap(find.text('Calendar'));
  await tester.pumpAndSettle();
  return (backend, sharer);
}

/// Scrolls the calendar's list until [target] is built and on screen (the list builds only the
/// rows near the screen).
Future<void> scrollTo(
  WidgetTester tester,
  Finder target, {
  bool up = false,
}) async {
  final list = find
      .descendant(
        of: find.byType(CalendarScreen),
        matching: find.byType(Scrollable),
      )
      .first;
  for (var i = 0; i < 30 && target.evaluate().isEmpty; i++) {
    await tester.drag(list, Offset(0, up ? 150 : -150));
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
}

Finder day(int number) => find.byKey(ValueKey('day-$number'));

/// What a screen reader says for a day of the grid.
String labelOf(WidgetTester tester, int number) =>
    tester.getSemantics(day(number)).label;

List<String?> monthsAsked(FakeBackend backend) => [
  for (final r in backend.seen)
    if (r.path == '/me/calendar') r.query['month'] as String?,
];

void main() {
  group('31 month view', () {
    testWidgets('the month, each day in words, today and its events', (
      tester,
    ) async {
      final (backend, _) = await openCalendar(tester);

      expect(find.byType(CalendarScreen), findsOneWidget);
      expect(find.text('December 2026'), findsOneWidget);
      expect(monthsAsked(backend), ['2026-12']);
      for (final letter in ['Mo', 'Tu', 'We', 'Th', 'Fr', 'Sa', 'Su']) {
        expect(find.text(letter), findsOneWidget);
      }
      // 1 December 2026 is a Tuesday: the second column
      expect(
        tester.getCenter(day(1)).dx,
        greaterThan(tester.getCenter(find.text('Mo')).dx),
      );
      expect(
        tester.getCenter(day(1)).dx,
        moreOrLessEquals(tester.getCenter(find.text('Tu')).dx, epsilon: 1),
      );

      expect(
        labelOf(tester, 1),
        'Tuesday 1 December, Routine all done: 4 of 4 steps',
      );
      expect(labelOf(tester, 2), contains('Routine partly done: 2 of 4'));
      expect(
        labelOf(tester, 3),
        'Thursday 3 December, Routine missed: 0 of 4 steps done, 2 events',
      );
      expect(labelOf(tester, 4), startsWith('Friday 4 December, today'));
      expect(labelOf(tester, 6), contains('Rest day'));
      expect(labelOf(tester, 20), 'Sunday 20 December', reason: 'no routine');
      expect(
        tester.getSemantics(day(4)).flagsCollection.isSelected,
        Tristate.isTrue,
      );

      // today is chosen: its routine, no events
      expect(find.text('Today, Friday 4 December'), findsOneWidget);
      expect(find.text('Routine today: 1 of 4 steps done'), findsOneWidget);
      expect(find.text('No events on this day.'), findsOneWidget);
      for (final word in ['All done', 'Some done', 'Missed', 'Today']) {
        expect(
          find.descendant(
            of: find.byType(CalendarLegend),
            matching: find.text(word),
          ),
          findsOneWidget,
          reason: 'legend: $word',
        );
      }
      // there but greyed out: nothing in the bar moves
      expect(
        tester
            .widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.today_rounded),
            )
            .onPressed,
        isNull,
      );
    });

    testWidgets(
      'another day: its events; personal opens, appointments do not',
      (tester) async {
        await openCalendar(tester);
        await tester.tap(day(3));
        await tester.pumpAndSettle();

        expect(find.text('Thursday 3 December'), findsOneWidget);
        expect(find.text('Start the new sunscreen'), findsOneWidget);
        expect(find.text('09:00 · Personal'), findsOneWidget);
        expect(find.text('Appointment with Dr. Khoury'), findsOneWidget);
        expect(
          find.text('16:00 · Rosary Sisters Hospital · Appointment'),
          findsOneWidget,
        );
        expect(find.byTooltip('Go to today'), findsOneWidget);

        await tap(tester, 'Appointment with Dr. Khoury');
        expect(find.byType(EventScreen), findsNothing, reason: 'tracker only');

        await tap(tester, 'Start the new sunscreen');
        expect(find.byType(EventScreen), findsOneWidget);
        expect(find.text('Edit event'), findsOneWidget);
      },
    );

    testWidgets('no doctor recorded: the place is named once', (tester) async {
      await openCalendar(
        tester,
        month: calendarMonthJson(
          events: [
            appointmentEventJson(
              title: 'Appointment at Rosary Sisters Hospital',
            ),
          ],
        ),
      );
      await tester.tap(day(3));
      await tester.pumpAndSettle();
      expect(find.text('16:00 · Appointment'), findsOneWidget);
    });

    testWidgets('a cancelled appointment: crossed out, tagged, no dot', (
      tester,
    ) async {
      await openCalendar(
        tester,
        month: calendarMonthJson(
          events: [appointmentEventJson(status: 'cancelled')],
        ),
      );
      expect(labelOf(tester, 3), isNot(contains('event')));
      await tester.tap(day(3));
      await tester.pumpAndSettle();
      expect(find.text('Cancelled'), findsOneWidget);
      final title = tester.widget<Text>(
        find.text('Appointment with Dr. Khoury'),
      );
      expect(title.style!.decoration, TextDecoration.lineThrough);
    });

    testWidgets('next month by arrow and by swipe; Go to today comes back', (
      tester,
    ) async {
      final (backend, _) = await openCalendar(tester);
      backend.answers['GET /me/calendar'] = [
        FakeAnswer(200, calendarMonthJson(year: 2027, month: 1)),
      ];

      final arrow = tester.getCenter(find.byTooltip('Next month'));
      await tester.tap(find.byTooltip('Next month'));
      await tester.pumpAndSettle();
      expect(find.text('January 2027'), findsOneWidget);
      expect(
        tester.getCenter(find.byTooltip('Next month')),
        arrow,
        reason: 'a shorter month name never moves the arrow',
      );
      expect(find.text('Friday 1 January'), findsOneWidget);
      expect(labelOf(tester, 1), 'Friday 1 January');

      backend.answers['GET /me/calendar'] = [
        FakeAnswer(200, calendarMonthJson(year: 2027, month: 2)),
      ];
      await tester.fling(day(15), const Offset(-300, 0), 1000);
      await tester.pumpAndSettle();
      expect(find.text('February 2027'), findsOneWidget);

      backend.answers['GET /me/calendar'] = [FakeAnswer(200, deckMonthJson())];
      await tester.tap(find.byTooltip('Go to today'));
      await tester.pumpAndSettle();
      expect(find.text('December 2026'), findsOneWidget);
      expect(find.text('Today, Friday 4 December'), findsOneWidget);
      expect(monthsAsked(backend), [
        '2026-12',
        '2027-01',
        '2027-02',
        '2026-12',
      ]);
    });

    testWidgets('read again when the tab is opened again (ticks on Today)', (
      tester,
    ) async {
      final (backend, _) = await openCalendar(tester);
      expect(backend.count('GET /me/calendar'), 1);

      await tester.tap(find.text('Today').last);
      await tester.pumpAndSettle();
      expect(backend.count('GET /me/calendar'), 1, reason: 'hidden: no reads');
      await tester.tap(find.text('Calendar'));
      await tester.pumpAndSettle();
      expect(backend.count('GET /me/calendar'), 2);
    });

    testWidgets('no connection: the grid stays, "No connection" + Try again', (
      tester,
    ) async {
      final (backend, _) = await openCalendar(
        tester,
        answer: const FakeAnswer.unreachable(),
      );
      expect(find.text('No connection'), findsOneWidget);
      expect(day(15), findsOneWidget, reason: 'the dates need no server');

      backend.answers['GET /me/calendar'] = [FakeAnswer(200, deckMonthJson())];
      await tap(tester, 'Try again');
      expect(find.text('No connection'), findsNothing);
      expect(find.text('Routine today: 1 of 4 steps done'), findsOneWidget);
    });

    testWidgets("Add to my phone's calendar: the .ics to the share sheet", (
      tester,
    ) async {
      final (backend, sharer) = await openCalendar(tester);

      await tap(tester, "Add to my phone's calendar");
      expect(sharer.shared.single.fileName, 'skincare-calendar.ics');
      expect(sharer.shared.single.text, icsText);

      // the icon in the top bar does the same
      await tester.tap(find.byTooltip("Add to my phone's calendar"));
      await tester.pumpAndSettle();
      expect(sharer.shared, hasLength(2));

      backend.answers['GET /me/calendar.ics'] = [
        const FakeAnswer.unreachable(),
      ];
      await tester.tap(find.byTooltip("Add to my phone's calendar"));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsOneWidget);
      expect(sharer.shared, hasLength(2));
    });
  });

  group('32 new and edited events', () {
    testWidgets('+ on the chosen day: title, time, notes; saved and shown', (
      tester,
    ) async {
      final (backend, _) = await openCalendar(tester);
      await tester.tap(day(9));
      await tester.pumpAndSettle();
      backend.on(
        'POST /me/calendar/events',
        FakeAnswer(
          201,
          personalEventJson(
            id: 12,
            title: 'Patch test',
            startsAt: '2026-12-09T09:00:00+02:00',
          ),
        ),
      );

      await tester.tap(find.byTooltip('New event'));
      await tester.pumpAndSettle();
      expect(find.text('New event'), findsOneWidget);
      expect(find.text('Wed 9 Dec'), findsOneWidget, reason: 'the chosen day');
      expect(find.text('09:00'), findsOneWidget);

      // nothing typed: a message, nothing sent
      await tap(tester, 'Save');
      expect(find.text('Give your event a title.'), findsOneWidget);
      expect(backend.count('POST /me/calendar/events'), 0);

      await tester.enterText(
        find.byKey(const ValueKey('field-title')),
        'Patch test',
      );
      await tester.pump();
      expect(find.text('Give your event a title.'), findsNothing);
      await tester.enterText(
        find.byKey(const ValueKey('field-notes')),
        'Inside of the arm',
      );
      // a month answer that has the new event
      backend.answers['GET /me/calendar'] = [
        FakeAnswer(
          200,
          calendarMonthJson(
            events: [
              personalEventJson(
                id: 12,
                title: 'Patch test',
                startsAt: '2026-12-09T09:00:00+02:00',
              ),
            ],
          ),
        ),
      ];
      await tap(tester, 'Save');

      expect(lastBody(backend, 'POST /me/calendar/events'), {
        'title': 'Patch test',
        'starts_at': withOffset(DateTime(2026, 12, 9, 9)),
        'notes': 'Inside of the arm',
      });
      expect(find.byType(EventScreen), findsNothing);
      expect(find.text('Event added'), findsOneWidget);
      expect(find.text('Patch test'), findsOneWidget, reason: 'read again');
      expect(labelOf(tester, 9), contains('1 event'));
      expect(
        backend.count('GET /me/calendar'),
        2,
        reason: 'one read after the save, not one more on return',
      );
    });

    testWidgets('edit: only the changed title is sent', (tester) async {
      final (backend, _) = await openCalendar(tester);
      backend.on(
        'PATCH /me/calendar/events/7',
        FakeAnswer(200, personalEventJson(title: 'Start SPF 50')),
      );
      await tester.tap(day(3));
      await tester.pumpAndSettle();
      await tap(tester, 'Start the new sunscreen');

      await tester.enterText(
        find.byKey(const ValueKey('field-title')),
        'Start SPF 50',
      );
      await tap(tester, 'Save');

      expect(lastBody(backend, 'PATCH /me/calendar/events/7'), {
        'title': 'Start SPF 50',
      });
      expect(find.text('Event saved'), findsOneWidget);
    });

    testWidgets('delete asks first, then removes it', (tester) async {
      final (backend, _) = await openCalendar(tester);
      backend.on('DELETE /me/calendar/events/7', const FakeAnswer(204));
      await tester.tap(day(3));
      await tester.pumpAndSettle();
      await tap(tester, 'Start the new sunscreen');

      await tap(tester, 'Delete event');
      expect(find.text('Delete this event?'), findsOneWidget);
      await tap(tester, 'Keep');
      expect(backend.count('DELETE /me/calendar/events/7'), 0);

      await tap(tester, 'Delete event');
      await tap(tester, 'Delete');
      expect(backend.count('DELETE /me/calendar/events/7'), 1);
      expect(find.byType(EventScreen), findsNothing);
      expect(find.text('Event deleted'), findsOneWidget);
    });

    testWidgets('leaving with changes asks first', (tester) async {
      final (backend, _) = await openCalendar(tester);
      await tester.tap(find.byTooltip('New event'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('field-title')),
        'Half typed',
      );
      await tester.pump();

      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.text('Discard your changes?'), findsOneWidget);
      await tap(tester, 'Keep editing');
      expect(find.byType(EventScreen), findsOneWidget);

      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      await tap(tester, 'Discard');
      expect(find.byType(EventScreen), findsNothing);
      expect(backend.count('POST /me/calendar/events'), 0);
    });

    testWidgets('a time the server refuses is shown under the date', (
      tester,
    ) async {
      final (backend, _) = await openCalendar(tester);
      backend.on(
        'POST /me/calendar/events',
        FakeAnswer(
          422,
          errorBody(
            'invalid_event_time',
            'The event must be within 5 years from today.',
          ),
        ),
      );
      await tester.tap(find.byTooltip('New event'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('field-title')), 'Far');
      await tap(tester, 'Save');

      expect(
        find.text('The event must be within 5 years from today.'),
        findsOneWidget,
      );
      expect(find.byType(EventScreen), findsOneWidget);
    });
  });

  group('large text and small or turned phones', () {
    for (final (size, label) in [
      (const Size(360, 640), 'small phone'),
      (const Size(800, 360), 'landscape'),
    ]) {
      testWidgets('31 and 32 fit a $label at 200 % text', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        await openCalendar(tester);
        expect(tester.takeException(), isNull, reason: '31');
        await tester.tap(day(3));
        await tester.pumpAndSettle();
        await tap(
          tester,
          "Add to my phone's calendar",
        ); // the last card scrolls into view
        expect(tester.takeException(), isNull, reason: '31 scrolled');

        final personal = find.byKey(const ValueKey('event-7'));
        await scrollTo(tester, personal, up: true);
        await tester.tap(personal);
        await tester.pumpAndSettle();
        expect(find.byType(EventScreen), findsOneWidget);
        expect(tester.takeException(), isNull, reason: '32');
        await tap(tester, 'Delete event');
        expect(tester.takeException(), isNull, reason: 'dialog');
      });
    }
  });
}
