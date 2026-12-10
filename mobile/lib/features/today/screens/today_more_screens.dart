import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/format/date_text.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_images.dart';
import '../../../core/widgets/message_card.dart';
import '../../../core/widgets/tone.dart';
import '../../../core/widgets/state_views.dart';
import '../../profile/controllers/profile_controllers.dart';
import '../controllers/today_controllers.dart';
import '../data/today_repository.dart';
import 'today_widgets.dart';

/// Screens 28 (streak and badges), 29 (today's skin forecast) and 30 (skin tips), opened from
/// Today above the tabs.

Widget _loading() => const Center(child: CircularProgressIndicator());

Widget _failed(Object error, VoidCallback retry) => ErrorState(
  requestId: error is ApiException ? error.requestId : null,
  onRetry: retry,
);

// ---------------------------------------------------------------- 28 streak and badges

class StreakBadgesScreen extends ConsumerWidget {
  const StreakBadgesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(streakAndBadgesProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Streak and badges')),
      body: switch (data) {
        AsyncValue(
          value: (final Streak streak, final List<MyAchievement> all),
        ) =>
          ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
            children: [
              GridRows(
                minCellWidth: 140,
                children: [
                  _StreakTile(
                    number: streak.current,
                    label: streak.current == 1
                        ? 'day in a row'
                        : 'days in a row',
                    fire: true,
                  ),
                  _StreakTile(number: streak.longest, label: 'longest streak'),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                'A day counts when every step planned for that day is done.',
                style: Theme.of(context).textTheme.bodyMedium!
                    .copyWith(color: AppColors.muted),
              ),
              const SizedBox(height: 18),
              GridRows(
                minCellWidth: 140,
                children: [for (final badge in all) _BadgeTile(badge)],
              ),
            ],
          ),
        AsyncValue(:final error?) => _failed(
          error,
          () => ref.invalidate(streakAndBadgesProvider),
        ),
        _ => _loading(),
      },
    );
  }
}

class _StreakTile extends StatelessWidget {
  const _StreakTile({
    required this.number,
    required this.label,
    this.fire = false,
  });

