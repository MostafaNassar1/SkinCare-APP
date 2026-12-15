import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/format/date_text.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/state_views.dart';
import '../controllers/scan_controllers.dart';
import '../data/scans_repository.dart';
import 'scan_result_screens.dart';

/// Screen 51: careful trends, never "got worse" from one photo. The charts show every scan; the
/// words are the server's trends (measured against the photo-to-photo noise).
class ProgressScreen extends ConsumerStatefulWidget {
  const ProgressScreen({super.key});

  @override
  ConsumerState<ProgressScreen> createState() => _ProgressScreenState();
}

class _ProgressScreenState extends ConsumerState<ProgressScreen> {
  int _days = 90;

  static const periods = [(30, '30 days'), (90, '90 days'), (365, '1 year')];

  @override
  Widget build(BuildContext context) {
    final progress = ref.watch(scanProgressProvider(_days));
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Progress')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: [
          SegmentedButton<int>(
            segments: [
              for (final (days, label) in periods)
                ButtonSegment(value: days, label: Text(label)),
            ],
            selected: {_days},
            showSelectedIcon: false,
            onSelectionChanged: (chosen) =>
                setState(() => _days = chosen.first),
          ),
          const SizedBox(height: 16),
          ...switch (progress) {
            AsyncData(:final value) => [
              _TrendCard(
                title: 'Visible spots',
                trend: value.spots,
                points: value.points,
                valueOf: (p) => p.spots.toDouble(),
                unit: (v) => '${v.round()} spots',
              ),
              const SizedBox(height: 12),
              _TrendCard(
                title: 'Fine lines',
                trend: value.wrinkles,
                points: value.points,
                valueOf: (p) => p.wrinklePercent,
                unit: (v) => '${v.toStringAsFixed(1)} % of the face',
              ),
              const SizedBox(height: 16),
              Text(
                value.note,
                style: text.bodySmall!.copyWith(color: AppColors.muted),
              ),
            ],
            AsyncError(:final error) => [
              ErrorState.forFailure(
                error,
                onRetry: () => ref.invalidate(scanProgressProvider(_days)),
              ),
            ],
            _ => [
              const Padding(
                padding: EdgeInsets.all(48),
                child: Center(child: CircularProgressIndicator()),
              ),
            ],
          },
        ],
      ),
    );
  }
}

class _TrendCard extends StatelessWidget {
  const _TrendCard({
    required this.title,
    required this.trend,
    required this.points,
    required this.valueOf,
    required this.unit,
  });

  final String title;
  final Trend trend;
  final List<ProgressPoint> points;
  final double Function(ProgressPoint) valueOf;
  final String Function(double) unit;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final lighter = points.any((p) => !p.comparable);
    // a chart needs two scans; the trend words need the server's days
    final chart = points.length >= 2;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(title, style: text.titleMedium),
                  ),
                ),
                trendTag(trend),
              ],
            ),
            if (chart) ...[
              const SizedBox(height: 12),
              Semantics(
                label:
                    '$title, ${points.length} scans from ${longDateText(points.first.scannedAt)} '
                    'to ${longDateText(points.last.scannedAt)}: from '
                    '${unit(valueOf(points.first))} to ${unit(valueOf(points.last))}.',
                excludeSemantics: true,
                child: SizedBox(
                  height: 140,
                  child: CustomPaint(
                    size: Size.infinite,
                    painter: TrendChartPainter(
                      values: [for (final p in points) valueOf(p)],
                      comparable: [for (final p in points) p.comparable],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Text(
                    shortDateText(points.first.scannedAt),
                    style: text.labelSmall!.copyWith(color: AppColors.muted),
                  ),
                  const Spacer(),
                  Text(
                    shortDateText(points.last.scannedAt),
                    style: text.labelSmall!.copyWith(color: AppColors.muted),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 10),
            Text(trend.message, style: text.bodyMedium),
            if (chart && lighter) ...[
              const SizedBox(height: 4),
              Text(
                'Lighter dot: a photo with less detail, not counted in the trend.',
                style: text.bodySmall!.copyWith(color: AppColors.muted),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A plain line through the scans, oldest on the left. Dots of photos that do not count in the
/// trend are drawn hollow and light. The scale starts at 0, so small changes never look big.
class TrendChartPainter extends CustomPainter {
  TrendChartPainter({required this.values, required this.comparable});

  final List<double> values;
  final List<bool> comparable;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) return;
    final top = values.reduce((a, b) => a > b ? a : b);
    final ceiling = top <= 0 ? 1.0 : top * 1.15;
    Offset at(int i) => Offset(
      8 + (size.width - 16) * i / (values.length - 1),
      8 + (size.height - 16) * (1 - values[i] / ceiling),
    );
    final grid = Paint()
      ..color = AppColors.line
      ..strokeWidth = 1;
    for (var g = 0; g <= 2; g++) {
      final y = 8 + (size.height - 16) * g / 2;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    final path = Path()..moveTo(at(0).dx, at(0).dy);
    for (var i = 1; i < values.length; i++) {
      path.lineTo(at(i).dx, at(i).dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = AppColors.teal
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5,
    );
    for (var i = 0; i < values.length; i++) {
      if (comparable[i]) {
        canvas.drawCircle(at(i), 5, Paint()..color = AppColors.teal);
      } else {
        canvas.drawCircle(at(i), 5, Paint()..color = Colors.white);
        canvas.drawCircle(
          at(i),
          5,
          Paint()
            ..color = AppColors.neutral
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2,
        );
      }
    }
  }

  @override
  bool shouldRepaint(TrendChartPainter old) =>
      old.values != values || old.comparable != comparable;
}
