import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/device/face_camera.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_logo.dart';
import '../../../core/widgets/icon_circle.dart';
import '../../../core/widgets/level_tag.dart';
import '../../../core/widgets/state_views.dart';
import '../../../core/widgets/tone.dart';
import '../controllers/scan_controllers.dart';
import '../data/scans_repository.dart';
import 'camera_view.dart';
import 'consent_screens.dart';

/// A new scan, one route for the whole way (so the photo stays in memory, never in a route or on
/// the phone): agreement (42, the first time) → tips (43) → camera (44) or gallery → "Is it
/// sharp?" (45) → analysing (46) → refused (47) or the result. Android's back goes one stage
/// back; the photo is forgotten when the flow is left.
class ScanFlowScreen extends ConsumerStatefulWidget {
  const ScanFlowScreen({super.key});

  @override
  ConsumerState<ScanFlowScreen> createState() => _ScanFlowScreenState();
}

enum _Stage { tips, camera, check, consent }

enum _Source { camera, gallery }

class _ScanFlowScreenState extends ConsumerState<ScanFlowScreen> {
  _Stage _stage = _Stage.tips;
  Uint8List? _photo;
  _Source _source = _Source.camera;

  void _close() => context.pop();

  void _openCamera() => setState(() => _stage = _Stage.camera);

  Future<void> _openGallery() async {
    final Uint8List? photo;
    try {
      photo = await ref.read(photoPickerProvider).fromGallery();
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("The gallery couldn't be opened.")),
        );
      }
      return;
    }
    if (!mounted || photo == null) return; // closed without choosing
    setState(() {
      _photo = photo;
      _source = _Source.gallery;
      _stage = _Stage.check;
    });
  }

  void _taken(Uint8List photo) => setState(() {
    _photo = photo;
    _source = _Source.camera;
    _stage = _Stage.check;
  });

  /// Back to where the photo came from, the old one forgotten.
  void _again() {
    ref.read(scanSenderProvider.notifier).reset();
    setState(() {
      _photo = null;
      _stage = _source == _Source.camera ? _Stage.camera : _Stage.tips;
    });
    if (_source == _Source.gallery) _openGallery();
  }

  void _send() {
    final photo = _photo;
    if (photo == null) return;
    ref.read(scanSenderProvider.notifier).send(photo);
  }

  /// Android's back: one stage back; leaving the flow otherwise.
  void _back(ScanSendState sending) {
    if (sending.phase == ScanPhase.refused ||
        sending.phase == ScanPhase.failed) {
      ref.read(scanSenderProvider.notifier).reset();
      setState(() => _stage = _Stage.tips);
      return;
    }
    switch (_stage) {
      case _Stage.camera:
        setState(() => _stage = _Stage.tips);
      case _Stage.check:
        setState(() {
          _photo = null;
          _stage = _source == _Source.camera ? _Stage.camera : _Stage.tips;
        });
      case _Stage.tips:
      case _Stage.consent:
        _close();
    }
  }

  @override
  Widget build(BuildContext context) {
    final sending = ref.watch(scanSenderProvider);
    final consent = ref.watch(scanConsentProvider);

    // a refusal for lack of agreement (withdrawn elsewhere, a new text): read it and show it
    ref.listen(scanSenderProvider.select((s) => s.phase), (_, phase) {
      if (phase == ScanPhase.needsConsent) {
        ref.read(scanConsentProvider.notifier).required();
        setState(() => _stage = _Stage.consent);
      }
    });

    final Widget page;
    if (sending.phase == ScanPhase.sending) {
      page = AnalysingView(sent: sending.sent);
    } else if (sending.phase == ScanPhase.done) {
      page = ScanSavedView(result: sending.result!, onDone: _close);
    } else if (sending.phase == ScanPhase.refused) {
      page = RefusedView(
        problems: sending.problems,
        fromGallery: _source == _Source.gallery,
        onAgain: _again,
        onClose: _close,
      );
    } else if (sending.phase == ScanPhase.failed) {
      page = _Failed(
        failure: sending.failure!,
        onRetry: ref.read(scanSenderProvider.notifier).retry,
        onClose: _close,
      );
    } else if (_stage == _Stage.consent || consent.consent?.agreed == false) {
      // the first scan, or the agreement was asked again by the server
      page = ConsentView(
        onAgreed: () {
          setState(() => _stage = _photo == null ? _Stage.tips : _Stage.check);
          if (sending.phase == ScanPhase.needsConsent) {
            ref.read(scanSenderProvider.notifier).retry();
          }
        },
        onClose: _close,
      );
    } else if (consent.consent == null) {
      // still reading whether the user agreed
      page = ConsentView(onAgreed: () {}, onClose: _close);
    } else {
      page = switch (_stage) {
        _Stage.tips || _Stage.consent => TipsView(
          onCamera: _openCamera,
          onGallery: _openGallery,
          onBack: _close,
        ),
        _Stage.camera => CameraView(
          onPhoto: _taken,
          onClose: () => setState(() => _stage = _Stage.tips),
          onGallery: _openGallery,
        ),
        _Stage.check => CheckPhotoView(
          photo: _photo!,
          onRetake: _again,
          onUse: _send,
          onClose: _close,
        ),
      };
    }

    return PopScope(
      // leaving while the photo is analysed is allowed: the scan is still saved (My scans)
      canPop:
          sending.phase == ScanPhase.sending || sending.phase == ScanPhase.done,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back(sending);
      },
      child: page,
    );
  }
}

