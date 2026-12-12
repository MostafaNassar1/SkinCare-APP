import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/appointments_signal.dart';
import '../../../core/format/date_text.dart';
import '../../../core/network/api_exception.dart';
import '../../map/controllers/map_controllers.dart';
import '../../profile/data/profile_repository.dart';
import '../data/appointments_repository.dart';

String? _requestIdOf(ApiException failure) =>
    (failure.status ?? 0) >= 500 ? failure.requestId : null;

// ---------------------------------------------------------------- the list (screens 33, 38)

class AppointmentsState {
  const AppointmentsState({
    this.upcoming,
    this.past,
    this.loading = false,
    this.failure,
  });

  /// Null until read.
  final List<Appointment>? upcoming;
  final List<Appointment>? past;
  final bool loading;
  final ApiException? failure;

  bool get loaded => upcoming != null && past != null;

  /// Screen 38: nothing recorded at all.
  bool get isEmpty => loaded && upcoming!.isEmpty && past!.isEmpty;

  AppointmentsState copyWith({
    List<Appointment>? upcoming,
    List<Appointment>? past,
    bool? loading,
    ApiException? failure,
    bool clearFailure = false,
  }) => AppointmentsState(
    upcoming: upcoming ?? this.upcoming,
    past: past ?? this.past,
    loading: loading ?? this.loading,
    failure: clearFailure ? null : failure ?? this.failure,
  );
}

/// What came of "Mark as done", "Cancel appointment" or "Delete": null message = it went well.
class ActionOutcome {
  const ActionOutcome.done() : ok = true, message = null, requestId = null;
  const ActionOutcome.failed(this.message, {this.requestId}) : ok = false;

  final bool ok;
  final String? message;
  final String? requestId;
}

class AppointmentsController extends Notifier<AppointmentsState> {
  @override
  AppointmentsState build() {
    // a save on screen 34 (or anything else that changed an appointment): read again
    ref.listen(appointmentsChangedSignalProvider, (_, _) => refresh());
    Future.microtask(_load);
    return const AppointmentsState(loading: true);
  }

  AppointmentsRepository get _repository =>
      ref.read(appointmentsRepositoryProvider);

  /// Numbers the loads: only the LAST answer is kept.
  int _loads = 0;

  Future<void> _load() async {
    if (!ref.mounted) return;
    final number = ++_loads;
    state = state.copyWith(loading: true, clearFailure: true);
    // both asked at once; a failure of the second is never left unhandled
    final upcomingAsked = _repository.list(AppointmentList.upcoming);
    final pastAsked = _repository.list(AppointmentList.past);
    unawaited(pastAsked.then<void>((_) {}, onError: (Object _) {}));
    try {
      final upcoming = await upcomingAsked;
      final past = await pastAsked;
      if (!ref.mounted || number != _loads) return;
      state = state.copyWith(upcoming: upcoming, past: past, loading: false);
    } on ApiException catch (failure) {
      if (!ref.mounted || number != _loads) return;
      state = state.copyWith(loading: false, failure: failure);
    }
  }

  /// Reads both lists again, keeping them on screen meanwhile (pull to refresh, a change).
  Future<void> refresh() => _load();
}

final appointmentsProvider =
    NotifierProvider.autoDispose<AppointmentsController, AppointmentsState>(
      AppointmentsController.new,
    );

/// "Mark as done", "Cancel appointment", "I didn't go" and "Delete", on the list (33) and on one
/// appointment opened from the calendar. The state is the appointment being sent (its buttons
/// wait), null when none.
class AppointmentActionsController extends Notifier<int?> {
  @override
  int? build() => null;

  AppointmentsRepository get _repository =>
      ref.read(appointmentsRepositoryProvider);

  /// "Mark as done" (only once its time passed).
  Future<ActionOutcome> complete(Appointment appointment) =>
      _act(appointment, () => _repository.complete(appointment.id));

