import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_timezone/flutter_timezone.dart';

/// The phone's time zone as an IANA name (e.g. "Asia/Beirut"). The backend sends the routine
/// reminders and the 11:00 skin forecast in the user's zone, so the app keeps it in step with the
/// phone (see ProfileGate). An interface, so tests never ask a real phone.
abstract class DeviceTimeZone {
  /// null when the phone cannot tell (never throws).
  Future<String?> current();
}

/// The real one: the flutter_timezone plugin (Android's own zone setting).
class PluginDeviceTimeZone implements DeviceTimeZone {
  @override
  Future<String?> current() async {
    try {
      final zone = (await FlutterTimezone.getLocalTimezone()).identifier;
      return zone.isEmpty ? null : zone;
    } on Object {
      return null; // no plugin (tests) or an odd phone: the saved zone stays
    }
  }
}

final deviceTimeZoneProvider = Provider<DeviceTimeZone>(
  (ref) => PluginDeviceTimeZone(),
);