// ---------- 43 For a good scan ----------

/// Screen 43: the capture rules measured in Phase 3 (no server call).
class TipsView extends StatelessWidget {
  const TipsView({
    super.key,
    required this.onCamera,
    required this.onGallery,
    required this.onBack,
  });

  final VoidCallback onCamera;
  final VoidCallback onGallery;
  final VoidCallback onBack;

  static const tips = [
    (
      Icons.center_focus_strong_rounded,
      'Come close',
      'Your face fills the oval',
    ),
    (Icons.light_mode_outlined, 'Good light', 'Face a window or a lamp'),
    (
      Icons.sentiment_neutral_rounded,
      'Relaxed face',
      'No smile: it adds lines',
    ),
    (Icons.back_hand_outlined, 'Hold still', 'Let the camera focus'),
  ];

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scale = MediaQuery.textScalerOf(context).scale(1);
    // two cards per row, one per row when the text is large
    final perRow = scale > 1.4 ? 1 : 2;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          onPressed: onBack,
          icon: const Icon(Icons.arrow_back_rounded),
          tooltip: 'Back',
        ),
        title: const Text('Scan'),
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
              children: [
                Semantics(
                  header: true,
                  child: Text('For a good scan', style: text.headlineMedium),
                ),
                const SizedBox(height: 6),
                Text(
                  'Clean face, no makeup, glasses off.',
                  style: text.bodyLarge!.copyWith(color: AppColors.muted),
                ),
                const SizedBox(height: 16),
                for (var i = 0; i < tips.length; i += perRow) ...[
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (
                          var j = i;
                          j < i + perRow && j < tips.length;
                          j++
                        ) ...[
                          if (j > i) const SizedBox(width: 10),
                          Expanded(child: _TipCard(tips[j])),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.mist,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    children: [
                      const ExcludeSemantics(
                        child: Icon(
                          Icons.history_rounded,
                          color: AppColors.teal,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'For fair progress, scan in the same place and light each time.',
                          style: text.bodyMedium,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  FilledButton.icon(
                    onPressed: onCamera,
                    icon: const Icon(Icons.photo_camera_rounded),
                    label: const Text('Open the camera'),
                  ),
                  const SizedBox(height: 4),
                  TextButton(
                    onPressed: onGallery,
                    child: const Text('Choose a photo instead'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TipCard extends StatelessWidget {
  const _TipCard(this.tip);

  final (IconData, String, String) tip;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final (icon, title, detail) = tip;
    return Semantics(
      container: true,
      child: Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            children: [
              ExcludeSemantics(child: IconCircle(icon)),
              const SizedBox(height: 8),
              Text(title, style: text.titleSmall, textAlign: TextAlign.center),
              const SizedBox(height: 2),
              Text(
                detail,
                style: text.bodySmall!.copyWith(color: AppColors.muted),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------- 45 Check your photo ----------

/// Screen 45: the user checks movement blur before sending (the server cannot always tell).
class CheckPhotoView extends StatelessWidget {
  const CheckPhotoView({
    super.key,
    required this.photo,
    required this.onRetake,
    required this.onUse,
    required this.onClose,
  });

  final Uint8List photo;
  final VoidCallback onRetake;
  final VoidCallback onUse;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final pixels =
        (MediaQuery.sizeOf(context).width *
                MediaQuery.devicePixelRatioOf(context))
            .round();
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          onPressed: onClose,
          icon: const Icon(Icons.close_rounded),
          tooltip: 'Close',
        ),
        title: const Text('Check your photo'),
      ),
      body: Column(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(18),
                child: ColoredBox(
                  color: AppColors.neutralSoft,
                  // pinch to zoom in on the skin
                  child: InteractiveViewer(
                    maxScale: 6,
                    child: Center(
                      child: Image.memory(
                        photo,
                        // decoded at most twice the screen's width: a 12 MP photo stays light
                        cacheWidth: pixels * 2,
                        fit: BoxFit.contain,
                        semanticLabel: 'Your photo',
                        errorBuilder: (context, _, _) => Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            "This photo can't be shown here. You can still send it: the "
                            'server checks it.',
                            textAlign: TextAlign.center,
                            style: text.bodyMedium,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      'Is it sharp and well lit?',
                      style: text.titleMedium,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Zoom in on your skin. A blurry photo gives poor results.',
                    style: text.bodyMedium!.copyWith(color: AppColors.muted),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: onRetake,
                          child: const Text('Retake'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 2,
                        child: FilledButton(
                          onPressed: onUse,
                          child: const Text('Use this photo'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------- 46 Analysing ----------

/// Screen 46: the logo turning while the server works. Only what the app really knows is said:
/// the photo being sent (with its progress), then the server looking at it.
class AnalysingView extends StatefulWidget {
  const AnalysingView({super.key, required this.sent});

  /// Share of the photo sent (0-1).
  final double sent;

  @override
  State<AnalysingView> createState() => _AnalysingViewState();
}

class _AnalysingViewState extends State<AnalysingView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _turn = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 3),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // no turning for people who asked the phone to reduce motion
    if (MediaQuery.disableAnimationsOf(context)) {
      _turn.stop();
    } else if (!_turn.isAnimating) {
      _turn.repeat();
    }
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final uploaded = widget.sent >= 1;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(32),
            child: Column(
              children: [
                SizedBox.square(
                  dimension: 132,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      RotationTransition(
                        turns: _turn,
                        child: const SizedBox.expand(
                          child: CircularProgressIndicator(
                            value: 0.3,
                            strokeWidth: 4,
                            color: AppColors.teal,
                            backgroundColor: AppColors.mist,
                          ),
                        ),
                      ),
                      const AppLogo(size: 64),
                    ],
                  ),
                ),
                const SizedBox(height: 24),
                Semantics(
                  header: true,
                  liveRegion: true,
                  child: Text(
                    'Analysing your photo',
                    style: text.titleLarge,
                    textAlign: TextAlign.center,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Usually a few seconds.',
                  style: text.bodyMedium!.copyWith(color: AppColors.muted),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                _Step(
                  done: uploaded,
                  active: !uploaded,
                  label: uploaded
                      ? 'Photo sent'
                      : 'Sending your photo (${(widget.sent * 100).round()} %)',
                ),
                _Step(
                  done: false,
                  active: uploaded,
                  label: 'Looking for visible spots and fine lines',
                ),
                const SizedBox(height: 24),
                Text(
                  'You can leave this screen: the result will be in your scans.',
                  style: text.bodySmall!.copyWith(color: AppColors.muted),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.done, required this.active, required this.label});

  final bool done;
  final bool active;
  final String label;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          ExcludeSemantics(
            child: SizedBox.square(
              dimension: 22,
              child: done
                  ? const Icon(
                      Icons.check_circle_rounded,
                      color: AppColors.teal,
                      size: 22,
                    )
                  : active
                  ? const Padding(
                      padding: EdgeInsets.all(2),
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    )
                  : const Icon(
                      Icons.radio_button_unchecked,
                      color: AppColors.neutral,
                    ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              label,
              style: active ? text.titleSmall : text.bodyMedium,
            ),
          ),
        ],
      ),
    );
  }
}

// ---------- 47 Photo refused ----------

/// Screen 47: every problem the server found, in its own words, with an icon for its kind.
class RefusedView extends StatelessWidget {
  const RefusedView({
    super.key,
    required this.problems,
    required this.fromGallery,
    required this.onAgain,
    required this.onClose,
  });

  final List<PhotoProblem> problems;
  final bool fromGallery;
  final VoidCallback onAgain;
  final VoidCallback onClose;

  /// The kinds the server sends (backend photo_checks.MESSAGES); any other gets a neutral icon.
  static IconData iconFor(String code) => switch (code) {
    'photo_blurry' => Icons.blur_on_rounded,
    'photo_too_dark' => Icons.dark_mode_outlined,
    'photo_too_bright' => Icons.light_mode_outlined,
    'no_face' => Icons.face_outlined,
    'several_faces' => Icons.group_outlined,
    'face_turned' => Icons.screen_rotation_alt_rounded,
    'face_too_small' => Icons.zoom_in_rounded,
    'photo_too_large' => Icons.photo_size_select_large_rounded,
    'unsupported_photo' || 'unreadable_photo' => Icons.broken_image_outlined,
    _ => Icons.info_outline_rounded,
  };

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          onPressed: onClose,
          icon: const Icon(Icons.close_rounded),
          tooltip: 'Close',
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              children: [
                const Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: ExcludeSemantics(
                    child: IconCircle(
                      Icons.no_photography_outlined,
                      tone: Tone.peach,
                      size: 56,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Semantics(
                  header: true,
                  liveRegion: true,
                  child: Text(
                    "Let's try that again",
                    style: text.headlineMedium,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  "We couldn't use this photo:",
                  style: text.bodyLarge!.copyWith(color: AppColors.muted),
                ),
                const SizedBox(height: 12),
                for (final problem in problems)
                  Card(
                    margin: const EdgeInsets.only(bottom: 10),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        children: [
                          ExcludeSemantics(
                            child: IconCircle(
                              iconFor(problem.code),
                              tone: Tone.peach,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              problem.message,
                              style: text.bodyMedium,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: onAgain,
                  icon: Icon(
                    fromGallery
                        ? Icons.photo_library_outlined
                        : Icons.photo_camera_rounded,
                  ),
                  label: Text(
                    fromGallery ? 'Choose another photo' : 'Retake the photo',
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------- no answer ----------

/// The photo did not get an answer (no connection, server offline, scans unavailable): the SAME
/// photo can be sent again.
class _Failed extends StatelessWidget {
  const _Failed({
    required this.failure,
    required this.onRetry,
    required this.onClose,
  });

  final Object failure;
  final VoidCallback onRetry;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      leading: IconButton(
        onPressed: onClose,
        icon: const Icon(Icons.close_rounded),
        tooltip: 'Close',
      ),
    ),
    body: ErrorState.forFailure(failure, onRetry: onRetry),
  );
}

// ---------- the scan was saved (replaced by the result screen 48 in Part 2.4) ----------

class ScanSavedView extends StatelessWidget {
  const ScanSavedView({super.key, required this.result, required this.onDone});

  final NewScan result;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scan = result.scan;
    return Scaffold(
      appBar: AppBar(title: const Text('Scan saved')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(scan.detectedSpots.message, style: text.titleMedium),
          const SizedBox(height: 12),
          if (scan.concerns.isEmpty)
            Text(
              'No visible concern was found in this photo.',
              style: text.bodyMedium,
            )
          else
            for (final concern in scan.concerns)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(concern.displayName, style: text.bodyLarge),
                    ),
                    LevelTag(concern.severity),
                  ],
                ),
              ),
          const SizedBox(height: 16),
          Text(
            scan.disclaimer,
            style: text.bodySmall!.copyWith(
              color: AppColors.muted,
              fontFamily: AppText.family,
            ),
          ),
          const SizedBox(height: 24),
          FilledButton(onPressed: onDone, child: const Text('Done')),
        ],
      ),
    );
  }
}

/// Opens a new scan from anywhere (the Scan tab, later the result's "Scan again").
void openNewScan(BuildContext context) => context.push(Routes.scanNew);
