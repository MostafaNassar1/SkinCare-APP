import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/appointments_signal.dart';
import '../../../core/care_signal.dart';
import '../../../core/device/file_sharer.dart';
import '../../../core/format/date_text.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/providers.dart';
import '../../map/controllers/map_controllers.dart';
import '../data/calendar_repository.dart';

/// The logic of the calendar (screens 31-32). The server judges every day (the same judgement as
/// the streak) and keeps the events; the app shows one month at a time, the chosen day's events,
/// and adds, edits or deletes the user's PERSONAL events (appointments belong to the appointment
/// tracker, Phase 5 Step 6).

/// The request id is shown only for server failures (5xx), where it helps find the log line.
String? _requestIdOf(ApiException failure) =>
    (failure.status ?? 0) >= 500 ? failure.requestId : null;

/// The server's limits for a personal event (backend schemas/calendar.py and appointment.py).
abstract final class EventRules {
  static const titleMax = 150;
  static const notesMax = 1000;

  /// The server refuses events more than 5 years (5 x 365 days) away; the date picker and the
  /// month arrows stay one day inside that.
  static const daysAway = 365 * 5 - 1;

  static DateTime firstDay(DateTime today) =>
      dateOnly(today).subtract(const Duration(days: daysAway));
  static DateTime lastDay(DateTime today) =>
      dateOnly(today).add(const Duration(days: daysAway));
}

/// Field messages of screen 32, keyed by field ('title', 'notes', 'date'); empty = can be sent.
Map<String, String> eventErrors(EventDraft draft, DateTime now) {
  final title = draft.title.trim();
  final notes = draft.notes?.trim() ?? '';
  final day = dateOnly(draft.at);
  return {
    if (title.isEmpty)
      'title': 'Give your event a title.'
    else if (title.length > EventRules.titleMax)
      'title': 'Keep the title under ${EventRules.titleMax} characters.',
    if (notes.length > EventRules.notesMax)
      'notes': 'Keep the notes under ${EventRules.notesMax} characters.',
    if (day.isBefore(EventRules.firstDay(now)) ||
        day.isAfter(EventRules.lastDay(now)))
      'date': 'Choose a date within 5 years from today.',
  };
}

class CalendarState {
  const CalendarState({
    required this.shown,
    required this.selected,
    required this.phoneToday,
    this.month,
    this.loading = false,
    this.failure,
    this.exporting = false,
  });

  /// The first day of the month on screen.
  final DateTime shown;

  /// The day whose events are listed under the grid.
  final DateTime selected;

  /// The phone's today when the calendar opened (used until the server's arrives).
  final DateTime phoneToday;

  /// The server's answer for [shown]; null while it is read for the first time or cannot be read.
  final CalendarMonth? month;
  final bool loading;

  /// The last read failed (what was shown before stays, if it was the same month).
  final ApiException? failure;
  final bool exporting;

  /// The user's today: the server's (their profile's time zone), else the phone's.
  DateTime get today => month?.today ?? phoneToday;

  bool get canGoBack => _monthsBetween(phoneToday, shown) > -_monthsAway;
  bool get canGoForward => _monthsBetween(phoneToday, shown) < _monthsAway;

  static const _monthsAway = 60; // the 5-year limit of the events

  static int _monthsBetween(DateTime from, DateTime to) =>
      (to.year - from.year) * 12 + to.month - from.month;

  CalendarState copyWith({
    DateTime? shown,
    DateTime? selected,
    CalendarMonth? month,
    bool clearMonth = false,
    bool? loading,
    ApiException? failure,
    bool clearFailure = false,
    bool? exporting,
  }) => CalendarState(
    shown: shown ?? this.shown,
    selected: selected ?? this.selected,
    phoneToday: phoneToday,
    month: clearMonth ? null : (month ?? this.month),
    loading: loading ?? this.loading,
    failure: clearFailure ? null : (failure ?? this.failure),
    exporting: exporting ?? this.exporting,
  );
}

class CalendarController extends Notifier<CalendarState> {
  @override
  CalendarState build() {
    // a saved routine (or a paused / resumed step) changes the planned days
    ref.listen(careChangedSignalProvider, (_, _) => refresh());
    // the appointments are shown on their days
    ref.listen(appointmentsChangedSignalProvider, (_, _) => refresh());
    final today = dateOnly(ref.read(clockProvider)());
    Future.microtask(_load);
    return CalendarState(
      shown: DateTime(today.year, today.month),
      selected: today,
      phoneToday: today,
      loading: true,
    );
  }

  CalendarRepository get _repository => ref.read(calendarRepositoryProvider);

  /// Numbers the loads: only the LAST one's answer is kept (the user can flip months faster than
  /// the server answers).
  int _loads = 0;

  /// How many reads have started so far (the screen uses it to tell whether the month was read
  /// while it was hidden).
  int get reads => _loads;

  Future<void> _load() async {
    // the calendar closed meanwhile (e.g. a save finished after a logout): nothing to update
    if (!ref.mounted) return;
    final number = ++_loads;
    final shown = state.shown;
    state = state.copyWith(loading: true, clearFailure: true);
    try {
      final month = await _repository.month(shown);
      if (!ref.mounted || number != _loads) return;
      state = state.copyWith(month: month, loading: false);
    } on ApiException catch (failure) {
      if (!ref.mounted || number != _loads) return;
      state = state.copyWith(loading: false, failure: failure);
    }
  }

  /// Reads the shown month again, keeping it on screen meanwhile (tab opened again, app resumed,
  /// an event saved, pull to refresh).
  Future<void> refresh() => _load();

