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

/// "09:05" (24-hour clock, as in the deck).
String clockText(DateTime time) =>
    '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';

/// The same calendar day (the time is ignored).
bool sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// The day alone, at midnight (no time zone change).
DateTime dateOnly(DateTime time) => DateTime(time.year, time.month, time.day);
