import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_images.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_tag.dart';
import '../../../core/widgets/product_picture.dart';
import '../../../core/widgets/tone.dart';
import '../../profile/data/profile_repository.dart';
import '../../routine/data/routine_repository.dart';
import '../controllers/today_controllers.dart';
import '../data/today_repository.dart';

/// Pieces of the Today screens (25-30, deck v2).

const _weekdayNames = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];
const _monthNames = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

/// "Wednesday 2 December" (English only, like every text of the app).
String longDateText(DateTime day) =>
    '${_weekdayNames[day.weekday - 1]} ${day.day} ${_monthNames[day.month - 1]}';

/// "28 Nov" (when a badge was earned).
String shortDateText(DateTime day) =>
    '${day.day} ${_monthNames[day.month - 1].substring(0, 3)}';

/// "Good morning" until 12:00, "Good afternoon" until 18:00, then "Good evening".
String greetingFor(int hour) => hour < 12
    ? 'Good morning'
    : hour < 18
    ? 'Good afternoon'
    : 'Good evening';

String daysText(int days) => days == 1 ? '1 day' : '$days days';

/// The icon of a badge, by what it counts (an unknown kind gets the trophy).
IconData achievementIcon(String criteriaType) => switch (criteriaType) {
  'streak_days' => Icons.local_fire_department_rounded,
  'scans_completed' => Icons.photo_camera_rounded,
  'routine_adherence' => Icons.task_alt_rounded,
  _ => Icons.emoji_events_rounded,
};

/// "days", "logs", "scans" for "5 of 7 days"; one of a goal of 1: "0 of 1 scan" (real run 2.4).
/// An unknown kind: the numbers alone.
String achievementUnit(String criteriaType, int goal) {
  final unit = switch (criteriaType) {
    'streak_days' => 'day',
    'scans_completed' => 'scan',
    'routine_adherence' => 'log',
    _ => null,
  };
  if (unit == null) return '';
  return goal == 1 ? ' $unit' : ' ${unit}s';
}

/// The icon of a forecast, from its weather conditions (decoration: the words say it all).
IconData forecastIcon(List<String> conditions) {
  for (final (condition, icon) in const [
    ('humid', Icons.water_drop_rounded),
    ('high_uv', Icons.wb_sunny_rounded),
    ('hot', Icons.thermostat_rounded),
    ('cold', Icons.ac_unit_rounded),
    ('windy', Icons.air_rounded),
    ('polluted', Icons.masks_rounded),
    ('dry', Icons.grain_rounded),
  ]) {
    if (conditions.contains(condition)) return icon;
  }
  return Icons.wb_cloudy_rounded;
}

/// Lays [children] out in rows of up to [maxColumns] equal-height cells, fewer when a cell would
/// be narrower than [minCellWidth] (grown with the text size): large text never squeezes a cell.
class GridRows extends StatelessWidget {
  const GridRows({
    super.key,
    required this.children,
    this.maxColumns = 2,
    this.minCellWidth = 150,
    this.gap = 12,
  });

  final List<Widget> children;
  final int maxColumns;
  final double minCellWidth;
  final double gap;

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return LayoutBuilder(
      builder: (context, constraints) {
        final fit =
            ((constraints.maxWidth + gap) / (minCellWidth * scale + gap))
                .floor();
        final columns = fit.clamp(1, maxColumns);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var start = 0; start < children.length; start += columns) ...[
              if (start > 0) SizedBox(height: gap),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = start; i < start + columns; i++) ...[
                      if (i > start) SizedBox(width: gap),
                      Expanded(
                        child: i < children.length
                            ? children[i]
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// A picture filling its cell without making the cell taller (inside [GridRows]).
class PhotoCell extends StatelessWidget {
  const PhotoCell(this.asset, {super.key, this.minHeight = 170});

  final String asset;
  final double minHeight;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: Stack(
          children: [
            Positioned.fill(
              child: Image(image: AssetImage(asset), fit: BoxFit.cover),
            ),
            SizedBox(height: minHeight, width: double.infinity),
          ],
        ),
      ),
    );
  }
}

/// "🔥 5 days" in the header; opens Streak and badges (28).
class StreakPill extends StatelessWidget {
  const StreakPill(this.streak, {super.key});

