import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/format/date_text.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_tag.dart';
import '../../../core/widgets/find_clinic_button.dart';
import '../../../core/widgets/level_tag.dart';
import '../../../core/widgets/message_card.dart';
import '../../../core/widgets/new_badge_dialog.dart';
import '../../../core/widgets/state_views.dart';
import '../../../core/widgets/tone.dart';
import '../controllers/scan_controllers.dart';
import '../data/scans_repository.dart';

/// What screen 48 is opened with after a NEW scan: the server's answer (no second request), its
/// badges to celebrate.
class ScanResultArgs {
  const ScanResultArgs(this.newScan);

  final NewScan newScan;
}

/// The colours of the marks (also the legend of screen 49). Never red: a mark is not an alarm.
abstract final class MarkColors {
  static const spot = Colors.white;
  static const whitehead = Color(0xFFBFE6DF); // light teal
  static const pustule = AppColors.peach;
  static const line = Color(0xCCFFFFFF);

  static Color of(String? type) => switch (type) {
    'whitehead' => whitehead,
    'pustule' => pustule,
    _ => spot,
  };
}

/// "Wednesday 2 December · 9:38 AM".
String scanTimeText(DateTime at) => '${longDateText(at)} · ${clockText(at)}';

// ---------- 48 Scan result ----------

class ScanResultScreen extends ConsumerStatefulWidget {
  const ScanResultScreen({super.key, required this.id, this.args});

  final int id;

  /// Set right after a scan: shown at once, its badges celebrated once.
  final ScanResultArgs? args;

  @override
  ConsumerState<ScanResultScreen> createState() => _ScanResultScreenState();
}

