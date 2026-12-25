import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/core/device/file_sharer.dart';
import 'package:skincare/core/providers.dart';
import 'package:skincare/features/calendar/data/calendar_repository.dart';
import 'package:skincare/features/calendar/screens/calendar_screen.dart';
import 'package:skincare/features/calendar/screens/calendar_widgets.dart';
import 'package:skincare/features/calendar/screens/event_screen.dart';
import 'package:skincare/core/widgets/time_sheet.dart';
import 'package:skincare/features/appointments/screens/appointments_screen.dart';

import '../../support/appointments_answers.dart';
import '../../support/calendar_answers.dart';
import '../../support/fake_backend.dart';
import '../../support/fake_device.dart';
import '../../support/places_answers.dart';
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

Finder key(String name) => find.byKey(ValueKey(name));

/// Taps the widget with the key [name] (scrolled into view first).
Future<void> press(WidgetTester tester, String name) async {
  await tester.ensureVisible(key(name));
  await tester.pumpAndSettle();
  await tester.tap(key(name));
  await tester.pumpAndSettle();
}

/// Whether a screen reader hears the time sheet's button [name] as chosen.
bool chosen(WidgetTester tester, String name) =>
    tester.getSemantics(key(name)).flagsCollection.isSelected ==
    Tristate.isTrue;

/// The time written at the top of the open time sheet.
String sheetTime(WidgetTester tester) => tester
    .widget<Text>(
      find.descendant(of: key('time-chosen'), matching: find.byType(Text)),
    )
    .data!;

List<String?> monthsAsked(FakeBackend backend) => [
  for (final r in backend.seen)
    if (r.path == '/me/calendar') r.query['month'] as String?,
];

