import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/core/device/device_location.dart';
import 'package:skincare/core/device/link_opener.dart';
import 'package:skincare/core/providers.dart';
import 'package:skincare/core/widgets/time_sheet.dart';
import 'package:skincare/features/appointments/controllers/appointments_controllers.dart';
import 'package:skincare/features/appointments/screens/appointment_editor_screen.dart';
import 'package:skincare/features/appointments/screens/appointments_screen.dart';
import 'package:skincare/features/calendar/screens/calendar_screen.dart';
import 'package:skincare/features/map/data/map_tiles.dart';
import 'package:skincare/features/map/screens/map_screen.dart';
import 'package:skincare/features/map/screens/map_widgets.dart' show PlacePin;
import 'package:skincare/features/map/screens/place_sheet.dart';

import '../../support/appointments_answers.dart';
import '../../support/calendar_answers.dart';
import '../../support/fake_backend.dart';
import '../../support/fake_device.dart';
import '../../support/fake_map.dart';
import '../../support/places_answers.dart';
import '../../support/profile_answers.dart';
import '../../support/today_answers.dart';
import '../map/map_screens_test.dart' show FakeLinks, nearStart;
import '../routine/routine_screens_test.dart' show openToday, lastBody;

/// Upcoming: Thursday 10 December, 4:00 PM (local wall clock, whatever the computer's zone).
Map<String, Object?> upcomingJson({int id = 3, String? notes}) =>
    appointmentJson(id: id, at: '2026-12-10T16:00:00', notes: notes);

/// Past and still scheduled: "Did you go?".
Map<String, Object?> waitingJson({int id = 7}) => appointmentJson(
  id: id,
  at: '2026-12-03T16:00:00',
  doctor: null,
  place: appointmentPlaceJson(id: 41, name: 'Hotel Dieu de France'),
);

class TrackerApp {
  TrackerApp(this.backend, this.links);

  final FakeBackend backend;
  final FakeLinks links;
  List<Map<String, Object?>> upcoming = [];
  List<Map<String, Object?>> past = [];
}

/// The app on Friday 4 December 2026, 10:00, Calendar tab open.
Future<TrackerApp> openTracker(
  WidgetTester tester, {
  List<Map<String, Object?>>? upcoming,
  List<Map<String, Object?>> past = const [],
  bool remindersOn = true,
  bool openList = true,
}) async {
  final links = FakeLinks();
  late TrackerApp app;
  await openToday(
    tester,
    routine: todayJson(),
    overrides: [
      clockProvider.overrideWithValue(() => DateTime(2026, 12, 4, 10)),
      linkOpenerProvider.overrideWithValue(links),
      mapTilesProvider.overrideWithValue(BlankTiles()),
      deviceLocationProvider.overrideWithValue(
        FakeLocation()..next = (latitude: 33.8960, longitude: 35.4990),
      ),
    ],
    before: (backend) {
      app = TrackerApp(backend, links)
        ..upcoming = upcoming ?? [upcomingJson()]
        ..past = [...past];
      backend
        ..answers['GET /me/reminders'] = [
          FakeAnswer(200, remindersJson(appointments: remindersOn)),
        ]
        ..serve('GET /me/reminders', (_) {
          return FakeAnswer(200, remindersJson(appointments: remindersOn));
        })
        ..serve(
          'GET /me/appointments',
          (r) => FakeAnswer(
            200,
            r.query['when'] == 'upcoming' ? app.upcoming : app.past,
          ),
        )
        ..on('GET /me/calendar', FakeAnswer(200, deckMonthJson()))
        ..on('GET /places', FakeAnswer(200, nearStart()))
        ..on(
          'GET /places/2',
          FakeAnswer(
            200,
            detailJson(
              id: 2,
              name: 'Clemenceau Medical Center',
              category: 'hospital',
            ),
          ),
        )
        ..on('GET /places/1', FakeAnswer(200, detailJson()));
    },
  );
  await tester.tap(find.text('Calendar').last);
  await tester.pumpAndSettle();
  if (openList) await openMyAppointments(tester);
  return app;
}

Finder key(String name) => find.byKey(ValueKey(name));

