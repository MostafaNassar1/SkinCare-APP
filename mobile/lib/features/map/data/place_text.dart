/// How the map screens write distances and opening hours, and the links they open (the phone's
/// dialer, its maps app, a website). One place, tested on its own.
library;

import 'dart:math' as math;

/// The straight-line distance in km between two points (haversine, as the server measures it),
/// e.g. from the user's position to a place on the map.
double distanceKmBetween(
  double latitude1,
  double longitude1,
  double latitude2,
  double longitude2,
) {
  const earthKm = 6371.0;
  double radians(double degrees) => degrees * math.pi / 180;
  final dLat = radians(latitude2 - latitude1);
  final dLon = radians(longitude2 - longitude1);
  final a =
      math.pow(math.sin(dLat / 2), 2) +
      math.cos(radians(latitude1)) *
          math.cos(radians(latitude2)) *
          math.pow(math.sin(dLon / 2), 2);
  return 2 * earthKm * math.asin(math.sqrt(a));
}

/// "350 m" below 1 km, then "1.2 km" (straight line: the server measures it so).
String distanceText(double km) {
  if (km < 1) {
    final metres = (km * 1000 / 10).round() * 10;
    return '${metres < 10 ? 10 : metres} m';
  }
  return '${km < 10 ? km.toStringAsFixed(1) : km.round()} km';
}

const _days = {
  'Mo': 'Mon',
  'Tu': 'Tue',
  'We': 'Wed',
  'Th': 'Thu',
  'Fr': 'Fri',
  'Sa': 'Sat',
  'Su': 'Sun',
  'PH': 'Public holidays',
};

final _dayToken = RegExp(r'\b(Mo|Tu|We|Th|Fr|Sa|Su|PH)\b');

/// The days part of a rule: only day names, ranges and lists ("Mo-Fr", "Sa,Su", "PH").
final _daysPart = RegExp(
  r'^((?:Mo|Tu|We|Th|Fr|Sa|Su|PH)(?:\s*[-,]\s*(?:Mo|Tu|We|Th|Fr|Sa|Su|PH))*)\s+(.+)$',
);

/// OpenStreetMap's opening hours in plain English, one line per rule:
/// "Mo-Sa 08:00-22:00; Su off" → ["Mon–Sat: 08:00–22:00", "Sun: closed"], "24/7" → ["Open 24 hours"].
/// A rule this does not understand is shown as it is written (never hidden, never guessed).
List<String> openingHoursLines(String hours) {
  final lines = <String>[];
  for (final raw in hours.split(';')) {
    final rule = raw.trim();
    if (rule.isEmpty) continue;
    if (rule == '24/7') {
      lines.add('Open 24 hours');
      continue;
    }
    final match = _daysPart.firstMatch(rule);
    if (match == null) {
      lines.add(rule);
      continue;
    }
    final days = match
        .group(1)!
        .replaceAllMapped(_dayToken, (m) => _days[m.group(1)]!)
        .replaceAll(RegExp(r'\s*-\s*'), '–')
        .replaceAll(RegExp(r'\s*,\s*'), ', ');
    final times = match.group(2)!.trim();
    lines.add('$days: ${_times(times)}');
  }
  return lines;
}

String _times(String times) {
  final lower = times.toLowerCase();
  if (lower == 'off' || lower == 'closed') return 'closed';
  if (times == '00:00-24:00') return 'open 24 hours';
  return times
      .replaceAllMapped(
        RegExp(r'(\d{1,2}:\d\d)\s*-\s*(\d{1,2}:\d\d\+?)'),
        (m) => '${m.group(1)}–${m.group(2)}',
      )
      .replaceAll(RegExp(r'\s*,\s*'), ', ');
}

/// Whether a place is open at a moment, in words ("Open until 22:00", "Closed · opens 08:00").
class OpenStatus {
  const OpenStatus({required this.open, required this.text});

  final bool open;
  final String text;
}

const _dayNumbers = {
  'Mo': 1,
  'Tu': 2,
  'We': 3,
  'Th': 4,
  'Fr': 5,
  'Sa': 6,
  'Su': 7,
};

/// One rule: the weekdays it covers (DateTime.weekday) and its opening times in minutes from
/// midnight (an end past 24:00 runs into the next day); no times = closed those days.
typedef _Rule = ({Set<int> days, List<(int, int)> times});

