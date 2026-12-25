import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

/// Why the phone gave no position.
enum LocationProblem {
  /// Location is switched off on the phone.
  serviceOff,

  /// The user said no (Android may ask again next time).
  denied,

  /// The user said "Don't allow" for good: only the app's settings page can change it.
  deniedForever,

  /// No position came (timeout, no signal...).
  failed,
}

class LocationUnavailable implements Exception {
  const LocationUnavailable(this.problem);

  final LocationProblem problem;

  @override
  String toString() => 'LocationUnavailable($problem)';
}

/// A position as it may leave the phone: rounded to 2 decimals, about 1 km (the privacy notice:
/// "Your location, rounded to about 1 km"). The precise position stays on the phone.
double roundedForServer(double degrees) => (degrees * 100).round() / 100;

/// The phone's position. Until 2026-12-25 the app had Android's "approximate location"
/// permission only, so the map's "my location" was about 1 km off on the real phone; it now asks
/// for the precise one (on Android 12+ the user may still choose "approximate"). Only the map
/// uses the precise position, ON the phone: whatever is sent to the server is rounded first
/// ([roundedForServer]). An interface, so tests use a fake.
abstract class DeviceLocation {
  /// Asks Android's permission when needed (the system dialog), then the position.
  /// [precise] (the map): a fresh position, or one at most [PluginDeviceLocation.freshFor] old;
  /// otherwise an older last known position is good enough (the area's weather).
  /// Throws [LocationUnavailable].
  Future<({double latitude, double longitude})> current({bool precise = false});

  /// Opens the phone's settings page that can fix [problem] (location switch or app permission).
  Future<void> openSettings(LocationProblem problem);
}

/// The real one: the geolocator plugin.
class PluginDeviceLocation implements DeviceLocation {
  /// The oldest last known position the map accepts: an older one may be far from here (the real
  /// phone showed another place).
  static const freshFor = Duration(minutes: 2);

  @override
  Future<({double latitude, double longitude})> current({
    bool precise = false,
  }) async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        throw const LocationUnavailable(LocationProblem.serviceOff);
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      switch (permission) {
        case LocationPermission.denied:
          throw const LocationUnavailable(LocationProblem.denied);
        case LocationPermission.deniedForever:
          throw const LocationUnavailable(LocationProblem.deniedForever);
        case LocationPermission.whileInUse:
        case LocationPermission.always:
        case LocationPermission.unableToDetermine:
          break;
      }
      Position? position;
      try {
        // Android's own location service is used, not Google Play services: Play services showed
        // Google's "Location Accuracy" consent on every request, and its network positions failed
        // without it (found in the 7.3 real run).
        position = await Geolocator.getCurrentPosition(
          locationSettings: AndroidSettings(
            forceLocationManager: true,
            accuracy: precise ? LocationAccuracy.best : LocationAccuracy.high,
            timeLimit: const Duration(seconds: 20),
          ),
        );
      } on Exception {
        // no fresh fix in time (indoors...): the phone's last known position is good enough for
        // the weather of the area; the map takes it only when it is recent
        position = await Geolocator.getLastKnownPosition(
          forceAndroidLocationManager: true,
        );
        if (precise &&
            position != null &&
            DateTime.now().difference(position.timestamp) > freshFor) {
          position = null;
        }
      }
      if (position == null) {
        throw const LocationUnavailable(LocationProblem.failed);
      }
      return (latitude: position.latitude, longitude: position.longitude);
    } on LocationUnavailable {
      rethrow;
    } on Object {
      throw const LocationUnavailable(LocationProblem.failed);
    }
  }

  @override
  Future<void> openSettings(LocationProblem problem) async {
    try {
      if (problem == LocationProblem.serviceOff) {
        await Geolocator.openLocationSettings();
      } else {
        await Geolocator.openAppSettings();
      }
    } on Object {
      // nothing more the app can do
    }
  }
}

final deviceLocationProvider = Provider<DeviceLocation>(
  (ref) => PluginDeviceLocation(),
);
