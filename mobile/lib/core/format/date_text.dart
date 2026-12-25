/// Dates and times as the app writes them (English only, like every text of the app). One place,
/// so the Today, Profile, inbox and Calendar screens always agree.
library;

const weekdayNames = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

const monthNames = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

String _short(String name) => name.substring(0, 3);

/// "Wednesday 2 December".
String longDateText(DateTime day) =>
    '${weekdayNames[day.weekday - 1]} ${day.day} ${monthNames[day.month - 1]}';

/// "28 Nov".
String shortDateText(DateTime day) =>
    '${day.day} ${_short(monthNames[day.month - 1])}';

/// "14 Mar 2003".
String dayText(DateTime day) => '${shortDateText(day)} ${day.year}';

/// "Thu 3 Dec".
String weekdayDateText(DateTime day) =>
    '${_short(weekdayNames[day.weekday - 1])} ${shortDateText(day)}';

/// "December 2026".
String monthTitle(DateTime month) =>
    '${monthNames[month.month - 1]} ${month.year}';

/// "4:30 PM", "12:05 AM" (just after midnight), "12:00 PM" (noon): the 12-hour clock with AM / PM,
/// the student's choice for the calendar (2026-12-10), and for the reminder times since the real
/// phone test (2026-12-25).
String hourMinuteText(int hour, int minute) {
  final twelve = hour % 12 == 0 ? 12 : hour % 12;
  final half = hour < 12 ? 'AM' : 'PM';
  return '$twelve:${minute.toString().padLeft(2, '0')} $half';
}

/// [hourMinuteText] of a date and time.
String clockText(DateTime time) => hourMinuteText(time.hour, time.minute);

/// The same calendar day (the time is ignored).
bool sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// The day alone, at midnight (no time zone change).
DateTime dateOnly(DateTime time) => DateTime(time.year, time.month, time.day);

/// A wall-clock time on the phone with the phone's offset ON THAT DATE (summer time included):
/// "2026-12-03T09:00:00+02:00".
String withOffset(DateTime time) {
  final local = DateTime(
    time.year,
    time.month,
    time.day,
    time.hour,
    time.minute,
  );
  final offset = local.timeZoneOffset;
  final sign = offset.isNegative ? '-' : '+';
  final minutes = offset.inMinutes.abs();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${local.year.toString().padLeft(4, '0')}-${two(local.month)}-${two(local.day)}'
      'T${two(local.hour)}:${two(local.minute)}:00'
      '$sign${two(minutes ~/ 60)}:${two(minutes % 60)}';
}