void main() {
  group('31 month view', () {
    for (final scale in [1.0, 2.0]) {
      testWidgets('the number sits in the middle of the chosen-day square '
          '(text $scale x)', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await openCalendar(tester);

        for (final number in [3, 4, 20]) {
          final cell = tester.getRect(day(number));
          final text = tester.getCenter(
            find.descendant(of: day(number), matching: find.text('$number')),
          );
          expect(text.dy, moreOrLessEquals(cell.center.dy, epsilon: 0.5));
          expect(text.dx, moreOrLessEquals(cell.center.dx, epsilon: 0.5));
        }
        expect(tester.takeException(), isNull);
      });
    }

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
      'another day: its events; personal opens 32, appointments the tracker',
      (tester) async {
        final (backend, _) = await openCalendar(tester);
        backend.on(
          'GET /me/appointments/3',
          FakeAnswer(200, appointmentJson(at: '2026-12-03T16:00:00')),
        );
        await tester.tap(day(3));
        await tester.pumpAndSettle();

        expect(find.text('Thursday 3 December'), findsOneWidget);
        expect(find.text('Start the new sunscreen'), findsOneWidget);
        expect(find.text('9:00 AM · Personal'), findsOneWidget);
        expect(find.text('Appointment with Dr. Khoury'), findsOneWidget);
        expect(
          find.text('4:00 PM · Rosary Sisters Hospital · Appointment'),
          findsOneWidget,
        );
        expect(find.byTooltip('Go to today'), findsOneWidget);

        await tap(tester, 'Appointment with Dr. Khoury');
        expect(find.byType(EventScreen), findsNothing);
        expect(find.byType(AppointmentScreen), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();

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
      expect(find.text('4:00 PM · Appointment'), findsOneWidget);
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
      expect(find.text('9:00 AM'), findsOneWidget);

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
        'place_id': null,
        'remind': true,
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

  group(
    '32 a place and a reminder 2 hours before (real phone, 2026-12-25)',
    () {
      void answerSearch(FakeBackend backend) => backend.on(
        'GET /places/search',
        FakeAnswer(200, {
          'attribution': osm,
          'places': [
            {...markerJson(id: 51), 'distance_km': null},
            {
              ...markerJson(
                id: 40,
                name: 'Rosary Sisters Hospital',
                category: 'hospital',
              ),
              'distance_km': null,
            },
          ],
        }),
      );

      testWidgets('a pharmacy can be chosen; the reminder is on by default', (
        tester,
      ) async {
        final (backend, _) = await openCalendar(tester);
        await tester.tap(day(9));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('New event'));
        await tester.pumpAndSettle();
        await tester.enterText(key('field-title'), 'Buy the sunscreen');

        expect(find.text('No place'), findsOneWidget);
        expect(
          tester.widget<SwitchListTile>(key('event-remind')).value,
          isTrue,
          reason: 'on for a new event',
        );
        expect(key('event-remind-line'), findsNothing, reason: '5 days away');

        answerSearch(backend);
        await press(tester, 'choose-event-place');
        await tester.enterText(key('event-place-search'), 'pharm');
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pumpAndSettle();
        expect(
          backend.seen.last.query,
          containsPair('type', 'all'),
          reason: 'pharmacies, clinics and hospitals',
        );
        await tester.tap(key('event-place-51'));
        await tester.pumpAndSettle();
        expect(find.text('Pharmacie Mazen'), findsOneWidget);
        expect(find.text('Pharmacy'), findsOneWidget);

        backend.on(
          'POST /me/calendar/events',
          FakeAnswer(
            201,
            personalEventJson(
              id: 12,
              title: 'Buy the sunscreen',
              place: eventPlaceJson(),
            ),
          ),
        );
        await tap(tester, 'Save');
        expect(lastBody(backend, 'POST /me/calendar/events'), {
          'title': 'Buy the sunscreen',
          'starts_at': withOffset(DateTime(2026, 12, 9, 9)),
          'notes': null,
          'place_id': 51,
          'remind': true,
        });
      });

      testWidgets('edit: the place removed and the reminder turned off', (
        tester,
      ) async {
        final (backend, _) = await openCalendar(
          tester,
          month: calendarMonthJson(
            events: [personalEventJson(place: eventPlaceJson())],
          ),
        );
        backend.on(
          'PATCH /me/calendar/events/7',
          FakeAnswer(200, personalEventJson(remind: false)),
        );
        await tester.tap(day(3));
        await tester.pumpAndSettle();
        await tap(tester, 'Start the new sunscreen');
        expect(find.text('Pharmacie Mazen'), findsOneWidget);

        await press(tester, 'remove-event-place');
        expect(find.text('No place'), findsOneWidget);
        await press(tester, 'event-remind');
        await tap(tester, 'Save');

        expect(lastBody(backend, 'PATCH /me/calendar/events/7'), {
          'place_id': null,
          'remind': false,
        });
      });

      testWidgets('less than 2 hours away: said that no reminder is sent', (
        tester,
      ) async {
        await openCalendar(tester); // 4 December, 10:00
        await tester.tap(find.byTooltip('New event')); // today, 9:00 AM
        await tester.pumpAndSettle();
        expect(
          find.text(
            'This is less than 2 hours away, so no reminder will be sent.',
          ),
          findsOneWidget,
        );
        await press(tester, 'event-remind'); // off: nothing to explain
        expect(key('event-remind-line'), findsNothing);
      });

      testWidgets('a place that left the map: said under the place', (
        tester,
      ) async {
        final (backend, _) = await openCalendar(tester);
        answerSearch(backend);
        backend.on(
          'POST /me/calendar/events',
          FakeAnswer(
            404,
            errorBody('place_not_found', 'This place is no longer on the map.'),
          ),
        );
        await tester.tap(find.byTooltip('New event'));
        await tester.pumpAndSettle();
        await tester.enterText(key('field-title'), 'Visit');
        await press(tester, 'choose-event-place');
        await tester.enterText(key('event-place-search'), 'rosary');
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pumpAndSettle();
        await tester.tap(key('event-place-40'));
        await tester.pumpAndSettle();
        await tap(tester, 'Save');

        expect(key('event-place-error'), findsOneWidget);
        expect(
          find.text('This place is no longer on the map.'),
          findsOneWidget,
        );
        expect(find.byType(EventScreen), findsOneWidget);
      });
    },
  );

  group('32 the time sheet (AM / PM, Option 3)', () {
    testWidgets('AM / PM, hour, minutes: Done shows and saves 4:30 PM', (
      tester,
    ) async {
      final (backend, _) = await openCalendar(tester);
      backend.on(
        'POST /me/calendar/events',
        FakeAnswer(
          201,
          personalEventJson(
            id: 12,
            title: 'Pharmacy',
            startsAt: '2026-12-04T16:30:00+02:00',
          ),
        ),
      );
      await tester.tap(find.byTooltip('New event'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('field-title')),
        'Pharmacy',
      );

      await press(tester, 'field-time');
      expect(find.byType(TimeSheet), findsOneWidget);
      expect(find.byType(TimePickerDialog), findsNothing, reason: 'no dial');
      expect(sheetTime(tester), '9:00 AM', reason: 'opens on the time shown');
      expect(chosen(tester, 'time-am'), isTrue);
      expect(chosen(tester, 'time-pm'), isFalse);
      expect(chosen(tester, 'hour-9'), isTrue);
      expect(chosen(tester, 'minute-0'), isTrue);
      expect(
        tester.getSemantics(key('hour-4')).label,
        "4 o'clock",
        reason: 'a screen reader names each button',
      );

      await press(tester, 'time-pm');
      expect(sheetTime(tester), '9:00 PM');
      await press(tester, 'hour-4');
      await press(tester, 'minute-30');
      expect(sheetTime(tester), '4:30 PM');
      expect(chosen(tester, 'hour-9'), isFalse, reason: 'one hour at a time');
      expect(chosen(tester, 'minute-0'), isFalse);

      await press(tester, 'time-done');
      expect(find.byType(TimeSheet), findsNothing);
      expect(find.text('4:30 PM'), findsOneWidget, reason: 'the Time box');

      await tap(tester, 'Save');
      expect(
        lastBody(backend, 'POST /me/calendar/events')['starts_at'],
        withOffset(DateTime(2026, 12, 4, 16, 30)),
      );
    });

    testWidgets('Cancel keeps the time; 12 AM = midnight, 12 PM = noon', (
      tester,
    ) async {
      final (backend, _) = await openCalendar(tester);
      backend.on(
        'POST /me/calendar/events',
        FakeAnswer(201, personalEventJson(id: 12, title: 'Noon')),
      );
      await tester.tap(find.byTooltip('New event'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('field-title')), 'Noon');

      await press(tester, 'field-time');
      await press(tester, 'time-pm');
      await press(tester, 'hour-4');
      await press(tester, 'time-cancel');
      expect(find.text('9:00 AM'), findsOneWidget, reason: 'nothing changed');

      await press(tester, 'field-time');
      await press(tester, 'hour-12');
      expect(sheetTime(tester), '12:00 AM', reason: 'midnight');
      await press(tester, 'time-pm');
      expect(sheetTime(tester), '12:00 PM', reason: 'noon');
      await press(tester, 'time-done');
      expect(find.text('12:00 PM'), findsOneWidget);

      await tap(tester, 'Save');
      expect(
        lastBody(backend, 'POST /me/calendar/events')['starts_at'],
        withOffset(DateTime(2026, 12, 4, 12)),
      );
    });

    testWidgets('a saved time between the grid minutes keeps its minutes', (
      tester,
    ) async {
      final (backend, _) = await openCalendar(
        tester,
        month: calendarMonthJson(
          events: [personalEventJson(startsAt: '2026-12-03T09:32:00+02:00')],
        ),
      );
      backend.on(
        'PATCH /me/calendar/events/7',
        FakeAnswer(
          200,
          personalEventJson(startsAt: '2026-12-03T21:32:00+02:00'),
        ),
      );
      await tester.tap(day(3));
      await tester.pumpAndSettle();
      expect(find.text('9:32 AM · Personal'), findsOneWidget);
      await tap(tester, 'Start the new sunscreen');

      await press(tester, 'field-time');
      expect(sheetTime(tester), '9:32 AM');
      for (final minute in [30, 35]) {
        expect(chosen(tester, 'minute-$minute'), isFalse);
      }
      await press(tester, 'time-pm');
      await press(tester, 'time-done');
      expect(find.text('9:32 PM'), findsOneWidget);

      await tap(tester, 'Save');
      expect(lastBody(backend, 'PATCH /me/calendar/events/7'), {
        'starts_at': withOffset(DateTime(2026, 12, 3, 21, 32)),
      });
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

        await press(tester, 'field-time');
        expect(tester.takeException(), isNull, reason: 'time sheet');
        // Cancel and Done stay pinned on the screen, whatever the text size
        for (final button in ['time-cancel', 'time-done']) {
          expect(
            tester.getRect(key(button)).bottom,
            lessThanOrEqualTo(size.height),
            reason: '$button visible without scrolling',
          );
        }
        await press(tester, 'time-pm');
        await press(tester, 'hour-11');
        await press(tester, 'minute-55');
        expect(tester.takeException(), isNull, reason: 'time sheet scrolled');
        await press(tester, 'time-done');
        expect(find.text('11:55 PM'), findsOneWidget);

        await press(tester, 'choose-event-place');
        expect(tester.takeException(), isNull, reason: 'place search');
        await tester.tapAt(const Offset(10, 10)); // closes the sheet
        await tester.pumpAndSettle();

        await tap(tester, 'Delete event');
        expect(tester.takeException(), isNull, reason: 'dialog');
      });
    }
  });
}
