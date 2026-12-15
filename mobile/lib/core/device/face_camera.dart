import 'dart:io';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';

/// Why the camera did not open.
enum CameraProblem {
  /// The user said no to the camera permission (Android stops asking after two refusals: then
  /// only the app's settings page can change it).
  denied,

  /// The phone has no camera the app can use.
  none,

  /// Anything else (another app holds the camera...).
  failed,
}

class CameraUnavailable implements Exception {
  const CameraUnavailable(this.problem);

  final CameraProblem problem;

  @override
  String toString() => 'CameraUnavailable($problem)';
}

/// The scan's own camera screen (the student's choice A, 2026-12-14): the FRONT camera at the
/// phone's highest photo resolution (the AI needs the detail; the server shrinks it after its
/// checks), no sound. An interface, so tests never open a real camera.
abstract class FaceCamera {
  /// Asks Android's camera permission when needed, then starts the preview of the front camera
  /// ([front] false: the back one, e.g. someone else takes the photo). Throws [CameraUnavailable].
  Future<FaceCameraSession> open({bool front = true});

  /// The app's page in the phone's settings (after the permission was refused for good).
  Future<void> openSettings();
}

/// An open camera. [close] it when the screen goes away or the app is left (Android takes the
/// camera back from apps in the background).
abstract class FaceCameraSession {
  /// The live picture, already the right way up.
  Widget preview();

  /// The phone has a camera on the other side too (the switch button).
  bool get canSwitch;

  bool get front;

  /// Width / height of the preview as the phone holds it upright (portrait).
  double get aspectRatio;

  /// The photo as the camera saved it (JPEG, the original size). Throws [CameraUnavailable].
  Future<Uint8List> takePhoto();

  Future<void> close();
}

/// The real one: Flutter's camera plugin (CameraX on Android).
class PluginFaceCamera implements FaceCamera {
  @override
  Future<FaceCameraSession> open({bool front = true}) async {
    final List<CameraDescription> cameras;
    try {
      cameras = await availableCameras();
    } on CameraException {
      throw const CameraUnavailable(CameraProblem.failed);
    }
    if (cameras.isEmpty) throw const CameraUnavailable(CameraProblem.none);
    final wanted = front ? CameraLensDirection.front : CameraLensDirection.back;
    // a phone without that side uses what it has
    final camera = cameras.firstWhere(
      (c) => c.lensDirection == wanted,
      orElse: () => cameras.first,
    );
    final sides = cameras.map((c) => c.lensDirection).toSet();
    final canSwitch =
        sides.contains(CameraLensDirection.front) &&
        sides.contains(CameraLensDirection.back);
    final controller = CameraController(
      camera,
      ResolutionPreset.max,
      enableAudio: false,
      imageFormatGroup: ImageFormatGroup.jpeg,
    );
    try {
      await controller.initialize();
    } on CameraException catch (error) {
      await controller.dispose();
      throw CameraUnavailable(
        error.code.startsWith('CameraAccessDenied')
            ? CameraProblem.denied
            : CameraProblem.failed,
      );
    }
    return _PluginSession(
      controller,
      canSwitch: canSwitch,
      front: camera.lensDirection == CameraLensDirection.front,
    );
  }

  @override
  Future<void> openSettings() => Geolocator.openAppSettings();
}

class _PluginSession implements FaceCameraSession {
  _PluginSession(
    this._controller, {
    required this.canSwitch,
    required this.front,
  });

  final CameraController _controller;

  @override
  final bool canSwitch;

  @override
  final bool front;

  @override
  Widget preview() => CameraPreview(_controller);

  // the plugin gives the sensor's size (landscape): upright, width and height swap
  @override
  double get aspectRatio => 1 / _controller.value.aspectRatio;

  @override
  Future<Uint8List> takePhoto() async {
    try {
      final file = await _controller.takePicture();
      try {
        return await file.readAsBytes();
      } finally {
        await _forget(file.path);
      }
    } on CameraException {
      throw const CameraUnavailable(CameraProblem.failed);
    }
  }

  @override
  Future<void> close() => _controller.dispose();
}

/// A photo chosen from the phone's gallery (allowed, as in the design: e.g. a photo taken by
/// someone else in better light). An interface, so tests never open the gallery.
abstract class PhotoPicker {
  /// The photo's bytes as stored (never shrunk or recompressed: the AI needs the detail);
  /// null when the user closed the gallery without choosing.
  Future<Uint8List?> fromGallery();
}

/// The real one: Android's own photo picker through image_picker (no storage permission: the
/// app sees only the one photo the user chose).
class PluginPhotoPicker implements PhotoPicker {
  @override
  Future<Uint8List?> fromGallery() async {
    final file = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      requestFullMetadata: false,
    );
    if (file == null) return null;
    try {
      return await file.readAsBytes();
    } finally {
      // image_picker hands over a COPY in the app's cache: the original stays in the gallery
      await _forget(file.path);
    }
  }
}

/// The camera and the picker write the photo in the app's cache folder: it is deleted as soon as
/// it is read, so a face photo is never left on the phone by the app (it lives in memory until
/// it is sent, then only on the server).
Future<void> _forget(String path) async {
  try {
    await File(path).delete();
  } on FileSystemException {
    // already gone
  }
}

final faceCameraProvider = Provider<FaceCamera>((ref) => PluginFaceCamera());
final photoPickerProvider = Provider<PhotoPicker>((ref) => PluginPhotoPicker());
