import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:skincare/core/device/face_camera.dart';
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

  /// What each ask wanted: true = precise (the map).
  final List<bool> preciseAsks = [];
  final List<LocationProblem> settingsOpened = [];

  @override
  Future<({double latitude, double longitude})> current({
    bool precise = false,
  }) async {
    asks += 1;
    preciseAsks.add(precise);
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

/// The scan's camera: [problem] = it does not open; [photos] = what each tap takes.
class FakeFaceCamera implements FaceCamera {
  CameraProblem? problem;
  Uint8List photo = jpegBytes();
  int opened = 0;
  int settingsOpened = 0;
  final List<FakeCameraSession> sessions = [];

  /// The phone has both sides.
  bool bothSides = true;

  @override
  Future<FaceCameraSession> open({bool front = true}) async {
    opened += 1;
    final p = problem;
    if (p != null) throw CameraUnavailable(p);
    final session = FakeCameraSession(this, front: front || !bothSides);
    sessions.add(session);
    return session;
  }

  @override
  Future<void> openSettings() async => settingsOpened += 1;
}

class FakeCameraSession implements FaceCameraSession {
  FakeCameraSession(this.camera, {required this.front});

  final FakeFaceCamera camera;

  @override
  final bool front;

  @override
  bool get canSwitch => camera.bothSides;
  bool closed = false;
  int taken = 0;

  /// The next tap fails.
  bool fails = false;

  @override
  Widget preview() => const ColoredBox(
    key: ValueKey('fake-camera-preview'),
    color: Color(0xFF333333),
  );

  @override
  double get aspectRatio => 3 / 4;

  @override
  Future<Uint8List> takePhoto() async {
    if (fails) throw const CameraUnavailable(CameraProblem.failed);
    taken += 1;
    return camera.photo;
  }

  @override
  Future<void> close() async => closed = true;
}

/// The gallery: [next] = the chosen photo, null = closed without choosing.
class FakePhotoPicker implements PhotoPicker {
  Uint8List? next = jpegBytes(seed: 2);
  int opened = 0;

  @override
  Future<Uint8List?> fromGallery() async {
    opened += 1;
    return next;
  }
}

/// Bytes that start like a JPEG (the server is pretended: nothing decodes them).
Uint8List jpegBytes({int seed = 1}) =>
    Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, seed, seed, seed]);
