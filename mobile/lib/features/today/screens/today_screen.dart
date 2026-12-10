import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/format/date_text.dart';
import '../../../core/providers.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_logo.dart';
import '../../../core/widgets/state_views.dart';
import '../../notifications/widgets/notification_widgets.dart';
import '../../routine/data/routine_repository.dart';
import '../controllers/today_controllers.dart';
import '../data/today_repository.dart';
import 'today_widgets.dart';

/// The Today tab (screens 25 and 26 of deck v2 are its top and its steps): greeting, streak,
/// progress, reminder times, forecast, then the morning and evening steps to tick. Scrolls in
/// every orientation and text size.
class TodayScreen extends ConsumerStatefulWidget {
  const TodayScreen({
    super.key,
    required this.noRoutine,
    this.alerts,
    this.refreshAlerts,
  });

  /// Shown when no routine is saved yet ("Get your routine", screen 12; given by the shell, as a
  /// feature never imports another's screens).
  final Widget noRoutine;

  /// The safety alerts at the top (Phase 5 Step 3), also given by the shell.
  final Widget? alerts;

  /// Reads them again with Today (pull to refresh, back in the app).
  final Future<void> Function(WidgetRef ref)? refreshAlerts;

  @override
  ConsumerState<TodayScreen> createState() => _TodayScreenState();
}

class _TodayScreenState extends ConsumerState<TodayScreen> {
  late final AppLifecycleListener _lifecycle;

  /// A badge window is open: the next one waits for it.
  bool _showingBadge = false;

  @override
  void initState() {
    super.initState();
    // back in the app (maybe the next day): read today again
    _lifecycle = AppLifecycleListener(onResume: _refresh);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    ref
      ..invalidate(skinForecastProvider)
      ..invalidate(todayRemindersProvider)
      ..invalidate(greetingNameProvider);
    await Future.wait([
      ref.read(todayProvider.notifier).refresh(),
      ?widget.refreshAlerts?.call(ref),
    ]);
  }

  Future<void> _showBadges(List<Achievement> queue) async {
    if (_showingBadge || queue.isEmpty || !mounted) return;
    _showingBadge = true;
    await showNewAchievement(context, queue.first);
    _showingBadge = false;
    if (!mounted) return;
    // the next one (if any) comes through the listener, as the queue changes
    ref.read(todayProvider.notifier).achievementShown();
  }

  @override
  Widget build(BuildContext context) {
    ref
      ..listen(todayProvider.select((s) => s.notice), (before, now) {
        if (now == null || now.id == before?.id) return;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(now.text)));
      })
      ..listen(
        todayProvider.select((s) => s.newAchievements),
        (_, queue) => _showBadges(queue),
      );
    final state = ref.watch(todayProvider);
    final controller = ref.read(todayProvider.notifier);
    // watched HERE, not only by the header and the forecast card: those are built only while
    // on screen, and each return would ask the server again
    final name = ref.watch(greetingNameProvider).value;
    ref.watch(skinForecastProvider);

    final List<Widget> body;
    final day = state.day;
    if (state.loading) {
      body = const [
        Padding(
          padding: EdgeInsets.all(48),
          child: Center(child: CircularProgressIndicator()),
        ),
      ];
    } else if (state.loadError != null) {
      body = [
        ErrorState(
          requestId: state.loadError!.requestId,
          onRetry: controller.load,
        ),
      ];
    } else if (day == null) {
      body = [widget.noRoutine];
    } else {
      body = _routine(day, state, controller);
    }

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
            children: [
              _Header(day: day, streak: state.streak, name: name),
              const SizedBox(height: 16),
              const TurnOnNotificationsCard(),
              const SizedBox(height: 4),
              // safety first: above the routine, whatever its state
              ?widget.alerts,
              ...body,
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _routine(
    RoutineDay day,
    TodayState state,
    TodayController controller,
  ) {
    final reminders = ref.watch(todayRemindersProvider).value;
    Widget section(String title, List<RoutineStep> steps) {
      if (steps.isEmpty) return const SizedBox.shrink();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TodaySectionHeader(title: title, steps: steps),
          Card(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final (i, step) in steps.indexed) ...[
                  if (i > 0) const Divider(height: 1),
                  TodayStepRow(
                    key: ValueKey('step-${step.id}'),
                    day: day,
                    step: step,
                    busy: state.busy.contains(step.id),
                    onToggle: () => controller.toggle(step),
                    onProductReady: () => controller.productReady(step),
                  ),
                ],
              ],
            ),
          ),
        ],
      );
    }

    return [
      TodayBanner(day),
      const SizedBox(height: 14),
      GridRows(
        minCellWidth: 160,
        children: [
          if (reminders != null) ReminderCard(reminders),
          const MoodCard(),
        ],
      ),
      const SizedBox(height: 14),
      const ForecastCard(),
      section('Morning', day.morning),
      section('Evening', day.evening),
      const SizedBox(height: 24),
      Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            _LinkRow(
              icon: Icons.emoji_events_outlined,
              title: 'Streak and badges',
              onTap: () => context.push(Routes.streak),
            ),
            const Divider(height: 1),
            _LinkRow(
              icon: Icons.lightbulb_outline_rounded,
              title: 'Skin tips',
              onTap: () => context.push(Routes.tips),
            ),
            const Divider(height: 1),
            _LinkRow(
              icon: Icons.edit_outlined,
              title: 'Edit my routine',
              onTap: () => context.push(Routes.routineReview),
            ),
            const Divider(height: 1),
            _LinkRow(
              icon: Icons.face_retouching_natural_outlined,
              title: 'Your skin today',
              onTap: () => context.push(Routes.routine),
            ),
          ],
        ),
      ),
    ];
  }
}

/// Logo, date, "Good morning, Aya", the streak and the bell.
class _Header extends ConsumerWidget {
  const _Header({required this.day, required this.streak, this.name});

  final RoutineDay? day;

  /// The first name; null = a greeting without a name.
  final String? name;
  final Streak? streak;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final now = ref.read(clockProvider)();
    final greeting = greetingFor(now.hour);
    final date = day?.date ?? now;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: 4),
          child: AppLogo(size: 52),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                longDateText(date),
                style: text.bodyLarge!.copyWith(color: AppColors.muted),
              ),
              Semantics(
                header: true,
                child: Text(
                  name == null ? greeting : '$greeting, $name',
                  style: text.headlineMedium,
                ),
              ),
              if (streak != null) ...[
                const SizedBox(height: 8),
                StreakPill(streak!),
              ],
            ],
          ),
        ),
        const NotificationBell(),
      ],
    );
  }
}

class _LinkRow extends StatelessWidget {
  const _LinkRow({
    required this.icon,
    required this.title,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(icon, color: AppColors.teal),
      title: Text(title),
      trailing: const Icon(Icons.chevron_right_rounded, color: AppColors.muted),
      onTap: onTap,
    );
  }
}
