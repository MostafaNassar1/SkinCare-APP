/// How the map screens write distances and opening hours, and the links they open (the phone's
/// dialer, its maps app, a website). One place, tested on its own.
library;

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

/// The phone's dialer with [number] filled in (the user presses call: no phone permission).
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