class _ScanResultScreenState extends ConsumerState<ScanResultScreen> {
  bool _marks = true;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    final args = widget.args;
    if (args != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _celebrate(args.newScan),
      );
    }
    // back in the app after a while: the photo link (10 minutes) may need renewing
    _lifecycle = AppLifecycleListener(
      onResume: () =>
          ref.read(scanDetailProvider(widget.id).notifier).freshPhoto(),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _celebrate(NewScan newScan) async {
    for (final badge in newScan.newAchievements) {
      if (!mounted) return;
      await showNewBadge(
        context,
        title: badge.title,
        earnedText: badge.earnedText,
        criteriaType: badge.criteriaType,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(scanDetailProvider(widget.id));
    final controller = ref.read(scanDetailProvider(widget.id).notifier);
    final scan = state.scan;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Scan result'),
        actions: [
          if (scan != null)
            PopupMenuButton<String>(
              tooltip: 'More',
              onSelected: (choice) => switch (choice) {
                'about' => context.push('${Routes.scanAbout}?id=${widget.id}'),
                _ => confirmDeleteScan(context, ref, widget.id),
              },
              itemBuilder: (context) => const [
                PopupMenuItem(value: 'about', child: Text('About this scan')),
                PopupMenuItem(value: 'delete', child: Text('Delete this scan')),
              ],
            ),
        ],
      ),
      body: switch (state) {
        ScanDetailState(gone: true) => const _Gone(),
        ScanDetailState(scan: final Scan scan) => _Result(
          scan: scan,
          marks: _marks,
          onMarks: () => setState(() => _marks = !_marks),
          onPhotoFailed: controller.freshPhoto,
        ),
        ScanDetailState(failure: final failure?) => ErrorState.forFailure(
          failure,
          onRetry: controller.load,
        ),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }
}

class _Result extends StatelessWidget {
  const _Result({
    required this.scan,
    required this.marks,
    required this.onMarks,
    required this.onPhotoFailed,
  });

  final Scan scan;
  final bool marks;
  final VoidCallback onMarks;
  final VoidCallback onPhotoFailed;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
            children: [
              ScanPhotoView(
                scan: scan,
                marks: marks,
                onMarks: onMarks,
                onFailed: onPhotoFailed,
              ),
              const SizedBox(height: 16),
              Semantics(
                header: true,
                child: Text(scan.detectedSpots.message, style: text.titleLarge),
              ),
              const SizedBox(height: 2),
              Text(
                scanTimeText(scan.scannedAt),
                style: text.bodySmall!.copyWith(color: AppColors.muted),
              ),
              if (scan.dermatologistMessage != null) ...[
                const SizedBox(height: 14),
                MessageCard(
                  kind: MessageKind.alert,
                  icon: Icons.medical_services_outlined,
                  title: 'We recommend seeing a dermatologist',
                  message: scan.dermatologistMessage!,
                  action: const FindClinicButton(filled: true),
                ),
              ],
              const SizedBox(height: 14),
              ConcernsCard(concerns: scan.concerns),
              if (scan.note != null) ...[
                const SizedBox(height: 14),
                MessageCard(
                  kind: MessageKind.info,
                  icon: Icons.zoom_in_rounded,
                  message: scan.note!,
                ),
              ],
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton(
                // the advice follows the latest scan ("Your skin today", screen 19)
                onPressed: () => context.push(Routes.routine),
                child: const Text('See my updated routine'),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The concerns of this photo with their level; none = said plainly (never "healthy skin").
class ConcernsCard extends StatelessWidget {
  const ConcernsCard({super.key, required this.concerns});

  final List<ScanConcern> concerns;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Column(
          children: [
            if (concerns.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(
                  'No visible concern was found in this photo.',
                  style: text.bodyLarge,
                ),
              ),
            for (final (i, concern) in concerns.indexed) ...[
              if (i > 0) const Divider(height: 1),
              MergeSemantics(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          concern.displayName,
                          style: text.titleSmall,
                        ),
                      ),
                      const SizedBox(width: 8),
                      LevelTag(concern.severity),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The kept photo of the face with its marks (circles = visible spots, lines = fine lines).
/// The marks can be hidden to see the skin.
class ScanPhotoView extends StatelessWidget {
  const ScanPhotoView({
    super.key,
    required this.scan,
    required this.marks,
    required this.onMarks,
    required this.onFailed,
  });

  final Scan scan;
  final bool marks;
  final VoidCallback onMarks;

  /// The picture did not load (most likely its 10-minute link ended).
  final VoidCallback onFailed;

  @override
  Widget build(BuildContext context) {
    final photo = scan.photo;
    final ratio = photo.width > 0 && photo.height > 0
        ? photo.width / photo.height
        : 3 / 4;
    final count = scan.detectedSpots.spots.length;
    final label = marks && count > 0
        ? 'Your scan photo with $count marked spot${count == 1 ? '' : 's'}'
        : 'Your scan photo';
    // at most half the screen's height, so the result's words are seen at once (as in the deck)
    final maxHeight = MediaQuery.sizeOf(context).height * 0.5;
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: maxHeight,
          maxWidth: maxHeight * ratio,
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: AspectRatio(
            aspectRatio: ratio,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(
                  color: AppColors.neutralSoft,
                  child: photo.url == null
                      ? const _NoPhoto()
                      : Image.network(
                          photo.url!,
                          fit: BoxFit.cover,
                          semanticLabel: label,
                          errorBuilder: (context, _, _) {
                            WidgetsBinding.instance.addPostFrameCallback(
                              (_) => onFailed(),
                            );
                            return const _NoPhoto();
                          },
                        ),
                ),
                if (marks)
                  ExcludeSemantics(
                    child: CustomPaint(
                      painter: MarksPainter(
                        spots: scan.detectedSpots.spots,
                        lines: scan.wrinkles.lines,
                      ),
                    ),
                  ),
                Positioned(
                  top: 10,
                  right: 10,
                  child: Semantics(
                    button: true,
                    toggled: marks,
                    label: 'Show the marks',
                    excludeSemantics: true,
                    child: ActionChip(
                      onPressed: onMarks,
                      avatar: Icon(
                        marks
                            ? Icons.visibility_rounded
                            : Icons.visibility_off_rounded,
                        size: 18,
                      ),
                      label: Text(marks ? 'Marks on' : 'Marks off'),
                      backgroundColor: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NoPhoto extends StatelessWidget {
  const _NoPhoto();

  @override
  Widget build(BuildContext context) => const Center(
    child: Icon(
      Icons.image_not_supported_outlined,
      size: 40,
      color: AppColors.muted,
    ),
  );
}

/// Draws the spots (circles, coloured by their sure type) and the fine lines (thin outlines).
/// Positions are shares (0-1) of the photo; a radius is a share of its width.
class MarksPainter extends CustomPainter {
  MarksPainter({required this.spots, required this.lines});

  final List<Spot> spots;
  final List<List<({double x, double y})>> lines;

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..color = MarkColors.line
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeJoin = StrokeJoin.round;
    for (final outline in lines) {
      if (outline.length < 2) continue;
      final path = Path()
        ..moveTo(outline.first.x * size.width, outline.first.y * size.height);
      for (final point in outline.skip(1)) {
        path.lineTo(point.x * size.width, point.y * size.height);
      }
      canvas.drawPath(path, line);
    }
    for (final spot in spots) {
      final centre = Offset(spot.x * size.width, spot.y * size.height);
      // a little larger than the spot, so the skin under it stays visible
      final radius = (spot.radius * size.width * 1.6).clamp(
        6.0,
        size.width / 6,
      );
      canvas.drawCircle(
        centre,
        radius,
        Paint()
          ..color = Colors.black26
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.5,
      );
      canvas.drawCircle(
        centre,
        radius,
        Paint()
          ..color = MarkColors.of(spot.type)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
  }

  @override
  bool shouldRepaint(MarksPainter old) =>
      old.spots != spots || old.lines != lines;
}

class _Gone extends StatelessWidget {
  const _Gone();

  @override
  Widget build(BuildContext context) => EmptyState(
    icon: Icons.delete_outline_rounded,
    title: 'This scan was deleted',
    message: 'It may have been deleted on another phone.',
    action: FilledButton(
      onPressed: () => context.go(Routes.scan),
      child: const Text('My scans'),
    ),
  );
}

/// "Delete this scan?" then the deletion; back to My scans when it is gone.
Future<void> confirmDeleteScan(
  BuildContext context,
  WidgetRef ref,
  int id,
) async {
  final sure = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Delete this scan?'),
      content: const Text(
        'Its photo and results are deleted for good. Your routine follows your latest scan '
        'and your skin quiz.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          style: TextButton.styleFrom(foregroundColor: AppColors.alert),
          child: const Text('Delete'),
        ),
      ],
    ),
  );
  if (sure != true || !context.mounted) return;
  final failure = await ref.read(scanDetailProvider(id).notifier).delete();
  if (!context.mounted) return;
  if (failure != null) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(failure.message)));
    return;
  }
  ScaffoldMessenger.of(context)
      .showSnackBar(const SnackBar(content: Text('Scan deleted')));
  context.go(Routes.scan);
}

// ---------- 49 About this scan ----------

class AboutScanScreen extends ConsumerWidget {
  const AboutScanScreen({super.key, required this.id});

  final int id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(scanDetailProvider(id));
    final controller = ref.read(scanDetailProvider(id).notifier);
    return Scaffold(
      appBar: AppBar(title: const Text('About this scan')),
      body: switch (state) {
        ScanDetailState(gone: true) => const _Gone(),
        ScanDetailState(scan: final Scan scan) => _About(
          scan: scan,
          onDelete: () => confirmDeleteScan(context, ref, id),
        ),
        ScanDetailState(failure: final failure?) => ErrorState.forFailure(
          failure,
          onRetry: controller.load,
        ),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }
}

class _About extends StatelessWidget {
  const _About({required this.scan, required this.onDelete});

  final Scan scan;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final types = {for (final s in scan.detectedSpots.spots) s.type};
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
      children: [
        _InfoCard(
          title: 'What we looked at',
          rows: [
            _Row(
              icon: Icons.circle_outlined,
              label: 'Visible spots',
              value: '${scan.detectedSpots.count}',
            ),
            _Row(
              icon: Icons.waves_rounded,
              label: 'Fine lines',
              // the amount of one photo is never judged (it changes with light and expression)
              value: scan.wrinkles.lines.isEmpty
                  ? 'None to show'
                  : 'Shown on the photo',
            ),
          ],
        ),
        const SizedBox(height: 12),
        _InfoCard(
          title: 'Marks on the photo',
          rows: [
            const _Row(mark: MarkColors.spot, label: 'Spot'),
            if (types.contains('whitehead'))
              const _Row(
                mark: MarkColors.whitehead,
                label: 'Spot that looks like a whitehead',
              ),
            if (types.contains('pustule'))
              const _Row(
                mark: MarkColors.pustule,
                label: 'Spot that looks like a pustule',
              ),
            if (scan.wrinkles.lines.isNotEmpty)
              const _Row(icon: Icons.gesture_rounded, label: 'Fine line'),
          ],
        ),
        if (scan.note != null) ...[
          const SizedBox(height: 12),
          MessageCard(
            kind: MessageKind.warning,
            icon: Icons.zoom_in_rounded,
            message: scan.note!,
          ),
        ],
        const SizedBox(height: 16),
        Text(
          scan.disclaimer,
          style: text.bodySmall!.copyWith(color: AppColors.muted),
        ),
        const SizedBox(height: 6),
        Text(
          '${scanTimeText(scan.scannedAt)} · models ${scan.modelVersion}',
          style: text.bodySmall!.copyWith(color: AppColors.muted),
        ),
        const SizedBox(height: 24),
        Center(
          child: TextButton.icon(
            onPressed: onDelete,
            style: TextButton.styleFrom(foregroundColor: AppColors.alert),
            icon: const Icon(Icons.delete_outline_rounded),
            label: const Text('Delete this scan'),
          ),
        ),
      ],
    );
  }
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({required this.title, required this.rows});

  final String title;
  final List<_Row> rows;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Text(title, style: Theme.of(context).textTheme.titleSmall),
          ),
          const SizedBox(height: 4),
          ...rows,
        ],
      ),
    ),
  );
}

class _Row extends StatelessWidget {
  const _Row({this.icon, this.mark, required this.label, this.value});

  final IconData? icon;

  /// A mark's colour (a ring drawn like on the photo).
  final Color? mark;
  final String label;
  final String? value;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            ExcludeSemantics(
              child: mark == null
                  ? Icon(icon, size: 20, color: AppColors.muted)
                  : Container(
                      width: 18,
                      height: 18,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: AppColors.ink,
                        border: Border.all(color: mark!, width: 3),
                      ),
                    ),
            ),
            const SizedBox(width: 12),
            Expanded(child: Text(label, style: text.bodyMedium)),
            if (value != null) ...[
              const SizedBox(width: 8),
              // wraps instead of overflowing at large text sizes
              Flexible(
                child: Text(
                  value!,
                  style: text.titleSmall,
                  textAlign: TextAlign.end,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A trend's tag on the progress cards: never red, never "worse".
AppTag trendTag(Trend trend) => switch (trend.result) {
  'fewer' => const AppTag('Fewer', tone: Tone.success),
  'more' => const AppTag('More', tone: Tone.grey),
  'same' => const AppTag('About the same', tone: Tone.teal),
  _ => const AppTag('Not enough yet', tone: Tone.grey),
};