  final int number;
  final String label;
  final bool fire;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Semantics(
        label: '$number $label',
        excludeSemantics: true,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 20),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (fire)
                    Icon(
                      Icons.local_fire_department_rounded,
                      color: Tone.peach.icon,
                      size: 30,
                    ),
                  Text(
                    '$number',
                    style: text.headlineLarge!.copyWith(
                      fontFamily: text.labelLarge!.fontFamily,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
              Text(
                label,
                textAlign: TextAlign.center,
                style: text.bodyLarge!.copyWith(color: AppColors.muted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BadgeTile extends StatelessWidget {
  const _BadgeTile(this.badge);

  final MyAchievement badge;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final a = badge.achievement;
    final earnedAt = badge.earnedAt;
    final status = badge.earned
        ? (earnedAt == null
              ? 'Earned'
              : 'Earned ${shortDateText(earnedAt.toLocal())}')
        : '${badge.progress} of ${a.criteriaValue}${achievementUnit(a.criteriaType, a.criteriaValue)}';
    return Card(
      margin: EdgeInsets.zero,
      child: Semantics(
        label: '${a.title}. $status',
        excludeSemantics: true,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 18, 14, 18),
          child: Column(
            children: [
              Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  color: badge.earned
                      ? AppColors.peachSoft
                      : AppColors.neutralSoft,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  achievementIcon(a.criteriaType),
                  size: 34,
                  color: badge.earned ? Tone.peach.icon : AppColors.muted,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                a.title,
                textAlign: TextAlign.center,
                style: text.titleMedium,
              ),
              Text(
                status,
                textAlign: TextAlign.center,
                style: text.bodyMedium!.copyWith(color: AppColors.muted),
              ),
              if (!badge.earned) ...[
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: badge.share,
                    minHeight: 8,
                    color: AppColors.teal,
                    backgroundColor: AppColors.neutralSoft,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- 29 today's skin forecast

class ForecastScreen extends ConsumerWidget {
  const ForecastScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(remindersControllerProvider.select((s) => s.message), (
      _,
      message,
    ) {
      if (message == null) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
      ref.read(remindersControllerProvider.notifier).messageShown();
    });
    final data = ref.watch(skinForecastProvider);
    return Scaffold(
      appBar: AppBar(title: const Text("Today's skin forecast")),
      body: switch (data) {
        AsyncValue(value: final SkinForecast forecast) => _ForecastBody(
          forecast,
        ),
        AsyncValue(:final error?) => _failed(
          error,
          () => ref.invalidate(skinForecastProvider),
        ),
        _ => _loading(),
      },
    );
  }
}

class _ForecastBody extends ConsumerWidget {
  const _ForecastBody(this.forecast);

  final SkinForecast forecast;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final settings = ref.watch(remindersControllerProvider);
    final reminders = ref.read(remindersControllerProvider.notifier);
    final enabled = settings.reminders?.dailyForecast ?? forecast.enabled;
    final hasLocation = settings.location?.saved ?? forecast.hasLocation;
    final note = forecast.note;
    final weather = forecast.weather;

    Widget waiting() {
      if (!hasLocation) {
        return MessageCard(
          kind: MessageKind.info,
          icon: Icons.location_on_outlined,
          title: 'No location saved yet',
          message: settings.locationMessage ?? 'Save your approximate location (about 1 km) to get tips for your local weather.',
          action: FilledButton(
            onPressed: settings.locating
                ? null
                : () async {
                    if (await reminders.updateLocation()) {
                      ref.invalidate(skinForecastProvider);
                    }
                  },
            child: Text(settings.locating ? 'Finding you…' : 'Use my location'),
          ),
        );
      }
      if (!enabled) {
        return const MessageCard(
          kind: MessageKind.info,
          icon: Icons.notifications_off_outlined,
          title: 'The daily forecast is off',
          message:
              "Turn it on below to get tips for the day's weather at 11:00.",
        );
      }
      return const MessageCard(
        kind: MessageKind.info,
        icon: Icons.schedule_rounded,
        title: 'Your forecast arrives at 11:00',
        message: "It brings tips for your skin and today's weather.",
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
      children: [
        Text(
          longDateText(forecast.date),
          style: text.bodyLarge!.copyWith(color: AppColors.muted),
        ),
        const SizedBox(height: 16),
        if (weather != null) ...[
          GridRows(
            maxColumns: 4,
            minCellWidth: 78,
            gap: 10,
            children: [
              _WeatherTile(
                icon: Icons.thermostat_rounded,
                value: '${weather.tempMax}°',
                label: 'Max',
                spoken: 'Maximum ${weather.tempMax} degrees',
              ),
              _WeatherTile(
                icon: Icons.water_drop_rounded,
                value: '${weather.humidity}%',
                label: 'Humidity',
              ),
              _WeatherTile(
                icon: Icons.wb_sunny_outlined,
                value: '${weather.uvIndex}',
                label: 'UV index',
                spoken: 'UV index ${weather.uvIndex}, ${weather.uvLevel}',
              ),
              if (weather.airLevel != null)
                _WeatherTile(
                  icon: Icons.air_rounded,
                  value: _capitalised(weather.airLevel!),
                  label: 'Air',
                  spoken: 'Air quality ${weather.airLevel}',
                )
              else
                _WeatherTile(
                  icon: Icons.air_rounded,
                  value: '${weather.windMax}',
                  label: 'Wind km/h',
                  spoken: 'Wind up to ${weather.windMax} kilometres an hour',
                ),
            ],
          ),
          const SizedBox(height: 16),
          _TextCard(
            color: AppColors.mist,
            title: weather.headline,
            message: weather.tip,
          ),
          if (weather.sunscreen != null) ...[
            const SizedBox(height: 12),
            _TextCard(
              color: AppColors.peachSoft,
              icon: Icons.wb_sunny_rounded,
              message: weather.sunscreen!,
            ),
          ],
        ] else if (note != null)
          _TextCard(
            color: AppColors.mist,
            title: note.title ?? "Today's skin forecast",
            message: note.message,
          )
        else
          waiting(),
        const SizedBox(height: 24),
        if (settings.reminders != null)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Daily forecast at 11:00'),
            value: enabled,
            onChanged: (on) async {
              await reminders.setDailyForecast(on);
              ref.invalidate(skinForecastProvider);
            },
          ),
        if (note != null) ...[
          const SizedBox(height: 12),
          Text(
            forecast.attribution,
            style: text.bodySmall!.copyWith(color: AppColors.muted),
          ),
        ],
      ],
    );
  }
}

String _capitalised(String word) =>
    word.isEmpty ? word : word[0].toUpperCase() + word.substring(1);

class _WeatherTile extends StatelessWidget {
  const _WeatherTile({
    required this.icon,
    required this.value,
    required this.label,
    this.spoken,
  });

  final IconData icon;
  final String value;
  final String label;
  final String? spoken;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Semantics(
        label: spoken ?? '$label $value',
        excludeSemantics: true,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 16),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: AppColors.teal),
              const SizedBox(height: 6),
              // a long word ("Moderate") shrinks to fit its tile instead of breaking in two
              // (real run 2.4: "Modera / te")
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  value,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  style: text.titleLarge,
                ),
              ),
              Text(
                label,
                textAlign: TextAlign.center,
                style: text.bodyMedium!.copyWith(color: AppColors.muted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TextCard extends StatelessWidget {
  const _TextCard({
    required this.color,
    required this.message,
    this.title,
    this.icon,
  });

  final Color color;
  final String? title;
  final String message;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (icon != null) ...[
            ExcludeSemantics(child: Icon(icon, color: Tone.peach.icon)),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (title != null) ...[
                  Semantics(
                    header: true,
                    child: Text(title!, style: text.titleLarge),
                  ),
                  const SizedBox(height: 8),
                ],
                Text(message, style: text.bodyLarge),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- 30 skin tips

/// The photos between the tips (decoration only; never on alert or medical screens).
const _tipPhotos = [
  AppImages.amberDropper,
  AppImages.serumSwatches,
  AppImages.oliveBranchWhite,
  AppImages.whiteTube,
  AppImages.eucalyptus,
  AppImages.creamJarStone,
  AppImages.oliveBranchBottle,
  AppImages.leafShadowWhite,
];

class SkinTipsScreen extends ConsumerWidget {
  const SkinTipsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(skinTipsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Skin tips')),
      body: switch (data) {
        AsyncValue(value: final List<SkinTip> tips) => LayoutBuilder(
          builder: (context, constraints) {
            final scale = MediaQuery.textScalerOf(context).scale(1);
            // two cells side by side only when both stay wide enough for the text
            final pairs = constraints.maxWidth - 40 >= 2 * 150 * scale + 12;
            return ListView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
              children: [
                Text(
                  'Short, simple tips for every skin.',
                  style: Theme.of(context).textTheme.bodyLarge!
                      .copyWith(color: AppColors.muted),
                ),
                const SizedBox(height: 16),
                if (pairs)
                  GridRows(
                    children: [
                      for (final (i, tip) in tips.indexed)
                        // photo and tip swap sides on each row, as in the deck
                        ...(i.isEven
                            ? [
                                PhotoCell(_tipPhotos[i % _tipPhotos.length]),
                                _TipCard(tip),
                              ]
                            : [
                                _TipCard(tip),
                                PhotoCell(_tipPhotos[i % _tipPhotos.length]),
                              ]),
                    ],
                  )
                else
                  for (final tip in tips)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: _TipCard(tip),
                    ),
              ],
            );
          },
        ),
        AsyncValue(:final error?) => _failed(
          error,
          () => ref.invalidate(skinTipsProvider),
        ),
        _ => _loading(),
      },
    );
  }
}

class _TipCard extends StatelessWidget {
  const _TipCard(this.tip);

  final SkinTip tip;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return MergeSemantics(
      child: ClipRRect(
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
              child: ColoredBox(color: Colors.white.withValues(alpha: 0.45)),
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 170),
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      tip.title,
                      textAlign: TextAlign.center,
                      style: tipTitleStyle(context),
                    ),
                    if (tip.accent != null)
                      Text(
                        tip.accent!,
                        textAlign: TextAlign.center,
                        style: tipAccentStyle(context),
                      ),
                    const SizedBox(height: 8),
                    Text(
                      tip.text,
                      textAlign: TextAlign.center,
                      style: text.bodyMedium!.copyWith(color: AppColors.ink),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
