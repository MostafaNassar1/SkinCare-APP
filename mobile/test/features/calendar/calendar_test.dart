import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/core/auth/session_manager.dart';
import 'package:skincare/core/care_signal.dart';
import 'package:skincare/core/device/file_sharer.dart';
import 'package:skincare/core/format/date_text.dart';
import 'package:skincare/core/network/api_exception.dart';
import 'package:skincare/features/calendar/controllers/calendar_controllers.dart';
import 'package:skincare/features/calendar/data/calendar_repository.dart';

import '../../support/calendar_answers.dart';
import '../../support/fake_backend.dart';
import '../../support/fake_device.dart';
import '../auth/auth_test_support.dart';
import '../routine/routine_test.dart' show settle;

/// A signed-in user (the harness's today: 4 December 2026) whose calendar has loaded.
Future<(AuthHarness, FakeSharer)> calendar({FakeAnswer? month}) async {
  final sharer = FakeSharer();
  final h = AuthHarness(
    overrides: [fileSharerProvider.overrideWithValue(sharer)],
  );
  await h.session.signIn(
    const TokenPair(accessToken: 'a', refreshToken: 'r', expiresIn: 900),
  );
  h.backend.on('GET /me/calendar', month ?? FakeAnswer(200, deckMonthJson()));
  h.read(calendarProvider);
  await settle(() => !stateOf(h).loading);
  return (h, sharer);
}

CalendarState stateOf(AuthHarness h) => h.container.read(calendarProvider);
CalendarController controllerOf(AuthHarness h) =>
    h.container.read(calendarProvider.notifier);
EventEditorController editorOf(AuthHarness h) {
  h.read(eventEditorProvider);
  return h.container.read(eventEditorProvider.notifier);
}

List<String?> monthsAsked(AuthHarness h) => [
  for (final r in h.backend.seen)
    if (r.path == '/me/calendar') r.query['month'] as String?,
];

void answerNow(AuthHarness h, String route, FakeAnswer answer) =>
    h.backend.answers[route] = [answer];