/// Whether the place is open at [now] (the phone's time, the place's own time in Lebanon), or null
/// when the hours hold anything this does not fully understand (public holidays, "sunrise",
/// months...): never a guess.
OpenStatus? openStatus(String hours, DateTime now) {
  final rules = <_Rule>[];
  for (final raw in hours.split(';')) {
    final text = raw.trim();
    if (text.isEmpty) continue;
    final rule = _rule(text);
    if (rule == null) return null;
    rules.add(rule);
  }
  if (rules.isEmpty) return null;

  // a later rule replaces an earlier one for the days it names (OpenStreetMap's own rule)
  List<(int, int)>? timesOn(int weekday) {
    List<(int, int)>? times;
    for (final rule in rules) {
      if (rule.days.contains(weekday)) times = rule.times;
    }
    return times;
  }

  final minute = now.hour * 60 + now.minute;
  final yesterday = now.weekday == 1 ? 7 : now.weekday - 1;
  for (final (_, end) in timesOn(yesterday) ?? const <(int, int)>[]) {
    if (end > 1440 && minute < end - 1440) {
      return OpenStatus(open: true, text: 'Open until ${_clock(end - 1440)}');
    }
  }
  final today = timesOn(now.weekday) ?? const <(int, int)>[];
  for (final (start, end) in today) {
    if (start <= minute && minute < end) {
      if (start == 0 && end >= 1440) {
        return const OpenStatus(open: true, text: 'Open 24 hours');
      }
      final until = end == 1440 ? 'midnight' : _clock(end % 1440);
      return OpenStatus(open: true, text: 'Open until $until');
    }
  }
  final later = [
    for (final (start, _) in today)
      if (start > minute) start,
  ]..sort();
  if (later.isNotEmpty) {
    return OpenStatus(
      open: false,
      text: 'Closed · opens ${_clock(later.first)}',
    );
  }
  return OpenStatus(
    open: false,
    text: today.isEmpty ? 'Closed today' : 'Closed now',
  );
}

final _timeRange = RegExp(r'^(\d{1,2}):(\d\d)-(\d{1,2}):(\d\d)$');

_Rule? _rule(String text) {
  if (text == '24/7') {
    return (days: {1, 2, 3, 4, 5, 6, 7}, times: [(0, 1440)]);
  }
  Set<int>? days;
  var times = text;
  final match = _daysPart.firstMatch(text);
  if (match != null) {
    days = _parseDays(match.group(1)!);
    if (days == null) return null;
    times = match.group(2)!.trim();
  } else if (RegExp('^[0-9]').hasMatch(text)) {
    days = {1, 2, 3, 4, 5, 6, 7}; // "08:00-22:00" = every day
  } else {
    return null;
  }
  final lower = times.toLowerCase();
  if (lower == 'off' || lower == 'closed') return (days: days, times: const []);
  final ranges = <(int, int)>[];
  for (final part in times.split(',')) {
    final range = _timeRange.firstMatch(part.replaceAll(' ', ''));
    if (range == null) return null;
    final start = int.parse(range.group(1)!) * 60 + int.parse(range.group(2)!);
    var end = int.parse(range.group(3)!) * 60 + int.parse(range.group(4)!);
    if (start >= 1440 || end > 1440 * 2) return null;
    if (end <= start) end += 1440; // e.g. 20:00-02:00 ends the next day
    ranges.add((start, end));
  }
  return (days: days, times: ranges);
}

/// "Mo-Fr,Su" → {1..5, 7}; public holidays (PH) cannot be known: null.
Set<int>? _parseDays(String text) {
  final days = <int>{};
  for (final part in text.split(',')) {
    final ends = part.split('-').map((d) => d.trim()).toList();
    final first = _dayNumbers[ends.first];
    final last = _dayNumbers[ends.last];
    if (first == null || last == null || ends.length > 2) return null;
    for (var day = first; ; day = day % 7 + 1) {
      days.add(day);
      if (day == last) break;
    }
  }
  return days;
}

String _clock(int minutes) =>
    '${(minutes ~/ 60).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}';

/// The phone's dialer with [number] filled in (the user presses call: no phone permission).
/// The numbers in OpenStreetMap's phone text ("+961 1 440 800; 01 440 801"): split on ; , / and
/// kept when they have at least 6 digits.
List<String> phoneNumbersIn(String? phone) => [
  for (final part in (phone ?? '').split(RegExp('[;,/]')))
    if (part.trim().replaceAll(RegExp(r'[^0-9+]'), '').length >= 6) part.trim(),
];

Uri callUri(String number) =>
    Uri(scheme: 'tel', path: number.replaceAll(RegExp(r'[^0-9+]'), ''));

/// Directions in the phone's maps app (Google Maps opens this link; without it, the browser).
Uri directionsUri(double latitude, double longitude) =>
    Uri.https('www.google.com', '/maps/dir/', {
      'api': '1',
      'destination':
          '${latitude.toStringAsFixed(6)},${longitude.toStringAsFixed(6)}',
    });

/// A website as written in OpenStreetMap ("www.example.com" gets https); null when it is not a
/// web address (nothing else is ever opened).
Uri? websiteUri(String website) {
  final text = website.trim();
  final uri = Uri.tryParse(
    text.startsWith(RegExp('https?://', caseSensitive: false))
        ? text
        : 'https://$text',
  );
  if (uri == null || !uri.host.contains('.') || uri.host.contains(' ')) {
    return null;
  }
  return uri;
}

/// The website without "https://www." and a trailing "/", for display.
String websiteText(Uri uri) {
  final host = uri.host.replaceFirst(RegExp('^www\\.'), '');
  final path = uri.path == '/' ? '' : uri.path;
  return '$host$path';
}
