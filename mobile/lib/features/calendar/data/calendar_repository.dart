import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/format/date_text.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/providers.dart';

// withOffset moved to core (appointments use it too); exported so callers keep working
export '../../../core/format/date_text.dart' show withOffset;

/// The calendar (screens 31-32, deck v2): each day's routine, appointments and personal events.
///
/// Times: the server sends every time in the user's time zone ("2026-12-03T16:00:00+02:00"), and
/// the app keeps the WALL CLOCK it reads there (16:00 on 3 December). The server groups the month
/// by that same zone, so an event is always shown on the day the server put it in. The profile's
/// zone follows the phone's (ProfileGate sends it at every start), so a time the user picks on
/// the phone is sent with the phone's offset for that date.

/// How a day's routine went, as the server judged it (the same judgement as the streak).
enum DayRoutine {
  /// every step planned for the day was ticked (a streak day)
  complete,

  /// some steps ticked, not all
  partial,

  /// steps were planned, none was ticked
  missed,

  /// today, not finished yet
  today,

  /// a future day with steps
  planned,

  /// no step planned that day (e.g. a night without retinol)
  rest,

  /// no routine on that day, or a status this app version does not know: no mark
  none;

  static DayRoutine parse(String? value) => switch (value) {
    'complete' => complete,
    'partial' => partial,
    'missed' => missed,
    'today' => today,
    'planned' => planned,
    'rest' => rest,
    _ => none,
  };
}

class CalendarDay {
  const CalendarDay({
    required this.date,
    required this.routine,
    required this.scheduled,
    required this.done,
  });

  factory CalendarDay.fromJson(Json json) => CalendarDay(
    date: DateTime.parse(json['date'] as String),
    routine: DayRoutine.parse(json['routine'] as String?),
    scheduled: (json['scheduled_count'] as num).toInt(),
    done: (json['done_count'] as num).toInt(),
  );

  final DateTime date;
  final DayRoutine routine;
  final int scheduled;
  final int done;
}

/// A place of the map an event is at (any kind: a pharmacy too).
class EventPlace {
  const EventPlace({
    required this.id,
    required this.name,
    required this.category,
  });

  factory EventPlace.fromJson(Json json) => EventPlace(
    id: (json['id'] as num).toInt(),
    name: json['name'] as String,
    category: json['category'] as String,
  );

  final int id;
  final String name;

  /// clinic, doctor, hospital or pharmacy.
  final String category;
}

/// An appointment (from the appointment tracker, read only here) or a personal event.
class CalendarEvent {
  const CalendarEvent({
    required this.kind,
    required this.id,
    required this.title,
    required this.at,
    this.notes,
    this.status,
    this.place,
    this.remind = false,
  });

  factory CalendarEvent.fromJson(Json json) {
    final place = json['place'] as Json?;
    return CalendarEvent(
      kind: json['kind'] as String,
      id: (json['id'] as num).toInt(),
      title: json['title'] as String,
      at: wallClock(json['starts_at'] as String),
      notes: json['notes'] as String?,
      status: json['status'] as String?,
      place: place == null ? null : EventPlace.fromJson(place),
      remind: json['remind'] as bool? ?? false,
    );
  }

  /// "appointment" or "custom" (a personal event); an unknown kind is shown but never edited.
  final String kind;
  final int id;
  final String title;

  /// In the user's time zone (see the top of this file).
  final DateTime at;
  final String? notes;

  /// Appointments only: scheduled, completed or cancelled.
  final String? status;

  /// The map place, if one was chosen (appointments and, since 2026-12-25, personal events).
  final EventPlace? place;
  String? get placeName => place?.name;

  /// Personal events: the server reminds 2 hours before (migration 0024).
  final bool remind;

  bool get isPersonal => kind == 'custom';
  bool get isAppointment => kind == 'appointment';
  bool get isCancelled => status == 'cancelled';
}

class CalendarMonth {
  const CalendarMonth({
    required this.month,
    required this.today,
    required this.days,
    required this.events,
  });

  factory CalendarMonth.fromJson(Json json) {
    final parts = (json['month'] as String).split('-');
    return CalendarMonth(
      month: DateTime(int.parse(parts[0]), int.parse(parts[1])),
      today: DateTime.parse(json['today'] as String),
      days: [
        for (final day in json['days'] as List)
          CalendarDay.fromJson(day as Json),
      ],
      events: [
        for (final event in json['events'] as List)
          CalendarEvent.fromJson(event as Json),
      ],
    );
  }

  /// The first day of the month.
  final DateTime month;