void main() {
  group('reading a month', () {
    test(
      'this month: each day as the server judged it, events by day',
      () async {
        final (h, _) = await calendar();

        expect(monthsAsked(h), ['2026-12']);
        final s = stateOf(h);
        expect(s.shown, DateTime(2026, 12));
        expect(s.selected, DateTime(2026, 12, 4), reason: 'today is chosen');
        final month = s.month!;
        expect(month.days, hasLength(31));
        expect(month.day(DateTime(2026, 12, 1))!.routine, DayRoutine.complete);
        expect(month.day(DateTime(2026, 12, 2))!.done, 2);
        expect(month.day(DateTime(2026, 12, 3))!.routine, DayRoutine.missed);
        expect(month.day(DateTime(2026, 12, 20))!.routine, DayRoutine.none);
        final events = month.eventsOn(DateTime(2026, 12, 3));
        expect(
          [for (final e in events) e.title],
          ['Start the new sunscreen', 'Appointment with Dr. Khoury'],
        );
        expect(events.last.placeName, 'Rosary Sisters Hospital');
        expect(events.first.isPersonal, isTrue);
        expect(month.eventsOn(DateTime(2026, 12, 4)), isEmpty);
      },
    );

    test(
      'an event late at night stays on its own day, whatever the phone zone',
      () {
        // 23:30 in the user's zone is already the next day in UTC: the wall clock is kept
        final event = CalendarEvent.fromJson(
          personalEventJson(startsAt: '2026-12-03T23:30:00+02:00'),
        );
        expect(event.at, DateTime(2026, 12, 3, 23, 30));
        expect(
          CalendarEvent.fromJson(
            personalEventJson(startsAt: '2026-12-03T21:30:00Z'),
          ).at,
          DateTime(2026, 12, 3, 21, 30),
        );
      },
    );

    test(
      'a routine status this version does not know: no mark, no crash',
      () async {
        final (h, _) = await calendar(
          month: FakeAnswer(
            200,
            calendarMonthJson(routine: {1: ('paused', 2, 0)}),
          ),
        );
        expect(
          stateOf(h).month!.day(DateTime(2026, 12, 1))!.routine,
          DayRoutine.none,
        );
      },
    );

    test('a wrong-shaped answer is one clear error', () async {
      final (h, _) = await calendar(
        month: const FakeAnswer(200, {'month': '2026-12', 'days': 'nope'}),
      );
      expect(stateOf(h).month, isNull);
      expect(stateOf(h).failure!.code, ApiException.unexpectedResponse);
    });

    test('no connection: the failure is kept, a retry reads again', () async {
      final (h, _) = await calendar(month: const FakeAnswer.unreachable());
      expect(stateOf(h).failure!.isConnectionProblem, isTrue);

      answerNow(h, 'GET /me/calendar', FakeAnswer(200, deckMonthJson()));
      await controllerOf(h).refresh();
      expect(stateOf(h).failure, isNull);
      expect(stateOf(h).month, isNotNull);
    });

    test(
      'next and previous months; the old marks never stay on the new grid',
      () async {
        final (h, _) = await calendar();
        answerNow(
          h,
          'GET /me/calendar',
          FakeAnswer(200, calendarMonthJson(year: 2027, month: 1)),
        );

        controllerOf(h).nextMonth();
        expect(stateOf(h).shown, DateTime(2027));
        expect(stateOf(h).month, isNull, reason: 'December cleared at once');
        expect(stateOf(h).selected, DateTime(2027), reason: 'its first day');
        await settle(() => !stateOf(h).loading);
        expect(stateOf(h).month!.month, DateTime(2027));

        answerNow(h, 'GET /me/calendar', FakeAnswer(200, deckMonthJson()));
        controllerOf(h).previousMonth();
        await settle(() => !stateOf(h).loading);
        expect(
          stateOf(h).selected,
          DateTime(2026, 12, 4),
          reason: 'today again',
        );
        expect(monthsAsked(h), ['2026-12', '2027-01', '2026-12']);
      },
    );

    test(
      'flipping fast: a late answer for an older month never wins',
      () async {
        final (h, _) = await calendar();
        h.backend.serve('GET /me/calendar', (request) {
          final month = request.query['month'] as String;
          final parts = month.split('-');
          return FakeAnswer(
            200,
            calendarMonthJson(
              year: int.parse(parts[0]),
              month: int.parse(parts[1]),
            ),
            const {},
            // January answers last
            month == '2027-01'
                ? const Duration(milliseconds: 120)
                : Duration.zero,
          );
        });

        controllerOf(h)
          ..nextMonth() // January (slow)
          ..nextMonth(); // February (fast)
        await settle(() => h.backend.count('GET /me/calendar') >= 3);
        await Future<void>.delayed(const Duration(milliseconds: 200));

        expect(stateOf(h).shown, DateTime(2027, 2));
        expect(stateOf(h).month!.month, DateTime(2027, 2));
        expect(stateOf(h).loading, isFalse);
      },
    );

    test('at most 5 years back or ahead (the events limit)', () async {
      final (h, _) = await calendar();
      h.backend.serve(
        'GET /me/calendar',
        (_) => FakeAnswer(200, calendarMonthJson()),
      );
      for (var i = 0; i < 70; i++) {
        controllerOf(h).nextMonth();
      }
      expect(stateOf(h).shown, DateTime(2031, 12));
      expect(stateOf(h).canGoForward, isFalse);
      controllerOf(h).goToToday();
      expect(stateOf(h).shown, DateTime(2026, 12));
      for (var i = 0; i < 70; i++) {
        controllerOf(h).previousMonth();
      }
      expect(stateOf(h).shown, DateTime(2021, 12));
      await settle(() => !stateOf(h).loading);
    });

    test('a saved routine (or a paused step) reads the month again', () async {
      final (h, _) = await calendar();
      h.container.read(careChangedSignalProvider.notifier).changed();
      await settle(() => h.backend.count('GET /me/calendar') == 2);
      expect(h.backend.count('GET /me/calendar'), 2);
    });
  });

  group('times sent to the server', () {
    test('a phone time goes with the phone offset of that date', () {
      for (final time in [
        DateTime(2026, 12, 3, 9),
        DateTime(2026, 7, 15, 23, 45), // summer time where there is one
        DateTime(2031, 1, 1),
      ]) {
        final sent = withOffset(time);
        expect(
          sent,
          matches(RegExp(r'^\d{4}-\d\d-\d\dT\d\d:\d\d:00[+-]\d\d:\d\d$')),
        );
        expect(
          DateTime.parse(sent).isAtSameMomentAs(time),
          isTrue,
          reason: sent,
        );
        expect(
          wallClock(sent),
          time,
          reason: 'read back as the same wall clock',
        );
      }
    });

    test('times are written on the 12-hour clock with AM / PM', () {
      expect(hourMinuteText(0, 0), '12:00 AM', reason: 'midnight');
      expect(hourMinuteText(0, 5), '12:05 AM');
      expect(hourMinuteText(9, 0), '9:00 AM');
      expect(hourMinuteText(11, 59), '11:59 AM');
      expect(hourMinuteText(12, 0), '12:00 PM', reason: 'noon');
      expect(hourMinuteText(16, 30), '4:30 PM');
      expect(hourMinuteText(23, 59), '11:59 PM');
      expect(clockText(DateTime(2026, 12, 3, 21, 32)), '9:32 PM');
    });
  });

  group('the event form (screen 32)', () {
    final now = DateTime(2026, 12, 4, 10);
    EventDraft draft({String title = 'Call', DateTime? at, String? notes}) =>
        EventDraft(
          title: title,
          at: at ?? DateTime(2026, 12, 5, 9),
          notes: notes,
        );

    test('the server limits, checked before sending', () {
      expect(eventErrors(draft(), now), isEmpty);
      expect(eventErrors(draft(title: '   '), now).keys, ['title']);
      expect(eventErrors(draft(title: 'x' * 150), now), isEmpty);
      expect(eventErrors(draft(title: 'x' * 151), now).keys, ['title']);
      expect(eventErrors(draft(notes: 'n' * 1000), now), isEmpty);
      expect(eventErrors(draft(notes: 'n' * 1001), now).keys, ['notes']);
      expect(
        eventErrors(
          draft(at: DateTime(2026, 12, 4).add(const Duration(days: 365 * 5))),
          now,
        ).keys,
        ['date'],
      );
      expect(eventErrors(draft(at: DateTime(2021, 12, 1)), now).keys, ['date']);
      expect(
        eventErrors(draft(at: DateTime(2025, 1, 1)), now),
        isEmpty,
        reason: 'past events are allowed (something to remember)',
      );
    });

    test(
      'a new event: trimmed title, offset, no empty notes; the month re-read',
      () async {
        final (h, _) = await calendar();
        h.backend.on(
          'POST /me/calendar/events',
          FakeAnswer(201, personalEventJson(id: 9)),
        );

        final result = await editorOf(h).save(
          null,
          EventDraft(
            title: '  Patch test  ',
            at: DateTime(2026, 12, 9, 18, 30),
            notes: '  ',
          ),
        );

        expect(result, EventResult.done);
        expect(h.lastBody('POST /me/calendar/events'), {
          'title': 'Patch test',
          'starts_at': withOffset(DateTime(2026, 12, 9, 18, 30)),
          'notes': null,
          'place_id': null,
          'remind': true,
        });
        await settle(() => h.backend.count('GET /me/calendar') == 2);
        expect(h.backend.count('GET /me/calendar'), 2);
      },
    );

    test(
      'after a save the calendar shows the event day, in its month',
      () async {
        final (h, _) = await calendar();
        final before = CalendarEvent.fromJson(personalEventJson());
        h.backend.on(
          'PATCH /me/calendar/events/7',
          FakeAnswer(200, personalEventJson()),
        );

        await editorOf(h).save(
          before,
          EventDraft(title: before.title, at: DateTime(2026, 12, 12, 20, 30)),
        );
        await settle(() => !stateOf(h).loading);
        expect(stateOf(h).selected, DateTime(2026, 12, 12));
        expect(stateOf(h).shown, DateTime(2026, 12));

        answerNow(
          h,
          'GET /me/calendar',
          FakeAnswer(200, calendarMonthJson(year: 2027, month: 1)),
        );
        await editorOf(h).save(
          before,
          EventDraft(title: before.title, at: DateTime(2027, 1, 5, 9)),
        );
        await settle(() => !stateOf(h).loading);
        expect(stateOf(h).shown, DateTime(2027));
        expect(stateOf(h).selected, DateTime(2027, 1, 5));
        expect(monthsAsked(h).last, '2027-01');
      },
    );

    test(
      'a change sends only the changed fields; emptied notes are cleared',
      () async {
        final (h, _) = await calendar();
        final before = CalendarEvent.fromJson(
          personalEventJson(notes: 'SPF 50'),
        );
        h.backend.on(
          'PATCH /me/calendar/events/7',
          FakeAnswer(200, personalEventJson()),
        );

        await editorOf(h).save(
          before,
          EventDraft(title: before.title, at: before.at, notes: ''),
        );
        expect(h.lastBody('PATCH /me/calendar/events/7'), {'notes': null});

        await editorOf(h).save(
          before,
          EventDraft(
            title: 'New title',
            at: DateTime(2026, 12, 3, 10),
            notes: 'SPF 50',
          ),
        );
        expect(h.lastBody('PATCH /me/calendar/events/7'), {
          'title': 'New title',
          'starts_at': withOffset(DateTime(2026, 12, 3, 10)),
        });
      },
    );

    test('nothing changed: nothing sent', () async {
      final (h, _) = await calendar();
      final before = CalendarEvent.fromJson(personalEventJson());
      final result = await editorOf(h).save(
        before,
        EventDraft(title: before.title, at: before.at, notes: null),
      );
      expect(result, EventResult.done);
      expect(h.backend.count('PATCH /me/calendar/events/7'), 0);
    });

    test(
      'deleted on another phone: "gone", and the month is read again',
      () async {
        final (h, _) = await calendar();
        h.backend.on(
          'DELETE /me/calendar/events/7',
          const FakeAnswer(404, {
            'error': {
              'code': 'calendar_event_not_found',
              'message': 'This calendar event does not exist.',
              'details': null,
            },
          }),
        );
        final result = await editorOf(h)
            .delete(CalendarEvent.fromJson(personalEventJson()));
        expect(result, EventResult.gone);
        await settle(() => h.backend.count('GET /me/calendar') == 2);
        expect(h.backend.count('GET /me/calendar'), 2);
      },
    );

    test('a time the server refuses is shown under the date', () async {
      final (h, _) = await calendar();
      h.backend.on(
        'POST /me/calendar/events',
        const FakeAnswer(422, {
          'error': {
            'code': 'invalid_event_time',
            'message': 'The event must be within 5 years from today.',
            'details': null,
          },
        }),
      );
      final result = await editorOf(h)
          .save(null, EventDraft(title: 'Far', at: DateTime(2031, 12, 1)));
      expect(result, EventResult.failed);
      final s = h.container.read(eventEditorProvider);
      expect(s.dateError, 'The event must be within 5 years from today.');
      expect(s.message, isNull);
      expect(s.busy, isFalse);
    });

    test('a double tap sends once', () async {
      final (h, _) = await calendar();
      h.backend.on(
        'POST /me/calendar/events',
        FakeAnswer(
          201,
          personalEventJson(),
          const {},
          const Duration(milliseconds: 50),
        ),
      );
      final editor = editorOf(h);
      final d = EventDraft(title: 'Once', at: DateTime(2026, 12, 9, 9));
      final results = await Future.wait([
        editor.save(null, d),
        editor.save(null, d),
      ]);
      expect(results, containsAll([EventResult.done, EventResult.failed]));
      expect(h.backend.count('POST /me/calendar/events'), 1);
    });
  });

  group("add to my phone's calendar", () {
    test('the server file goes to the share sheet as a .ics', () async {
      final (h, sharer) = await calendar();
      h.backend.on(
        'GET /me/calendar.ics',
        const FakeAnswer(200, icsText, icsHeaders),
      );

      expect(await controllerOf(h).export(), isNull);
      expect(sharer.shared.single.text, icsText);
      expect(sharer.shared.single.fileName, 'skincare-calendar.ics');
      expect(sharer.shared.single.mimeType, 'text/calendar');
      expect(stateOf(h).exporting, isFalse);
    });

    test('no connection: said, nothing shared', () async {
      final (h, sharer) = await calendar();
      h.backend.on('GET /me/calendar.ics', const FakeAnswer.unreachable());
      expect(await controllerOf(h).export(), isNotNull);
      expect(sharer.shared, isEmpty);
      expect(stateOf(h).exporting, isFalse);
    });

    test('an answer that is not a calendar file is never shared', () async {
      final (h, sharer) = await calendar();
      h.backend.on(
        'GET /me/calendar.ics',
        const FakeAnswer(200, '<html>oops</html>'),
      );
      expect(
        await controllerOf(h).export(),
        'Something went wrong. Please try again.',
      );
      expect(sharer.shared, isEmpty);
    });

    test('a phone that cannot share: said', () async {
      final (h, sharer) = await calendar();
      sharer.fails = true;
      h.backend.on(
        'GET /me/calendar.ics',
        const FakeAnswer(200, icsText, icsHeaders),
      );
      expect(
        await controllerOf(h).export(),
        'This phone could not share the calendar file.',
      );
    });
  });
}