  /// "Cancel appointment" / "I didn't go".
  Future<ActionOutcome> cancel(Appointment appointment) =>
      _act(appointment, () => _repository.cancel(appointment.id));

  /// "Delete" (a wrong entry).
  Future<ActionOutcome> delete(Appointment appointment) =>
      _act(appointment, () => _repository.delete(appointment.id));

  Future<ActionOutcome> _act(
    Appointment appointment,
    Future<Object?> Function() send,
  ) async {
    if (state != null) return const ActionOutcome.failed(null);
    state = appointment.id;
    // taken now: the calendar must hear of it even if this screen closed meanwhile
    final signal = ref.read(appointmentsChangedSignalProvider.notifier);
    try {
      await send();
      signal.changed(); // this list and the calendar read again
      return const ActionOutcome.done();
    } on ApiException catch (failure) {
      return switch (failure.code) {
        // changed elsewhere (another phone): show what the server has now
        'appointment_not_found' => _changedElsewhere(
          signal,
          'This appointment was already deleted.',
        ),
        'appointment_closed' => _changedElsewhere(
          signal,
          'This appointment was already marked done or cancelled.',
        ),
        _ => ActionOutcome.failed(
          failure.message,
          requestId: _requestIdOf(failure),
        ),
      };
    } finally {
      if (ref.mounted) state = null;
    }
  }

  ActionOutcome _changedElsewhere(
    AppointmentsChangedSignal signal,
    String message,
  ) {
    signal.changed();
    return ActionOutcome.failed(message);
  }
}

final appointmentActionsProvider =
    NotifierProvider.autoDispose<AppointmentActionsController, int?>(
      AppointmentActionsController.new,
    );

/// One appointment (opened from the calendar), read again after any change.
final appointmentProvider = FutureProvider.autoDispose.family<Appointment, int>(
  (ref, id) {
    ref.watch(appointmentsChangedSignalProvider);
    return ref.read(appointmentsRepositoryProvider).get(id);
  },
  retry: (_, _) => null,
);

/// The tag of a scheduled appointment: the next reminder the server will send (24 hours and
/// 2 hours before; one recorded later than a reminder's moment skips it). Null when reminders are
/// off or unknown, or none is left.
String? nextReminderText(
  Appointment appointment,
  DateTime now, {
  required bool? remindersOn,
}) {
  if (remindersOn != true || !appointment.isScheduled) return null;
  final left = appointment.at.difference(now);
  if (left > const Duration(hours: 24)) return 'Reminder the day before';
  if (left > const Duration(hours: 2)) return 'Reminder 2 hours before';
  return null;
}

// ---------------------------------------------------------------- add / change (screen 34)

/// The server's limits (backend schemas/appointment.py, controllers/appointment_controller.py).
abstract final class AppointmentRules {
  static const doctorMax = 150;
  static const notesMax = 1000;

  /// "within 365 days" from now.
  static const daysAhead = 365;

  static DateTime lastDay(DateTime now) =>
      dateOnly(now).add(const Duration(days: daysAhead - 1));
}

/// The form of screen 34 before it is sent.
class AppointmentForm {
  const AppointmentForm({
    required this.placeId,
    required this.at,
    this.doctorName,
    this.notes,
  });

  /// Null = no clinic chosen yet (opened from "+ Add").
  final int? placeId;
  final DateTime at;
  final String? doctorName;
  final String? notes;
}

/// Field messages of screen 34, keyed by field ('place', 'date', 'doctor', 'notes'); empty = can
/// be sent. The same rules as the server, so most mistakes never leave the phone.
Map<String, String> appointmentErrors(AppointmentForm form, DateTime now) {
  final doctor = form.doctorName?.trim() ?? '';
  final notes = form.notes?.trim() ?? '';
  return {
    if (form.placeId == null) 'place': 'Choose the clinic or hospital.',
    if (!form.at.isAfter(now))
      'date': 'Choose a time later than now.'
    else if (dateOnly(form.at).isAfter(AppointmentRules.lastDay(now)))
      'date': 'Choose a date within a year from today.',
    if (doctor.length > AppointmentRules.doctorMax)
      'doctor':
          'Keep the doctor\'s name under ${AppointmentRules.doctorMax} characters.',
    if (notes.length > AppointmentRules.notesMax)
      'notes': 'Keep the notes under ${AppointmentRules.notesMax} characters.',
  };
}

