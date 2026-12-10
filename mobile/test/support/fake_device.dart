import 'package:skincare/core/device/file_sharer.dart';
import 'package:skincare/core/device/device_location.dart';
import 'package:skincare/core/device/device_time_zone.dart';

/// The phone's time zone, chosen by the test (null = the phone cannot tell).
class FakeTimeZone implements DeviceTimeZone {
  FakeTimeZone([this.zone]);

  String? zone;

  @override
  Future<String?> current() async => zone;
}

/// The phone's position: [next] is a position or a [LocationProblem].
class FakeLocation implements DeviceLocation {
  Object next = (latitude: 33.8938, longitude: 35.5018);
  int asks = 0;
  final List<LocationProblem> settingsOpened = [];

  @override
  Future<({double latitude, double longitude})> current() async {
    asks += 1;
    final answer = next;
    if (answer is LocationProblem) throw LocationUnavailable(answer);
    return answer as ({double latitude, double longitude});
  }

  @override
  Future<void> openSettings(LocationProblem problem) async =>
      settingsOpened.add(problem);
}

/// The share sheet: remembers what was shared; [fails] = the phone cannot share.
class FakeSharer implements FileSharer {
  final List<({String text, String fileName, String mimeType})> shared = [];
  bool fails = false;

  @override
  Future<bool> shareText({
    required String text,
    required String fileName,
    required String mimeType,
    required String subject,
  }) async {
    if (fails) throw StateError('no share sheet');
    shared.add((text: text, fileName: fileName, mimeType: mimeType));
    return true;
  }
}