  void previousMonth() {
    if (state.canGoBack) {
      _show(DateTime(state.shown.year, state.shown.month - 1));
    }
  }

  void nextMonth() {
    if (state.canGoForward) {
      _show(DateTime(state.shown.year, state.shown.month + 1));
    }
  }

  /// Back to this month, today selected.
  void goToToday() {
    final today = state.today;
    if (state.shown.year == today.year && state.shown.month == today.month) {
      select(today);
      return;
    }
    _show(DateTime(today.year, today.month), select: today);
  }

  void select(DateTime day) => state = state.copyWith(selected: dateOnly(day));

  /// After an event was saved: its day is chosen (its month shown) and read again.
  Future<void> showDay(DateTime day) async {
    if (!ref.mounted) return;
    final shown = state.shown;
    if (shown.year == day.year && shown.month == day.month) {
      select(day);
      await _load();
    } else {
      _show(DateTime(day.year, day.month), select: dateOnly(day));
    }
  }

  /// Another month: its first day is selected (today in the current month); the old month's
  /// marks are cleared at once, never drawn on the new grid.
  void _show(DateTime month, {DateTime? select}) {
    final today = state.today;
    final inMonth = today.year == month.year && today.month == month.month;
    state = state.copyWith(
      shown: month,
      selected: select ?? (inMonth ? today : month),
      clearMonth: true,
    );
    unawaited(_load());
  }

  /// "Add to my phone's calendar": the server's .ics file to the share sheet. Null when it went
  /// well (or the sheet was closed), else what to tell the user.
  Future<String?> export() async {
    if (state.exporting) return null;
    state = state.copyWith(exporting: true);
    final sharer = ref.read(fileSharerProvider);
    try {
      final ics = await _repository.exportIcs();
      await sharer.shareText(
        text: ics,
        fileName: 'skincare-calendar.ics',
        mimeType: 'text/calendar',
        subject: 'SkinCare calendar',
      );
      return null;
    } on ApiException catch (failure) {
      return failure.message;
    } on Object {
      return 'This phone could not share the calendar file.';
    } finally {
      if (ref.mounted) state = state.copyWith(exporting: false);
    }
  }
}

final calendarProvider =
    NotifierProvider.autoDispose<CalendarController, CalendarState>(
      CalendarController.new,
    );

/// The outcome of saving or deleting on screen 32.
enum EventResult {
  /// saved or deleted: back to the calendar
  done,

  /// the event was deleted meanwhile (e.g. on another phone): back to the calendar, said once
  gone,

  /// refused or not sent: the screen stays and shows [EventEditorState.message]
  failed,
}

class EventEditorState {
  const EventEditorState({
    this.busy = false,
    this.message,
    this.requestId,
    this.dateError,
    this.placeError,
  });

  /// Saving or deleting.
  final bool busy;
  final String? message;
  final String? requestId;

  /// The server refused the time (422 invalid_event_time).
  final String? dateError;

  /// The chosen place closed or disappeared meanwhile (404 place_not_found).
  final String? placeError;
}

/// The place search of screen 32: every kind of place, pharmacies too (unlike appointments).
final eventPlaceSearchProvider =
    NotifierProvider.autoDispose<PlaceSearchController, PlaceSearchState>(
      PlaceSearchController.new,
    );

class EventEditorController extends Notifier<EventEditorState> {
  @override
  EventEditorState build() => const EventEditorState();

  CalendarRepository get _repository => ref.read(calendarRepositoryProvider);

  /// New ([before] null) or changed event. The form's own checks ([eventErrors]) run first on
  /// the screen; this sends and reads the answer.
  Future<EventResult> save(CalendarEvent? before, EventDraft draft) =>
      _run(() async {
        final cleaned = EventDraft(
          title: draft.title.trim(),
          at: draft.at,
          notes: draft.notes,
          place: draft.place,
          remind: draft.remind,
        );
        if (before == null) {
          await _repository.createEvent(cleaned);
        } else {
          await _repository.updateEvent(before, cleaned);
        }
      }, showDay: draft.at);

  Future<EventResult> delete(CalendarEvent event) =>
      _run(() => _repository.deleteEvent(event.id));

  /// [showDay]: the day the calendar shows afterwards (the saved event's day).
  Future<EventResult> _run(
    Future<void> Function() send, {
    DateTime? showDay,
  }) async {
    if (state.busy) return EventResult.failed; // a double tap sends once
    state = const EventEditorState(busy: true);
    // taken now: the calendar must hear of the change even if this screen closed meanwhile
    final calendar = ref.read(calendarProvider.notifier);
    try {
      await send();
      if (ref.mounted) state = const EventEditorState();
      unawaited(
        showDay == null ? calendar.refresh() : calendar.showDay(showDay),
      );
      return EventResult.done;
    } on ApiException catch (failure) {
      if (failure.code == 'calendar_event_not_found') {
        if (ref.mounted) state = const EventEditorState();
        unawaited(calendar.refresh());
        return EventResult.gone;
      }
      if (ref.mounted) {
        state = failure.code == 'invalid_event_time'
            ? EventEditorState(dateError: failure.message)
            : failure.code == 'place_not_found'
            ? EventEditorState(placeError: failure.message)
            : EventEditorState(
                message: failure.message,
                requestId: _requestIdOf(failure),
              );
      }
      return EventResult.failed;
    }
  }
}

final eventEditorProvider =
    NotifierProvider.autoDispose<EventEditorController, EventEditorState>(
      EventEditorController.new,
    );