/// The outcome of saving on screen 34.
enum SaveResult {
  /// saved: back to where the form was opened from
  done,

  /// the appointment was deleted or closed meanwhile (another phone): back, said once
  gone,

  /// refused or not sent: the screen stays and shows the message
  failed,
}

class AppointmentEditorState {
  const AppointmentEditorState({
    this.saving = false,
    this.message,
    this.requestId,
    this.dateError,
    this.placeError,
  });

  final bool saving;
  final String? message;
  final String? requestId;

  /// The server refused the time (422 invalid_appointment_time).
  final String? dateError;

  /// The place closed or is not a clinic (404 place_not_found, 422 not_a_clinic).
  final String? placeError;
}

class AppointmentEditorController extends Notifier<AppointmentEditorState> {
  @override
  AppointmentEditorState build() => const AppointmentEditorState();

  AppointmentsRepository get _repository =>
      ref.read(appointmentsRepositoryProvider);

  /// New ([before] null) or changed appointment. The form's own checks ([appointmentErrors]) run
  /// first on the screen.
  Future<SaveResult> save(Appointment? before, AppointmentDraft draft) async {
    if (state.saving) return SaveResult.failed; // a double tap sends once
    state = const AppointmentEditorState(saving: true);
    final signal = ref.read(appointmentsChangedSignalProvider.notifier);
    try {
      if (before == null) {
        await _repository.create(draft);
      } else {
        await _repository.update(before, draft);
      }
      signal.changed();
      if (ref.mounted) state = const AppointmentEditorState();
      return SaveResult.done;
    } on ApiException catch (failure) {
      final SaveResult result;
      final AppointmentEditorState next;
      switch (failure.code) {
        case 'appointment_not_found' || 'appointment_closed':
          signal.changed();
          result = SaveResult.gone;
          next = const AppointmentEditorState();
        case 'invalid_appointment_time':
          result = SaveResult.failed;
          next = AppointmentEditorState(dateError: failure.message);
        case 'place_not_found':
          result = SaveResult.failed;
          next = const AppointmentEditorState(
            placeError:
                'This place is no longer on the map. Choose another one.',
          );
        case 'not_a_clinic':
          result = SaveResult.failed;
          next = AppointmentEditorState(placeError: failure.message);
        default:
          result = SaveResult.failed;
          next = AppointmentEditorState(
            message: failure.message,
            requestId: _requestIdOf(failure),
          );
      }
      if (ref.mounted) state = next;
      return result;
    }
  }

  /// A field the server refused was edited: its message goes.
  void clearPlaceError() {
    if (state.placeError != null) state = const AppointmentEditorState();
  }

  void clearDateError() {
    if (state.dateError != null) state = const AppointmentEditorState();
  }
}

final appointmentEditorProvider =
    NotifierProvider.autoDispose<
      AppointmentEditorController,
      AppointmentEditorState
    >(AppointmentEditorController.new);

/// Whether the server will send this user's appointment reminders (the Profile's "Appointment
/// reminders" switch). Null = unknown (offline): screen 34 then says nothing about it.
final appointmentRemindersProvider = FutureProvider.autoDispose<bool?>((
  ref,
) async {
  try {
    return (await ref.read(profileRepositoryProvider).reminders()).appointments;
  } on ApiException {
    return null;
  }
}, retry: (_, _) => null);

/// "Change" on screen 34: the clinic search (the map's search, clinics only, its own instance so
/// the map's search box keeps its text).
final clinicSearchProvider =
    NotifierProvider.autoDispose<PlaceSearchController, PlaceSearchState>(
      PlaceSearchController.new,
    );
