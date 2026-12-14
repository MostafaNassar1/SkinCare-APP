import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/device/face_camera.dart';

/// Screen 44, the camera: the live picture with an oval to put the face in, a fixed hint, the
/// shutter, close and switch side. The camera is released whenever the screen is left or the app
/// goes to the background (Android takes it back), and opened again on return.
///
/// The hint is FIXED ("Fit your face inside the oval"): the phone does not look at the face
/// itself; the server checks every photo (face found, size, turned, light, sharpness) and says
/// exactly what to change (screen 47).
class CameraView extends ConsumerStatefulWidget {
  const CameraView({
    super.key,
    required this.onPhoto,
    required this.onClose,
    required this.onGallery,
  });

  final void Function(Uint8List photo) onPhoto;
  final VoidCallback onClose;

  /// "Choose a photo instead", offered when the camera cannot open.
  final VoidCallback onGallery;

  @override
  ConsumerState<CameraView> createState() => _CameraViewState();
}

class _CameraViewState extends ConsumerState<CameraView> {
  FaceCameraSession? _session;
  CameraProblem? _problem;
  bool _front = true;
  bool _taking = false;

  /// Numbers the openings: a session that arrives after the screen moved on is closed at once.
  int _opening = 0;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onHide: _release, onShow: _open);
    _open();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _opening++;
    _session?.close();
    super.dispose();
  }

  Future<void> _open() async {
    final number = ++_opening;
    final camera = ref.read(faceCameraProvider);
    setState(() => _problem = null);
    try {
      final session = await camera.open(front: _front);
      if (!mounted || number != _opening) {
        await session.close();
        return;
      }
      setState(() => _session = session);
    } on CameraUnavailable catch (error) {
      if (mounted && number == _opening) {
        setState(() => _problem = error.problem);
      }
    }
  }

  void _release() {
    _opening++;
    final session = _session;
    if (session == null) return;
    setState(() => _session = null);
    session.close();
  }

  Future<void> _switch() async {
    _release();
    _front = !_front;
    await _open();
  }

  Future<void> _take() async {
    final session = _session;
    if (session == null || _taking) return;
    setState(() => _taking = true);
    try {
      final photo = await session.takePhoto();
      if (mounted) widget.onPhoto(photo);
    } on CameraUnavailable {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text("The photo couldn't be taken. Please try again."),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _taking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    final theme = Theme.of(context);
    return Theme(
      // the app's fonts and buttons, white text on black
      data: theme.copyWith(
        textTheme: theme.textTheme.apply(
          bodyColor: Colors.white,
          displayColor: Colors.white,
        ),
      ),
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Stack(
            children: [
              Positioned.fill(
                child: switch ((session, _problem)) {
                  (final FaceCameraSession s, _) => _Preview(session: s),
                  (null, final CameraProblem problem) => _Problem(
                    problem: problem,
                    onSettings: () =>
                        ref.read(faceCameraProvider).openSettings(),
                    onRetry: _open,
                    onGallery: widget.onGallery,
                  ),
                  _ => const Center(child: CircularProgressIndicator()),
                },
              ),
              Positioned(
                top: 4,
                left: 4,
                child: IconButton(
                  onPressed: widget.onClose,
                  icon: const Icon(Icons.close_rounded, color: Colors.white),
                  tooltip: 'Close the camera',
                ),
              ),
              if (session != null && session.canSwitch)
                Positioned(
                  top: 4,
                  right: 4,
                  child: IconButton(
                    onPressed: _switch,
                    icon: const Icon(
                      Icons.flip_camera_android_rounded,
                      color: Colors.white,
                    ),
                    tooltip: session.front
                        ? 'Use the back camera'
                        : 'Use the front camera',
                  ),
                ),
              if (session != null)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 24,
                  child: Center(child: _Shutter(onTap: _taking ? null : _take)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The live picture filling the width, the dimmed outside of the oval and the hint.
class _Preview extends StatelessWidget {
  const _Preview({required this.session});

  final FaceCameraSession session;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      // the oval: a face that fills it is close enough for the AI (>= 700 px on most phones)
      final width = math.min(box.maxWidth * 0.72, box.maxHeight * 0.5);
      final oval = Rect.fromCenter(
        center: Offset(box.maxWidth / 2, box.maxHeight * 0.42),
        width: width,
        height: width * 1.32,
      );
      return Stack(
        children: [
          Positioned.fill(
            child: ClipRect(
              child: FittedBox(
                fit: BoxFit.cover,
                child: SizedBox(
                  width: 300,
                  height: 300 / session.aspectRatio,
                  child: session.preview(),
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: ExcludeSemantics(
              child: CustomPaint(painter: OvalGuidePainter(oval)),
            ),
          ),
          Positioned(
            left: 16,
            right: 16,
            top: oval.bottom + 16,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  'Fit your face inside the oval',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.labelLarge!
                      .copyWith(color: Colors.black),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}

/// Dims everything outside the oval and draws its dashed white edge.
class OvalGuidePainter extends CustomPainter {
  OvalGuidePainter(this.oval);

  final Rect oval;

  @override
  void paint(Canvas canvas, Size size) {
    final outside = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addOval(oval);
    canvas.drawPath(
      outside,
      Paint()..color = Colors.black.withValues(alpha: 0.45),
    );
    final edge = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3;
    final metric = (Path()..addOval(oval)).computeMetrics().first;
    for (double d = 0; d < metric.length; d += 16) {
      canvas.drawPath(metric.extractPath(d, d + 9), edge);
    }
  }

  @override
  bool shouldRepaint(OvalGuidePainter old) => old.oval != oval;
}

class _Shutter extends StatelessWidget {
  const _Shutter({required this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: 'Take the photo',
    enabled: onTap != null,
    child: GestureDetector(
      onTap: onTap,
      child: Container(
        width: 76,
        height: 76,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 4),
        ),
        padding: const EdgeInsets.all(5),
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: onTap == null ? Colors.white54 : Colors.white,
          ),
        ),
      ),
    ),
  );
}

/// The camera did not open: why, and what can be done.
class _Problem extends StatelessWidget {
  const _Problem({
    required this.problem,
    required this.onSettings,
    required this.onRetry,
    required this.onGallery,
  });

  final CameraProblem problem;
  final VoidCallback onSettings;
  final VoidCallback onRetry;
  final VoidCallback onGallery;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final (title, message) = switch (problem) {
      CameraProblem.denied => (
        'Camera not allowed',
        'To take a scan photo, allow the camera for SkinCare in your phone\'s settings. '
            'You can also choose a photo from your gallery.',
      ),
      CameraProblem.none => (
        'No camera found',
        'This phone has no camera the app can use. You can choose a photo from your gallery.',
      ),
      CameraProblem.failed => (
        "The camera didn't open",
        'Another app may be using it. Close it and try again, or choose a photo from your gallery.',
      ),
    };
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(32, 56, 32, 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.no_photography_outlined,
              size: 48,
              color: Colors.white,
            ),
            const SizedBox(height: 16),
            Text(title, style: text.titleLarge, textAlign: TextAlign.center),
            const SizedBox(height: 8),
            Text(message, style: text.bodyMedium, textAlign: TextAlign.center),
            const SizedBox(height: 20),
            if (problem == CameraProblem.denied)
              FilledButton(
                onPressed: onSettings,
                child: const Text('Open settings'),
              )
            else if (problem == CameraProblem.failed)
              FilledButton(onPressed: onRetry, child: const Text('Try again')),
            const SizedBox(height: 8),
            TextButton(
              onPressed: onGallery,
              child: const Text('Choose a photo instead'),
            ),
          ],
        ),
      ),
    );
  }
}