  final Streak streak;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Semantics(
      // its own item: without it the logo, date and greeting joined the button (real run 2.4)
      container: true,
      button: true,
      label: 'Streak: ${daysText(streak.current)} in a row. Streak and badges',
      // the inner InkWell is hidden from screen readers with its label, so the tap is given
      // here (without it the pill was no button at all for TalkBack: real run 2.4)
      onTap: () => context.push(Routes.streak),
      excludeSemantics: true,
      child: Material(
        color: AppColors.peachSoft,
        borderRadius: BorderRadius.circular(24),
        child: InkWell(
          borderRadius: BorderRadius.circular(24),
          onTap: () => context.push(Routes.streak),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 40),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.local_fire_department_rounded,
                    color: Tone.peach.icon,
                    size: 22,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      daysText(streak.current),
                      style: text.labelLarge!.copyWith(
                        color: AppColors.peachText,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "TODAY · 2 of 5 steps done" on the photo banner (screen 25).
class TodayBanner extends StatelessWidget {
  const TodayBanner(this.day, {super.key});

  final RoutineDay day;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final line = day.scheduledCount == 0
        ? 'Nothing planned today'
        : day.complete
        ? 'All ${day.scheduledCount} steps done'
        : '${day.doneCount} of ${day.scheduledCount} steps done';
    return ClipRRect(
      borderRadius: BorderRadius.circular(28),
      child: Stack(
        children: [
          const Positioned.fill(
            child: ExcludeSemantics(
              child: Image(
                image: AssetImage(AppImages.serumsLeaves),
                fit: BoxFit.cover,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 90),
            child: Align(
              alignment: Alignment.topLeft,
              child: Container(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                decoration: BoxDecoration(
                  color: AppColors.surface.withValues(alpha: 0.94),
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Semantics(
                  label: 'Today: $line',
                  excludeSemantics: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'TODAY',
                        style: text.labelMedium!.copyWith(
                          color: AppColors.muted,
                          letterSpacing: 1.2,
                        ),
                      ),
                      Text(line, style: text.titleLarge),
                    ],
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

/// The user's REAL reminder times (never invented advice), on leaf shadows (screen 25).
class ReminderCard extends StatelessWidget {
  const ReminderCard(this.reminders, {super.key});

  final Reminders reminders;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    // the name, then the time on its own line (in half a phone's width "Morning routine at
    // 08:00" broke before the time: real run 2.4)
    final List<(String, String?)> lines = [
      if (reminders.routine) ...[
        ('Morning routine', reminders.morning.text),
        ('Evening routine', reminders.evening.text),
      ] else
        ('Routine reminders are off', null),
      if (reminders.dailyForecast) ('Skin forecast', '11:00'),
    ];
    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: Stack(
        children: [
          const Positioned.fill(
            child: ExcludeSemantics(
              child: Image(
                image: AssetImage(AppImages.leafShadowBeige),
                fit: BoxFit.cover,
              ),
            ),
          ),
          Positioned.fill(
            child: ColoredBox(color: Colors.white.withValues(alpha: 0.35)),
          ),
          Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    'Reminder',
                    textAlign: TextAlign.center,
                    style: text.headlineMedium!.copyWith(fontSize: 24),
                  ),
                ),
                Container(
                  width: 36,
                  height: 2,
                  margin: const EdgeInsets.symmetric(vertical: 10),
                  color: AppColors.teal,
                ),
                for (final (name, time) in lines)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: MergeSemantics(
                      child: Column(
                        children: [
                          Text(
                            name,
                            textAlign: TextAlign.center,
                            style: text.bodyLarge!.copyWith(
                              color: AppColors.ink,
                            ),
                          ),
                          if (time != null)
                            Text(
                              time,
                              textAlign: TextAlign.center,
                              style: text.titleMedium,
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// "Good skin, good mood, good day": FIXED decoration (no mood tracking; the student's choice A,
/// 2026-12-08). Hidden from screen readers: it carries no information.
class MoodCard extends StatelessWidget {
  const MoodCard({super.key});

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelLarge!.copyWith(
      color: Colors.white,
      letterSpacing: 3,
      fontWeight: FontWeight.w600,
      height: 1.9,
    );
    return ExcludeSemantics(
      child: Container(
        padding: const EdgeInsets.all(18),
        constraints: const BoxConstraints(minHeight: 150),
        decoration: BoxDecoration(
          color: AppColors.teal,
          borderRadius: BorderRadius.circular(24),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.spa_outlined, color: Colors.white, size: 30),
            const SizedBox(height: 8),
            Text(
              'GOOD SKIN\nGOOD MOOD\nGOOD DAY',
              textAlign: TextAlign.center,
              style: style,
            ),
          ],
        ),
      ),
    );
  }
}

/// The forecast on Today (screen 26): opens the whole forecast (29). Quietly left out while it
/// loads or when it cannot be read (it is extra information).
class ForecastCard extends ConsumerWidget {
  const ForecastCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final forecast = ref.watch(skinForecastProvider).value;
    if (forecast == null) return const SizedBox.shrink();
    final note = forecast.note;
    final weather = forecast.weather;
    final (String title, String message) = switch ((note, weather)) {
      (_, final ForecastWeather weather) => (weather.headline, weather.tip),
      (final ForecastNote note, null) => (
        note.title ?? "Today's skin forecast",
        note.message,
      ),
      (null, null) when !forecast.hasLocation => (
        'Your skin forecast',
        'Save your location to get tips for your local weather.',
      ),
      (null, null) when !forecast.enabled => (
        'Your skin forecast is off',
        'Turn it on to get tips for the weather every day at 11:00.',
      ),
      (null, null) => (
        'Your skin forecast',
        "Arrives at 11:00 with tips for today's weather.",
      ),
    };
    final text = Theme.of(context).textTheme;
    return Card(
      margin: EdgeInsets.zero,
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: () => context.push(Routes.forecast),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              ExcludeSemantics(
                child: Container(
                  width: 52,
                  height: 52,
                  decoration: const BoxDecoration(
                    color: AppColors.mist,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    forecastIcon(weather?.conditions ?? const []),
                    color: AppColors.teal,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: text.titleMedium),
                    const SizedBox(height: 2),
                    Text(
                      message,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodyMedium!.copyWith(color: AppColors.muted),
                    ),
                  ],
                ),
              ),
              const ExcludeSemantics(
                child: Icon(
                  Icons.chevron_right_rounded,
                  color: AppColors.muted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Morning" and "2 of 3" (only the steps planned today count).
class TodaySectionHeader extends StatelessWidget {
  const TodaySectionHeader({
    super.key,
    required this.title,
    required this.steps,
  });

  final String title;
  final List<RoutineStep> steps;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final planned = steps.where((s) => s.scheduled).toList();
    final done = planned.where((s) => s.done).length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 24, 2, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(title, style: text.titleLarge),
            ),
          ),
          if (planned.isNotEmpty)
            Text(
              '$done of ${planned.length}',
              semanticsLabel: '$done of ${planned.length} done',
              style: text.titleSmall!.copyWith(color: AppColors.muted),
            ),
        ],
      ),
    );
  }
}

/// What the circle of a step shows.
enum TickLook { open, done, busy, waiting, paused, notToday }

TickLook tickLook(RoutineDay day, RoutineStep step, bool busy) {
  if (busy) return TickLook.busy;
  if (step.paused) return TickLook.paused;
  if (step.needsProduct) return TickLook.waiting;
  if (!step.scheduled) return TickLook.notToday;
  if (step.done) return TickLook.done;
  return TickLook.open;
}

class TickCircle extends StatelessWidget {
  const TickCircle(this.look, {super.key});

  final TickLook look;

  @override
  Widget build(BuildContext context) {
    const size = 40.0;
    Widget circle({
      Color? fill,
      Color border = AppColors.neutral,
      IconData? icon,
      Color iconColor = AppColors.muted,
    }) => Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: fill,
        shape: BoxShape.circle,
        border: fill == null ? Border.all(color: border, width: 2.5) : null,
      ),
      child: icon == null ? null : Icon(icon, size: 22, color: iconColor),
    );
    return ExcludeSemantics(
      child: switch (look) {
        TickLook.open => circle(),
        TickLook.done => circle(
          fill: AppColors.teal,
          icon: Icons.check_rounded,
          iconColor: Colors.white,
        ),
        TickLook.busy => const SizedBox(
          width: size,
          height: size,
          child: Padding(
            padding: EdgeInsets.all(8),
            child: CircularProgressIndicator(strokeWidth: 2.5),
          ),
        ),
        TickLook.waiting => circle(icon: Icons.hourglass_empty_rounded),
        TickLook.paused => circle(icon: Icons.pause_rounded),
        TickLook.notToday => circle(
          fill: AppColors.neutralSoft,
          icon: Icons.remove_rounded,
        ),
      },
    );
  }
}

/// One step of today (screen 26): tick circle, product picture, step and product, strike-through
/// once done. The whole row ticks (a big target); "I have it now" for a step waiting for its
/// product.
class TodayStepRow extends StatelessWidget {
  const TodayStepRow({
    super.key,
    required this.day,
    required this.step,
    required this.busy,
    required this.onToggle,
    required this.onProductReady,
  });

  final RoutineDay day;
  final RoutineStep step;
  final bool busy;
  final VoidCallback onToggle;
  final VoidCallback onProductReady;

  String get productName =>
      step.product?.name ?? step.ownProductName ?? step.productType;

  String get label => [
    step.title,
    if (step.paused) 'paused',
    if (!step.paused && step.needsProduct) 'waiting for the product',
    if (!step.paused && !step.needsProduct && !step.scheduled) 'not today',
  ].join(' · ');

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final look = tickLook(day, step, busy);
    final tickable = canTick(day, step);
    final done = step.done && step.scheduled;
    final muted = look == TickLook.notToday || look == TickLook.paused;
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          TickCircle(look),
          const SizedBox(width: 12),
          Opacity(
            opacity: muted ? 0.6 : 1,
            child: ProductPicture(imageUrl: step.product?.imageUrl, size: 64),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: text.bodyMedium!.copyWith(color: AppColors.muted),
                ),
                Text(
                  productName,
                  style: text.titleMedium!.copyWith(
                    color: done || muted ? AppColors.muted : AppColors.ink,
                    decoration: done ? TextDecoration.lineThrough : null,
                    decorationColor: AppColors.muted,
                  ),
                ),
                if (step.needsProduct && !step.paused)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 0),
                      ),
                      onPressed: busy ? null : onProductReady,
                      child: const Text('I have it now'),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    if (!tickable) {
      return MergeSemantics(child: row);
    }
    return Semantics(
      checked: done,
      enabled: !busy,
      child: InkWell(onTap: busy ? null : onToggle, child: row),
    );
  }
}

/// Screen 27: a badge just earned. Closed by "Great!" (the next one, if any, follows).
Future<void> showNewAchievement(BuildContext context, Achievement badge) {
  return showDialog<void>(
    context: context,
    useRootNavigator: true,
    builder: (context) {
      final text = Theme.of(context).textTheme;
      return Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(32)),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: ExcludeSemantics(
                  child: Container(
                    width: 112,
                    height: 112,
                    decoration: const BoxDecoration(
                      color: AppColors.peachSoft,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      achievementIcon(badge.criteriaType),
                      size: 52,
                      color: Tone.peach.icon,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              const Center(child: AppTag('New badge', tone: Tone.peach)),
              const SizedBox(height: 10),
              Semantics(
                header: true,
                child: Text(
                  badge.title,
                  textAlign: TextAlign.center,
                  style: text.headlineMedium,
                ),
              ),
              // what the user did, never the goal: "Log your routine..." read like an order
              if (badge.earnedText != null) ...[
                const SizedBox(height: 8),
                Text(
                  badge.earnedText!,
                  textAlign: TextAlign.center,
                  style: text.bodyLarge!.copyWith(color: AppColors.muted),
                ),
              ],
              const SizedBox(height: 24),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Great!'),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// The serif title + italic accent of a skin tip ("Sunscreen / every morning").
TextStyle tipTitleStyle(BuildContext context) =>
    Theme.of(context).textTheme.headlineMedium!.copyWith(fontSize: 24);

TextStyle tipAccentStyle(BuildContext context) =>
    tipTitleStyle(context)
        .copyWith(fontStyle: FontStyle.italic, fontFamily: AppText.serif);
