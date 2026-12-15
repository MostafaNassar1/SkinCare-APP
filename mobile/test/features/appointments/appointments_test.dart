import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/core/appointments_signal.dart';
import 'package:skincare/core/auth/session_manager.dart';
import 'package:skincare/core/network/api_exception.dart';
import 'package:skincare/features/appointments/controllers/appointments_controllers.dart';
import 'package:skincare/features/appointments/data/appointments_repository.dart';
import 'package:skincare/features/calendar/controllers/calendar_controllers.dart';

import '../../support/appointments_answers.dart';
import '../../support/calendar_answers.dart';
import '../../support/fake_backend.dart';
import '../../support/profile_answers.dart';
import '../auth/auth_test_support.dart';
import '../routine/routine_test.dart' show settle;

const _list = 'GET /me/appointments';

/// A signed-in user; the two lists are answered by their `when` query.
Future<AuthHarness> signedInWith({
  List<Map<String, Object?>> upcoming = const [],
  List<Map<String, Object?>> past = const [],
}) async {
  final h = AuthHarness();
  await h.session.signIn(
    const TokenPair(accessToken: 'a', refreshToken: 'r', expiresIn: 900),
  );
  serveLists(h, upcoming: upcoming, past: past);
  return h;
}

void serveLists(
  AuthHarness h, {
  List<Map<String, Object?>> upcoming = const [],
  List<Map<String, Object?>> past = const [],
  Duration delay = Duration.zero,
}) => h.backend.serve(
  _list,
  (r) => FakeAnswer(
    200,
    r.query['when'] == 'upcoming' ? upcoming : past,
    const {},
    delay,
  ),
);

Future<AuthHarness> listLoaded({
  List<Map<String, Object?>> upcoming = const [],
  List<Map<String, Object?>> past = const [],
}) async {
  final h = await signedInWith(upcoming: upcoming, past: past);
  h.read(appointmentsProvider);
  await settle(() => stateOf(h).loaded || stateOf(h).failure != null);
  return h;
}

AppointmentsState stateOf(AuthHarness h) =>
    h.container.read(appointmentsProvider);
AppointmentsController listOf(AuthHarness h) =>
    h.container.read(appointmentsProvider.notifier);
AppointmentActionsController actionsOf(AuthHarness h) {
  h.read(appointmentActionsProvider);
  return h.container.read(appointmentActionsProvider.notifier);
}

int? busyOf(AuthHarness h) => h.container.read(appointmentActionsProvider);
AppointmentsRepository repoOf(AuthHarness h) =>
    h.container.read(appointmentsRepositoryProvider);
AppointmentEditorController editorOf(AuthHarness h) {
  h.read(appointmentEditorProvider);
  return h.container.read(appointmentEditorProvider.notifier);
}

int signalOf(AuthHarness h) =>
    h.container.read(appointmentsChangedSignalProvider);

Appointment sample({String at = '2026-12-10T14:00:00Z', String? notes}) =>
    Appointment.fromJson(appointmentJson(at: at, notes: notes));

/// The instant the app sent, wherever the test computer is.
DateTime sentInstant(AuthHarness h, String route) =>
    DateTime.parse(h.lastBody(route)['appointment_at'] as String);