Future<void> press(WidgetTester tester, String name) async {
  await tester.ensureVisible(key(name).first);
  await tester.pumpAndSettle();
  await tester.tap(key(name).first);
  await tester.pumpAndSettle();
}

Future<void> openMyAppointments(WidgetTester tester) async {
  final list = find
      .descendant(
        of: find.byType(CalendarScreen),
        matching: find.byType(Scrollable),
      )
      .first;
  for (var i = 0; i < 30 && key('my-appointments').evaluate().isEmpty; i++) {
    await tester.drag(list, const Offset(0, -200));
    await tester.pump(const Duration(milliseconds: 50));
  }
  await press(tester, 'my-appointments');
}

Future<void> choose(WidgetTester tester, String menuItem, int id) async {
  await press(tester, 'more-$id');
  await tester.tap(find.text(menuItem).last);
  await tester.pumpAndSettle();
}

int count(FakeBackend backend, String route) => backend.count(route);

void main() {
  group('33 my appointments', () {
    testWidgets('from the Calendar tab: the upcoming card as in the deck', (
      tester,
    ) async {
      await openTracker(tester);

      expect(find.byType(AppointmentsScreen), findsOneWidget);
      expect(find.text('Upcoming'), findsOneWidget);
      expect(find.text('Rosary Sisters Hospital'), findsOneWidget);
      expect(find.text('DEC'), findsOneWidget);
      expect(find.text('10'), findsOneWidget);
      expect(find.text('Thursday · 4:00 PM · Dr. Khoury'), findsOneWidget);
      expect(find.text('Reminder the day before'), findsOneWidget);
      expect(find.text('Call to reschedule'), findsOneWidget);
      expect(
        find.text(
          'Book by phone with the clinic, then record it here to get reminders.',
        ),
        findsOneWidget,
      );
      expect(find.text('Did you go?'), findsNothing);
      // a pill, never the theme's circle (which cut the word off on the phone)
      expect(
        tester
            .widget<FloatingActionButton>(find.byType(FloatingActionButton))
            .shape,
        isA<StadiumBorder>(),
      );
    });

    testWidgets('no reminder tag when the reminders are off', (tester) async {
      await openTracker(tester, remindersOn: false);
      expect(find.textContaining('Reminder'), findsNothing);
    });

    testWidgets('Call to reschedule dials the place', (tester) async {
      final app = await openTracker(tester);
      await press(tester, 'call-3');
      expect(app.links.opened.single, Uri.parse('tel:+9611565000'));
    });

    testWidgets('Past: "Did you go?" → Mark as done, read again', (
      tester,
    ) async {
      final app = await openTracker(
        tester,
        upcoming: [],
        past: [waitingJson()],
      );
      expect(key('tab-empty'), findsOneWidget, reason: 'no upcoming ones');
      await tester.tap(find.text('Past'));
      await tester.pumpAndSettle();
      expect(find.text('Did you go?'), findsOneWidget);
      expect(find.text('Reminder the day before'), findsNothing);
      expect(key('call-7'), findsNothing, reason: 'nothing to reschedule');
      // side by side, and the menu beside the place (no lonely row for it)
      expect(
        tester.getCenter(key('done-7')).dy,
        tester.getCenter(key('not-gone-7')).dy,
      );
      expect(
        tester.getCenter(key('more-7')).dy,
        lessThan(tester.getCenter(find.text('Did you go?')).dy),
      );

      app.backend.on(
        'POST /me/appointments/7/complete',
        FakeAnswer(200, {...waitingJson(), 'status': 'completed'}),
      );
      app.past = [
        {...waitingJson(), 'status': 'completed'},
      ];
      await press(tester, 'done-7');

      expect(count(app.backend, 'POST /me/appointments/7/complete'), 1);
      expect(find.text('Marked as done'), findsOneWidget);
      expect(find.text('Did you go?'), findsNothing);
      expect(find.text('Done'), findsOneWidget);
    });

    testWidgets("I didn't go = cancelled, no question asked", (tester) async {
      final app = await openTracker(
        tester,
        upcoming: [],
        past: [waitingJson()],
      );
      await tester.tap(find.text('Past'));
      await tester.pumpAndSettle();
      app.backend.on(
        'POST /me/appointments/7/cancel',
        FakeAnswer(200, {...waitingJson(), 'status': 'cancelled'}),
      );
      app.past = [
        {...waitingJson(), 'status': 'cancelled'},
      ];
      await press(tester, 'not-gone-7');
      expect(count(app.backend, 'POST /me/appointments/7/cancel'), 1);
      expect(find.text('Cancelled'), findsOneWidget);
    });

    testWidgets('Cancel appointment asks first; "Keep it" sends nothing', (
      tester,
    ) async {
      final app = await openTracker(tester);
      app.backend.on(
        'POST /me/appointments/3/cancel',
        FakeAnswer(200, {...upcomingJson(), 'status': 'cancelled'}),
      );

      await choose(tester, 'Cancel appointment', 3);
      expect(find.text('Cancel this appointment?'), findsOneWidget);
      await tester.tap(find.text('Keep it'));
      await tester.pumpAndSettle();
      expect(count(app.backend, 'POST /me/appointments/3/cancel'), 0);

      app.upcoming = [];
      app.past = [
        {...upcomingJson(), 'status': 'cancelled'},
      ];
      await choose(tester, 'Cancel appointment', 3);
      await tester.tap(find.text('Cancel appointment').last);
      await tester.pumpAndSettle();
      expect(count(app.backend, 'POST /me/appointments/3/cancel'), 1);
      expect(find.text('Appointment cancelled'), findsOneWidget);
      expect(key('tab-empty'), findsOneWidget);
    });

    testWidgets('Delete the last one: screen 38', (tester) async {
      final app = await openTracker(tester);
      app.backend.on('DELETE /me/appointments/3', const FakeAnswer(204));
      app.upcoming = [];

      await choose(tester, 'Delete', 3);
      await tester.tap(find.text('Delete').last);
      await tester.pumpAndSettle();

      expect(count(app.backend, 'DELETE /me/appointments/3'), 1);
      expect(key('no-appointments'), findsOneWidget);
    });

    testWidgets('a closed one offers only Delete', (tester) async {
      await openTracker(
        tester,
        upcoming: [],
        past: [
          {...upcomingJson(), 'status': 'completed'},
        ],
      );
      await tester.tap(find.text('Past'));
      await tester.pumpAndSettle();
      await press(tester, 'more-3');
      expect(find.text('Delete'), findsOneWidget);
      expect(find.text('Change'), findsNothing);
      expect(find.text('Cancel appointment'), findsNothing);
    });

    testWidgets('deleted on another phone: said, and the list read again', (
      tester,
    ) async {
      final app = await openTracker(tester);
      app.backend.on(
        'DELETE /me/appointments/3',
        FakeAnswer(
          404,
          errorBody('appointment_not_found', 'Appointment not found.'),
        ),
      );
      app.upcoming = [];
      await choose(tester, 'Delete', 3);
      await tester.tap(find.text('Delete').last);
      await tester.pumpAndSettle();
      expect(
        find.text('This appointment was already deleted.'),
        findsOneWidget,
      );
      expect(key('no-appointments'), findsOneWidget);
    });

    testWidgets('no connection: "No connection" and Try again', (tester) async {
      final app = await openTracker(tester, openList: false);
      app.backend.servers.remove('GET /me/appointments');
      app.backend.answers['GET /me/appointments'] = [
        const FakeAnswer.unreachable(),
        const FakeAnswer.unreachable(),
      ];
      await openMyAppointments(tester);
      expect(find.text('No connection'), findsOneWidget);

      app.backend.serve(
        'GET /me/appointments',
        (r) => FakeAnswer(
          200,
          r.query['when'] == 'upcoming' ? app.upcoming : app.past,
        ),
      );
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('Rosary Sisters Hospital'), findsOneWidget);
    });
  });

  group('38 no appointments yet', () {
    testWidgets('the photo, the text, and Find a clinic opens the map', (
      tester,
    ) async {
      await openTracker(tester, upcoming: []);
      expect(find.text('No appointments yet'), findsOneWidget);
      expect(
        tester.widget<Text>(find.text('No appointments yet')).style?.fontFamily,
        'Lora',
        reason: 'the serif title of the deck',
      );
      expect(
        find.text(
          "Booked a visit by phone? Add it here and we'll remind you the day before "
          'and 2 hours before.',
        ),
        findsOneWidget,
      );
      expect(key('add-appointment'), findsNothing);

      await tester.tap(find.text('Find a clinic'));
      await tester.pumpAndSettle();
      await tester.pump(MapScreen.settle + const Duration(milliseconds: 50));
      await tester.pumpAndSettle();
      expect(find.byType(MapScreen), findsOneWidget);
      expect(find.byType(AppointmentsScreen), findsNothing);
    });

    testWidgets('"Add an appointment" opens screen 34 with no place', (
      tester,
    ) async {
      await openTracker(tester, upcoming: []);
      await press(tester, 'add-first-appointment');
      expect(find.byType(AppointmentEditorScreen), findsOneWidget);
      expect(find.text('Choose the place'), findsOneWidget);
    });
  });

  group('34 add or change', () {
    testWidgets('+ Add without a place: saved, named by the doctor', (
      tester,
    ) async {
      final app = await openTracker(tester, upcoming: []);
      await press(tester, 'add-first-appointment');
      await tester.enterText(key('field-doctor'), 'Dr. Haddad');
      final saved = appointmentJson(
        id: 9,
        at: '2026-12-05T09:00:00',
        doctor: 'Dr. Haddad',
        noPlace: true,
      );
      app.backend.on('POST /me/appointments', FakeAnswer(201, saved));
      app.upcoming = [saved];
      await press(tester, 'save-appointment');

      expect(count(app.backend, 'POST /me/appointments'), 1);
      final body = lastBody(app.backend, 'POST /me/appointments');
      expect(body['place_id'], isNull);
      expect(body['doctor_name'], 'Dr. Haddad');
      expect(find.byType(AppointmentEditorScreen), findsNothing);
      expect(find.text('Appointment added'), findsOneWidget);

      final card = find.byKey(const ValueKey('appointment-9'));
      expect(card, findsOneWidget);
      expect(
        find.descendant(of: card, matching: find.text('Dr. Haddad')),
        findsOneWidget,
        reason: 'the doctor is the title, not repeated below',
      );
      expect(
        find.descendant(of: card, matching: find.text('Saturday · 9:00 AM')),
        findsOneWidget,
      );
      expect(find.text('Call to reschedule'), findsNothing, reason: 'no phone');
    });

    testWidgets('no place and no doctor: "Appointment"; cancelling names no '
        'place', (tester) async {
      await openTracker(
        tester,
        upcoming: [
          appointmentJson(
            id: 9,
            at: '2026-12-10T16:00:00',
            doctor: null,
            noPlace: true,
          ),
        ],
      );
      final card = find.byKey(const ValueKey('appointment-9'));
      expect(
        find.descendant(of: card, matching: find.text('Appointment')),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('More for Appointment'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel appointment').last);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Remember to tell the clinic too'),
        findsOneWidget,
      );
    });

    testWidgets('+ Add: the place is optional, chosen by searching', (
      tester,
    ) async {
      final app = await openTracker(tester);
      await press(tester, 'add-appointment');
      expect(find.text('Add appointment'), findsOneWidget);
      // tomorrow, 9:00 AM: 23 hours away
      expect(find.text('Sat 5 Dec'), findsOneWidget);
      expect(find.text('9:00 AM'), findsOneWidget);
      expect(find.text("We'll remind you 2 hours before."), findsOneWidget);

      expect(
        find.text('Optional: the clinic, doctor or hospital on the map'),
        findsOneWidget,
      );

      app.backend.on(
        'GET /places/search',
        FakeAnswer(200, {
          'attribution': osm,
          'places': [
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
      await press(tester, 'change-place');
      expect(find.text('Type at least 2 letters of its name.'), findsOneWidget);
      await tester.enterText(key('clinic-search'), 'rosary');
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(
        app.backend.seen.last.query,
        containsPair('type', 'clinics'),
        reason: 'pharmacies are never offered',
      );
      await tester.tap(key('clinic-40'));
      await tester.pumpAndSettle();
      expect(find.text('Rosary Sisters Hospital'), findsWidgets);

      await tester.enterText(key('field-doctor'), 'Dr. Haddad');
      app.backend.on(
        'POST /me/appointments',
        FakeAnswer(201, upcomingJson(id: 9)),
      );
      app.upcoming = [upcomingJson(), upcomingJson(id: 9)];
      await press(tester, 'save-appointment');

      final body = lastBody(app.backend, 'POST /me/appointments');
      expect(body['place_id'], 40);
      expect(body['doctor_name'], 'Dr. Haddad');
      expect(body['notes'], isNull);
      expect(
        DateTime.parse(body['appointment_at'] as String)
            .isAtSameMomentAs(DateTime(2026, 12, 5, 9)),
        isTrue,
      );
      expect(find.byType(AppointmentEditorScreen), findsNothing);
      expect(find.text('Appointment added'), findsOneWidget);
      expect(find.byKey(const ValueKey('appointment-9')), findsOneWidget);
    });

    testWidgets('date and time: the AM / PM sheet, reminders said truly', (
      tester,
    ) async {
      await openTracker(tester);
      await press(tester, 'add-appointment');
      await press(tester, 'field-time');
      expect(find.byType(TimeSheet), findsOneWidget);
      await tester.tap(key('time-pm'));
      await tester.tap(key('hour-4'));
      await tester.tap(key('minute-30'));
      await tester.tap(key('time-done'));
      await tester.pumpAndSettle();
      expect(find.text('4:30 PM'), findsOneWidget);
      expect(
        find.text("We'll remind you 24 hours and 2 hours before."),
        findsOneWidget,
      );
    });

    testWidgets('reminders off: said, with where to turn them on', (
      tester,
    ) async {
      await openTracker(tester, remindersOn: false);
      await press(tester, 'add-appointment');
      expect(
        find.text(
          'Appointment reminders are off. You can turn them on in Profile, Reminders.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('Change: the place stays, only what changed is sent', (
      tester,
    ) async {
      final app = await openTracker(tester);
      await choose(tester, 'Change', 3);
      expect(find.text('Change appointment'), findsOneWidget);
      expect(key('change-place'), findsNothing);
      expect(find.text('Thu 10 Dec'), findsOneWidget);
      expect(find.text('4:00 PM'), findsOneWidget);

      app.backend.on(
        'PATCH /me/appointments/3',
        FakeAnswer(200, upcomingJson(notes: 'Bring my scan history')),
      );
      await tester.enterText(key('field-notes'), 'Bring my scan history');
      await press(tester, 'save-appointment');
      expect(lastBody(app.backend, 'PATCH /me/appointments/3'), {
        'notes': 'Bring my scan history',
      });
      expect(find.text('Appointment saved'), findsOneWidget);
    });

    testWidgets('a refused time is said under the date', (tester) async {
      final app = await openTracker(tester);
      await choose(tester, 'Change', 3);
      app.backend.on(
        'PATCH /me/appointments/3',
        FakeAnswer(
          422,
          errorBody(
            'invalid_appointment_time',
            'The appointment must be in the future, within 365 days.',
          ),
        ),
      );
      await tester.enterText(key('field-doctor'), 'Dr. Nader');
      await press(tester, 'save-appointment');
      expect(
        find.text('The appointment must be in the future, within 365 days.'),
        findsOneWidget,
      );
      expect(find.byType(AppointmentEditorScreen), findsOneWidget);
    });

    testWidgets('Back with changes asks; Discard leaves without sending', (
      tester,
    ) async {
      final app = await openTracker(tester);
      await press(tester, 'add-appointment');
      await tester.enterText(key('field-notes'), 'Something');
      await tester.pump();
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.text('Discard your changes?'), findsOneWidget);
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(find.byType(AppointmentEditorScreen), findsNothing);
      expect(count(app.backend, 'POST /me/appointments'), 0);
    });
  });

  group('from the calendar and the map', () {
    testWidgets('an appointment in the calendar opens it', (tester) async {
      final app = await openTracker(tester, openList: false);
      app.backend.on(
        'GET /me/appointments/3',
        FakeAnswer(
          200,
          appointmentJson(at: '2026-12-03T16:00:00', status: 'completed'),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('day-3')));
      await tester.pumpAndSettle();
      await press(tester, 'event-3');

      expect(find.byType(AppointmentScreen), findsOneWidget);
      expect(find.text('Done'), findsOneWidget);
      expect(find.text('Thursday · 4:00 PM · Dr. Khoury'), findsOneWidget);

      app.backend.on('DELETE /me/appointments/3', const FakeAnswer(204));
      await choose(tester, 'Delete', 3);
      await tester.tap(find.text('Delete').last);
      await tester.pumpAndSettle();
      expect(find.byType(AppointmentScreen), findsNothing);
      expect(find.byType(CalendarScreen), findsOneWidget);
      expect(
        count(app.backend, 'GET /me/calendar'),
        greaterThan(1),
        reason: 'the calendar read its month again',
      );
    });

    testWidgets('a clinic: "I booked an appointment" opens 34 with it; '
        'a pharmacy has no such link', (tester) async {
      final app = await openTracker(tester, openList: false);
      await tester.tap(find.text('Map').last);
      await tester.pumpAndSettle();
      await tester.pump(MapScreen.settle + const Duration(milliseconds: 50));
      await tester.pumpAndSettle();

      Future<void> openSheet(int id) async {
        await tester.tap(
          find.descendant(of: key('pin-$id'), matching: find.byType(PlacePin)),
        );
        await tester.pumpAndSettle();
        await tester.tap(key('place-card'));
        await tester.pumpAndSettle();
        await tester.drag(find.byType(PlaceSheet), const Offset(0, -3000));
        await tester.pumpAndSettle();
      }

      await openSheet(1);
      expect(key('place-booked'), findsNothing);
      Navigator.of(tester.element(find.byType(PlaceSheet))).pop();
      await tester.pumpAndSettle();

      await openSheet(2);
      await press(tester, 'place-booked');
      expect(find.byType(PlaceSheet), findsNothing);
      expect(find.byType(AppointmentEditorScreen), findsOneWidget);
      expect(find.text('Clemenceau Medical Center'), findsOneWidget);
      expect(find.text('Hospital · Hamra Street, Beirut'), findsOneWidget);

      app.backend.on(
        'POST /me/appointments',
        FakeAnswer(201, upcomingJson(id: 9)),
      );
      await press(tester, 'save-appointment');
      expect(lastBody(app.backend, 'POST /me/appointments')['place_id'], 2);
      expect(find.byType(MapScreen), findsOneWidget);
      expect(
        find.text('View'),
        findsOneWidget,
        reason: 'the list is one tap away',
      );
      // real run 8.2: it stayed until tapped and followed the user to other tabs
      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();
      expect(find.text('View'), findsNothing, reason: 'it closes by itself');
    });
  });

  group('every size', () {
    for (final (name, size) in [
      ('small phone', const Size(360, 640)),
      ('landscape', const Size(800, 360)),
    ]) {
      for (final scale in [1.0, 2.0]) {
        testWidgets('$name at ${scale}x: list, editor and screen 38 fit', (
          tester,
        ) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

          final app = await openTracker(
            tester,
            upcoming: [upcomingJson(notes: 'Bring my scan history')],
            past: [waitingJson()],
          );
          expect(tester.takeException(), isNull);
          expect(key('call-3'), findsOneWidget);
          await tester.tap(find.text('Past'));
          await tester.pumpAndSettle();
          await tester.ensureVisible(key('not-gone-7'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          await choose(tester, 'Change', 7);
          expect(find.byType(AppointmentEditorScreen), findsOneWidget);
          await tester.scrollUntilVisible(
            key('reminder-line'),
            200,
            scrollable: find
                .descendant(
                  of: find.byType(AppointmentEditorScreen),
                  matching: find.byType(Scrollable),
                )
                .first,
          );
          await tester.pumpAndSettle();
          expect(key('save-appointment'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.tap(find.byTooltip('Close'));
          await tester.pumpAndSettle();

          app.upcoming = [];
          app.past = [];
          // not awaited: the answer comes while the test pumps
          unawaited(
            ProviderScope.containerOf(
              tester.element(find.byType(AppointmentsScreen)),
            ).read(appointmentsProvider.notifier).refresh(),
          );
          await tester.pumpAndSettle();
          expect(key('no-appointments'), findsOneWidget);
          await tester.ensureVisible(key('add-first-appointment'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        });
      }
    }
  });
}
