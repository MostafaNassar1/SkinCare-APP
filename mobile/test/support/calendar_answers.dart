/// The backend's answers for the calendar (screens 31-32), as the real server sends them
/// (backend schemas/calendar.py).
library;

/// A month: every day, with [routine] = day number → (status, scheduled, done); other days have
/// no routine (null), as before a routine was saved.
Map<String, Object?> calendarMonthJson({
  int year = 2026,
  int month = 12,
  String today = '2026-12-04',
  Map<int, (String?, int, int)> routine = const {},
  List<Map<String, Object?>> events = const [],
}) {
  final days = DateTime(year, month + 1, 0).day;
  String two(int n) => n.toString().padLeft(2, '0');
  return {
    'month': '$year-${two(month)}',
    'today': today,
    'days': [
      for (var day = 1; day <= days; day++)
        {
          'date': '$year-${two(month)}-${two(day)}',
          'routine': routine[day]?.$1,
          'scheduled_count': routine[day]?.$2 ?? 0,
          'done_count': routine[day]?.$3 ?? 0,
        },
    ],
    'events': events,
  };
}

/// A personal event ("custom").
Map<String, Object?> personalEventJson({
  int id = 7,
  String title = 'Start the new sunscreen',
  String startsAt = '2026-12-03T09:00:00+02:00',
  String? notes,
  bool remind = true,
  Map<String, Object?>? place,
}) => {
  'kind': 'custom',
  'id': id,
  'title': title,
  'starts_at': startsAt,
  'notes': notes,
  'status': null,
  'place': place,
  'remind': remind,
};

/// A place of the map as the server sends it inside an event.
Map<String, Object?> eventPlaceJson({
  int id = 51,
  String name = 'Pharmacie Mazen',
  String category = 'pharmacy',
}) => {'id': id, 'name': name, 'category': category};

/// An appointment from the tracker (read only in the calendar).
Map<String, Object?> appointmentEventJson({
  int id = 3,
  String title = 'Appointment with Dr. Khoury',
  String startsAt = '2026-12-03T16:00:00+02:00',
  String status = 'scheduled',
  String placeName = 'Rosary Sisters Hospital',
}) => {
  'kind': 'appointment',
  'id': id,
  'title': title,
  'starts_at': startsAt,
  'notes': null,
  'status': status,
  'place': {'id': 40, 'name': placeName, 'category': 'hospital'},
};

/// December 2026 as in the deck: done days, a missed one, today, and two events on the 3rd.
Map<String, Object?> deckMonthJson() => calendarMonthJson(
  routine: {
    1: ('complete', 4, 4),
    2: ('partial', 4, 2),
    3: ('missed', 4, 0),
    4: ('today', 4, 1),
    5: ('planned', 3, 0),
    6: ('rest', 0, 0),
  },
  events: [personalEventJson(), appointmentEventJson()],
);

/// The .ics answer (text/calendar, as the server sends it).
const icsHeaders = {'content-type': 'text/calendar; charset=utf-8'};

const icsText =
    'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//SkinCare App//EN\r\nEND:VCALENDAR\r\n';