  /// The user's today (in their time zone, which may differ from the phone's for a moment).
  final DateTime today;
  final List<CalendarDay> days;

  /// In time order (the server sorts them).
  final List<CalendarEvent> events;

  CalendarDay? day(DateTime date) {
    for (final day in days) {
      if (sameDay(day.date, date)) return day;
    }
    return null;
  }

  List<CalendarEvent> eventsOn(DateTime date) => [
    for (final event in events)
      if (sameDay(event.at, date)) event,
  ];
}

/// What the user typed on screen 32.
class EventDraft {
  const EventDraft({
    required this.title,
    required this.at,
    this.notes,
    this.place,
    this.remind = true,
  });

  final String title;

  /// A wall-clock time on the phone.
  final DateTime at;

  /// Null or empty = no notes.
  final String? notes;

  /// Optional: a place of the map (the student's request, real phone 2026-12-25).
  final EventPlace? place;

  /// "Remind me 2 hours before" (on for a new event).
  final bool remind;
}

/// The month in the server's form: "2026-03".
String monthKey(DateTime month) =>
    '${month.year}-${month.month.toString().padLeft(2, '0')}';

/// "2026-12-03T16:00:00+02:00" → 16:00 on 3 December (the offset is not applied: see the top).
DateTime wallClock(String text) {
  final match = RegExp(r'^(\d{4})-(\d\d)-(\d\d)[T ](\d\d):(\d\d)')
      .firstMatch(text);
  if (match == null) throw FormatException('Not a date and time', text);
  int part(int i) => int.parse(match.group(i)!);
  return DateTime(part(1), part(2), part(3), part(4), part(5));
}

class CalendarRepository {
  const CalendarRepository(this._api);

  final ApiClient _api;

  Future<CalendarMonth> month(DateTime month) async => _parse(
    '/me/calendar',
    await _api.getMap('/me/calendar', query: {'month': monthKey(month)}),
    CalendarMonth.fromJson,
  );

  Future<CalendarEvent> createEvent(EventDraft draft) async => _parse(
    '/me/calendar/events',
    await _api.post(
      '/me/calendar/events',
      body: {
        'title': draft.title,
        'starts_at': withOffset(draft.at),
        'notes': _notes(draft.notes),
        'place_id': draft.place?.id,
        'remind': draft.remind,
      },
    ),
    CalendarEvent.fromJson,
  );

  /// Sends ONLY what changed from [before] (the server changes only the fields it receives; empty
  /// notes = null clears them). Nothing changed = no request, [before] is returned.
  Future<CalendarEvent> updateEvent(
    CalendarEvent before,
    EventDraft draft,
  ) async {
    final body = <String, Object?>{
      if (draft.title != before.title) 'title': draft.title,
      if (draft.at != before.at) 'starts_at': withOffset(draft.at),
      if (_notes(draft.notes) != _notes(before.notes))
        'notes': _notes(draft.notes),
      // null clears the place
      if (draft.place?.id != before.place?.id) 'place_id': draft.place?.id,
      if (draft.remind != before.remind) 'remind': draft.remind,
    };
    if (body.isEmpty) return before;
    final path = '/me/calendar/events/${before.id}';
    return _parse(
      path,
      await _api.patch(path, body: body),
      CalendarEvent.fromJson,
    );
  }

  Future<void> deleteEvent(int id) async {
    await _api.delete('/me/calendar/events/$id');
  }

  /// The .ics file (appointments + personal events, the last 30 days and the next year).
  Future<String> exportIcs() async {
    final answer = await _api.send(
      'GET',
      '/me/calendar.ics',
      options: Options(responseType: ResponseType.plain),
    );
    if (answer is String && answer.startsWith('BEGIN:VCALENDAR')) return answer;
    throw _unexpected('/me/calendar.ics');
  }

  static String? _notes(String? notes) {
    final trimmed = notes?.trim() ?? '';
    return trimmed.isEmpty ? null : trimmed;
  }

  /// A 200 answer that is not what the server promises: one clear error, never a crash.
  static T _parse<T>(String path, Json? json, T Function(Json) read) {
    try {
      return read(json!);
    } on TypeError {
      throw _unexpected(path);
    } on FormatException {
      throw _unexpected(path);
    }
  }

  static ApiException _unexpected(String path) => ApiException(
    code: ApiException.unexpectedResponse,
    message: 'Something went wrong. Please try again.',
    details: {'path': path},
  );
}

final calendarRepositoryProvider = Provider<CalendarRepository>(
  (ref) => CalendarRepository(ref.watch(apiClientProvider)),
);
