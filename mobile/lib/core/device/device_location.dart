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

/// The phone's APPROXIMATE position (Android's "approximate location" permission only, about
/// 1-3 km): enough for the local weather and the nearest pharmacies, never the exact address.
/// The backend rounds it again to about 1 km before saving. An interface, so tests use a fake.
abstract class DeviceLocation {
  /// Asks Android's permission when needed (the system dialog), then the position.
  /// Throws [LocationUnavailable].
  Future<({double latitude, double longitude})> current();

  /// Opens the phone's settings page that can fix [problem] (location switch or app permission).
  Future<void> openSettings(LocationProblem problem);
}

/// The real one: the geolocator plugin.
class PluginDeviceLocation implements DeviceLocation {
  @override
  Future<({double latitude, double longitude})> current() async {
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
        // The PERMISSION is what keeps it approximate: with "approximate location" only, Android
        // blurs every position to about 2 km whatever accuracy is asked. Android's own location
        // service is used, not Google Play services: Play services showed Google's "Location
        // Accuracy" consent on every request, and its network positions failed without it (found
        // in the 7.3 real run).
        position = await Geolocator.getCurrentPosition(
          locationSettings: AndroidSettings(
            forceLocationManager: true,
            accuracy: LocationAccuracy.high,
            timeLimit: const Duration(seconds: 20),
          ),
        );
      } on Exception {
        // no fresh fix in time (indoors...): the phone's last known position is good enough
        // for the weather of the area
        position = await Geolocator.getLastKnownPosition(
          forceAndroidLocationManager: true,
        );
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