void main() {
  group('reading appointments', () {
    test('an appointment: the server\'s time in the phone\'s local time', () {
      final a = Appointment.fromJson(
        appointmentJson(at: '2026-12-10T16:00:00+02:00', doctor: '  '),
      );
      expect(a.at.isUtc, isFalse);
      expect(a.at, DateTime.utc(2026, 12, 10, 14).toLocal());
      expect(a.doctorName, isNull, reason: 'blank text = nothing');
      expect(a.place!.name, 'Rosary Sisters Hospital');
      expect(a.place!.phoneNumber, '+961 1 565 000');
      expect(a.isScheduled, isTrue);
    });

    test('"Did you go?" only for a scheduled one whose time passed', () {
      final a = sample(); // 10 December 14:00 UTC
      expect(a.waitingForAnswer(DateTime.utc(2026, 12, 10, 13, 59)), isFalse);
      expect(a.waitingForAnswer(DateTime.utc(2026, 12, 10, 14)), isTrue);
      final done = Appointment.fromJson(appointmentJson(status: 'completed'));
      expect(done.waitingForAnswer(DateTime.utc(2027)), isFalse);
      final odd = Appointment.fromJson(appointmentJson(status: 'moved'));
      expect(odd.isScheduled || odd.isCompleted || odd.isCancelled, isFalse);
      expect(odd.waitingForAnswer(DateTime.utc(2027)), isFalse);
    });

    test('both tabs are read at once, each from its own list', () async {
      final h = await listLoaded(
        upcoming: [appointmentJson(id: 1)],
        past: [
          appointmentJson(id: 2, status: 'completed'),
          appointmentJson(id: 3, status: 'cancelled'),
        ],
      );
      expect([for (final a in stateOf(h).upcoming!) a.id], [1]);
      expect([for (final a in stateOf(h).past!) a.id], [2, 3]);
      expect(stateOf(h).loading, isFalse);
      expect(stateOf(h).isEmpty, isFalse);
      expect(
        [for (final r in h.backend.seen) r.query['when']],
        ['upcoming', 'past'],
      );
    });

    test('nothing recorded at all = screen 38', () async {
      final h = await listLoaded();
      expect(stateOf(h).isEmpty, isTrue);
    });

    test('only a past one: not empty (the Past tab has it)', () async {
      final h = await listLoaded(past: [appointmentJson()]);
      expect(stateOf(h).isEmpty, isFalse);
    });

    test('no connection: the failure, nothing invented', () async {
      final h = await signedInWith();
      h.backend.servers.remove(_list);
      h.backend.answers[_list] = [
        const FakeAnswer.unreachable(),
        const FakeAnswer.unreachable(),
      ];
      h.read(appointmentsProvider);
      await settle(() => stateOf(h).failure != null);
      expect(stateOf(h).failure!.isConnectionProblem, isTrue);
      expect(stateOf(h).loaded, isFalse);
      expect(stateOf(h).isEmpty, isFalse, reason: 'unknown is not empty');
    });

    test(
      'only the past list fails: still a failure, not half a list',
      () async {
        final h = await signedInWith();
        h.backend.serve(
          _list,
          (r) => r.query['when'] == 'upcoming'
              ? const FakeAnswer(200, [])
              : const FakeAnswer.unreachable(),
        );
        h.read(appointmentsProvider);
        await settle(() => stateOf(h).failure != null);
        expect(stateOf(h).loaded, isFalse);
      },
    );

    test('a wrong-shaped answer = unexpected_response', () async {
      final h = await signedInWith();
      h.backend.serve(
        _list,
        (_) => const FakeAnswer(200, [
          {'id': 'x'},
        ]),
      );
      h.read(appointmentsProvider);
      await settle(() => stateOf(h).failure != null);
      expect(stateOf(h).failure!.code, ApiException.unexpectedResponse);
    });

    test('an older, slower answer never replaces a newer one', () async {
      final h = await signedInWith();
      var calls = 0;
      h.backend.serve(_list, (r) {
        calls++;
        // the first load (calls 1-2) is slow and holds id 1; the refresh holds id 2
        final slow = calls <= 2;
        return FakeAnswer(
          200,
          r.query['when'] == 'upcoming'
              ? [appointmentJson(id: slow ? 1 : 2)]
              : [],
          const {},
          slow ? const Duration(milliseconds: 300) : Duration.zero,
        );
      });
      h.read(appointmentsProvider);
      await settle(() => calls == 2);
      await listOf(h).refresh();
      expect(stateOf(h).upcoming!.single.id, 2);
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(stateOf(h).upcoming!.single.id, 2, reason: 'the late answer lost');
    });
  });

  group('marking done, cancelling, deleting', () {
    test('mark as done: sent, both lists read again, calendar told', () async {
      final h = await listLoaded(past: [appointmentJson()]);
      h.backend.on(
        'POST /me/appointments/3/complete',
        FakeAnswer(200, appointmentJson(status: 'completed')),
      );
      serveLists(h, past: [appointmentJson(status: 'completed')]);
      final before = signalOf(h);

      final outcome = await actionsOf(h).complete(stateOf(h).past!.single);
      await settle(() => stateOf(h).past!.single.isCompleted);

      expect(outcome.ok, isTrue);
      expect(h.backend.count('POST /me/appointments/3/complete'), 1);
      expect(signalOf(h), before + 1);
      expect(h.backend.count(_list), 4, reason: 'two lists, twice');
      expect(busyOf(h), isNull);
    });

    test('cancel and delete use their own requests', () async {
      final h = await listLoaded(upcoming: [appointmentJson()]);
      h.backend
        ..on(
          'POST /me/appointments/3/cancel',
          FakeAnswer(200, appointmentJson(status: 'cancelled')),
        )
        ..on('DELETE /me/appointments/3', const FakeAnswer(204));
      final a = stateOf(h).upcoming!.single;

      expect((await actionsOf(h).cancel(a)).ok, isTrue);
      expect((await actionsOf(h).delete(a)).ok, isTrue);
      expect(h.backend.count('POST /me/appointments/3/cancel'), 1);
      expect(h.backend.count('DELETE /me/appointments/3'), 1);
    });

    test('a second tap while one is sent does nothing', () async {
      final h = await listLoaded(upcoming: [appointmentJson()]);
      h.backend.on(
        'POST /me/appointments/3/cancel',
        FakeAnswer(
          200,
          appointmentJson(status: 'cancelled'),
          const {},
          const Duration(milliseconds: 100),
        ),
      );
      final a = stateOf(h).upcoming!.single;
      final first = actionsOf(h).cancel(a);
      expect(busyOf(h), 3);
      final second = await actionsOf(h).delete(a);
      expect(second.ok, isFalse);
      expect(second.message, isNull, reason: 'nothing to say');
      expect((await first).ok, isTrue);
      expect(h.backend.count('DELETE /me/appointments/3'), 0);
    });

    test(
      'deleted on another phone: said plainly, the list read again',
      () async {
        final h = await listLoaded(upcoming: [appointmentJson()]);
        h.backend.on(
          'DELETE /me/appointments/3',
          FakeAnswer(
            404,
            errorBody('appointment_not_found', 'Appointment not found.'),
          ),
        );
        serveLists(h);
        final outcome = await actionsOf(h).delete(stateOf(h).upcoming!.single);
        await settle(() => stateOf(h).upcoming!.isEmpty);
        expect(outcome.ok, isFalse);
        expect(outcome.message, 'This appointment was already deleted.');
        expect(stateOf(h).isEmpty, isTrue);
      },
    );

    test('already closed elsewhere: said plainly, read again', () async {
      final h = await listLoaded(past: [appointmentJson()]);
      h.backend.on(
        'POST /me/appointments/3/complete',
        FakeAnswer(
          409,
          errorBody('appointment_closed', 'This appointment is closed.'),
        ),
      );
      final before = signalOf(h);
      final outcome = await actionsOf(h).complete(stateOf(h).past!.single);
      expect(
        outcome.message,
        'This appointment was already marked done or cancelled.',
      );
      expect(signalOf(h), before + 1);
    });

    test('any other refusal: the server\'s words, nothing re-read', () async {
      final h = await listLoaded(past: [appointmentJson()]);
      h.backend.on(
        'POST /me/appointments/3/complete',
        FakeAnswer(
          409,
          errorBody(
            'appointment_not_yet',
            'This appointment has not happened yet.',
          ),
        ),
      );
      final before = signalOf(h);
      final outcome = await actionsOf(h).complete(stateOf(h).past!.single);
      expect(outcome.message, 'This appointment has not happened yet.');
      expect(outcome.requestId, isNull);
      expect(signalOf(h), before);
    });

    test('the calendar reads its month again after a change', () async {
      final h = await listLoaded(upcoming: [appointmentJson()]);
      h.backend.on('GET /me/calendar', FakeAnswer(200, deckMonthJson()));
      h.read(calendarProvider);
      await settle(() => !h.container.read(calendarProvider).loading);
      final months = h.backend.count('GET /me/calendar');
      h.backend
        ..on(
          'POST /me/appointments/3/cancel',
          FakeAnswer(200, appointmentJson(status: 'cancelled')),
        )
        ..answers['GET /me/calendar'] = [FakeAnswer(200, deckMonthJson())];

      await actionsOf(h).cancel(stateOf(h).upcoming!.single);
      await settle(() => h.backend.count('GET /me/calendar') > months);
      expect(h.backend.count('GET /me/calendar'), months + 1);
    });
  });

  group('sending an appointment', () {
    test(
      'a new one: the phone\'s time with its offset, empty texts as null',
      () async {
        final h = await signedInWith();
        h.backend.on(
          'POST /me/appointments',
          FakeAnswer(201, appointmentJson()),
        );
        final at = DateTime(2026, 12, 10, 16, 30);

        await repoOf(h).create(
          AppointmentDraft(
            placeId: 40,
            at: at,
            doctorName: '  ',
            notes: ' Bring the old cream ',
          ),
        );

        final body = h.lastBody('POST /me/appointments');
        expect(body['place_id'], 40);
        expect(body['doctor_name'], isNull);
        expect(body['notes'], 'Bring the old cream');
        final sent = body['appointment_at'] as String;
        expect(
          sent,
          matches(RegExp(r'^2026-12-10T16:30:00(Z|[+-]\d\d:\d\d)$')),
        );
        expect(
          sentInstant(h, 'POST /me/appointments').isAtSameMomentAs(at),
          isTrue,
        );
      },
    );

    test('a change sends only what changed', () async {
      final h = await signedInWith();
      final before = sample(notes: 'Old note');
      h.backend.on(
        'PATCH /me/appointments/3',
        FakeAnswer(200, appointmentJson()),
      );

      await repoOf(h).update(
        before,
        AppointmentDraft(
          placeId: 40,
          at: before.at,
          doctorName: 'Dr. Khoury',
          notes: '',
        ),
      );
      expect(h.lastBody('PATCH /me/appointments/3'), {'notes': null});

      final later = before.at.add(const Duration(hours: 1));
      await repoOf(h).update(
        before,
        AppointmentDraft(
          placeId: 40,
          at: later,
          doctorName: 'Dr. Khoury',
          notes: 'Old note',
        ),
      );
      final body = h.lastBody('PATCH /me/appointments/3');
      expect(body.keys, ['appointment_at']);
      expect(
        sentInstant(h, 'PATCH /me/appointments/3').isAtSameMomentAs(later),
        isTrue,
      );
    });

    test('nothing changed: no request at all', () async {
      final h = await signedInWith();
      final before = sample();
      final same = await repoOf(h).update(
        before,
        AppointmentDraft(
          placeId: 40,
          // seconds are never shown, so they never count as a change
          at: before.at.add(const Duration(seconds: 20)),
          doctorName: ' Dr. Khoury ',
        ),
      );
      expect(identical(same, before), isTrue);
      expect(h.backend.count('PATCH /me/appointments/3'), 0);
    });
  });

  group('saving on screen 34', () {
    AppointmentDraft draft() =>
        AppointmentDraft(placeId: 40, at: DateTime(2026, 12, 10, 16));

    test('saved: done, and the list and calendar are told', () async {
      final h = await signedInWith();
      h.backend.on('POST /me/appointments', FakeAnswer(201, appointmentJson()));
      final before = signalOf(h);
      expect(await editorOf(h).save(null, draft()), SaveResult.done);
      expect(signalOf(h), before + 1);
      expect(h.container.read(appointmentEditorProvider).saving, isFalse);
    });

    test('a double tap sends once', () async {
      final h = await signedInWith();
      h.backend.on(
        'POST /me/appointments',
        FakeAnswer(
          201,
          appointmentJson(),
          const {},
          const Duration(milliseconds: 100),
        ),
      );
      final first = editorOf(h).save(null, draft());
      expect(await editorOf(h).save(null, draft()), SaveResult.failed);
      expect(await first, SaveResult.done);
      expect(h.backend.count('POST /me/appointments'), 1);
    });

    test('a refused time goes under the date', () async {
      final h = await signedInWith();
      h.backend.on(
        'POST /me/appointments',
        FakeAnswer(
          422,
          errorBody('invalid_appointment_time', 'Choose a time in the future.'),
        ),
      );
      expect(await editorOf(h).save(null, draft()), SaveResult.failed);
      final s = h.container.read(appointmentEditorProvider);
      expect(s.dateError, 'Choose a time in the future.');
      expect(s.message, isNull);
      editorOf(h).clearDateError();
      expect(h.container.read(appointmentEditorProvider).dateError, isNull);
    });

    test(
      'a place gone from the map or not a clinic goes on the place',
      () async {
        final h = await signedInWith();
        h.backend
          ..on(
            'POST /me/appointments',
            FakeAnswer(404, errorBody('place_not_found', 'Place not found.')),
          )
          ..on(
            'POST /me/appointments',
            FakeAnswer(
              422,
              errorBody(
                'not_a_clinic',
                'Appointments are for clinics, doctors and hospitals.',
              ),
            ),
          );
        await editorOf(h).save(null, draft());
        expect(
          h.container.read(appointmentEditorProvider).placeError,
          'This place is no longer on the map. Choose another one.',
        );
        await editorOf(h).save(null, draft());
        expect(
          h.container.read(appointmentEditorProvider).placeError,
          'Appointments are for clinics, doctors and hospitals.',
        );
        editorOf(h).clearPlaceError();
        expect(h.container.read(appointmentEditorProvider).placeError, isNull);
      },
    );

    test('changed on another phone meanwhile: gone, lists told', () async {
      final h = await signedInWith();
      h.backend.on(
        'PATCH /me/appointments/3',
        FakeAnswer(
          409,
          errorBody('appointment_closed', 'This appointment is closed.'),
        ),
      );
      final before = signalOf(h);
      final appointment = sample();
      expect(
        await editorOf(h).save(
          appointment,
          AppointmentDraft(placeId: 40, at: appointment.at, notes: 'new'),
        ),
        SaveResult.gone,
      );
      expect(signalOf(h), before + 1);
    });

    test('a server crash: its message and the request id', () async {
      final h = await signedInWith();
      h.backend.on(
        'POST /me/appointments',
        FakeAnswer(
          500,
          errorBody('internal_error', 'Something went wrong.'),
          const {'x-request-id': 'abcdef1234567890'},
        ),
      );
      expect(await editorOf(h).save(null, draft()), SaveResult.failed);
      final s = h.container.read(appointmentEditorProvider);
      expect(s.message, 'Something went wrong.');
      expect(s.requestId, isNotNull);
    });
  });

  group('the form\'s own checks (the server\'s rules)', () {
    final now = DateTime(2026, 12, 4, 10);

    test('a complete form passes', () {
      expect(
        appointmentErrors(
          AppointmentForm(placeId: 40, at: DateTime(2026, 12, 10, 16)),
          now,
        ),
        isEmpty,
      );
    });

    test('no place is fine (optional); a past time, too long texts', () {
      final errors = appointmentErrors(
        AppointmentForm(
          placeId: null,
          at: DateTime(2026, 12, 4, 9),
          doctorName: 'D' * 151,
          notes: 'n' * 1001,
        ),
        now,
      );
      expect(
        errors.keys,
        unorderedEquals(['date', 'doctor', 'notes']),
      );
      expect(errors['date'], 'Choose a time later than now.');
    });

    test('the limits themselves are allowed', () {
      expect(
        appointmentErrors(
          AppointmentForm(
            placeId: 1,
            at: DateTime(2027, 12, 3, 23, 55),
            doctorName: 'D' * 150,
            notes: '${'n' * 1000}   ',
          ),
          now,
        ),
        isEmpty,
      );
    });

    test('more than a year ahead is refused', () {
      expect(
        appointmentErrors(
          AppointmentForm(placeId: 1, at: DateTime(2027, 12, 4, 9)),
          now,
        )['date'],
        'Choose a date within a year from today.',
      );
    });
  });

  group('the reminder tag', () {
    test('the next reminder the server will send, none when off or past', () {
      final a = sample(); // 10 December 14:00 UTC
      String? at(DateTime now, {bool? on = true}) =>
          nextReminderText(a, now, remindersOn: on);
      expect(at(DateTime.utc(2026, 12, 9, 13)), 'Reminder the day before');
      expect(at(DateTime.utc(2026, 12, 9, 14)), 'Reminder 2 hours before');
      expect(at(DateTime.utc(2026, 12, 10, 11, 59)), 'Reminder 2 hours before');
      expect(at(DateTime.utc(2026, 12, 10, 12)), isNull);
      expect(at(DateTime.utc(2026, 12, 9), on: false), isNull);
      expect(at(DateTime.utc(2026, 12, 9), on: null), isNull);
      final cancelled = Appointment.fromJson(
        appointmentJson(status: 'cancelled'),
      );
      expect(
        nextReminderText(
          cancelled,
          DateTime.utc(2026, 12, 9),
          remindersOn: true,
        ),
        isNull,
      );
    });
  });

  group('screen 34\'s reminder line', () {
    test('the profile\'s switch, or null when unknown', () async {
      final h = await signedInWith();
      h.backend.on(
        'GET /me/reminders',
        FakeAnswer(200, remindersJson(appointments: false)),
      );
      expect(await h.read(appointmentRemindersProvider.future), isFalse);

      final offline = await signedInWith();
      offline.backend.on('GET /me/reminders', const FakeAnswer.unreachable());
      expect(await offline.read(appointmentRemindersProvider.future), isNull);
    });
  });
}
