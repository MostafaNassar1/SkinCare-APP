import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/find_clinic_button.dart';
import '../../../core/widgets/icon_circle.dart';
import '../../../core/widgets/message_card.dart';
import '../../../core/widgets/product_picture.dart';
import '../../../core/widgets/state_views.dart';
import '../../../core/widgets/tone.dart';
import '../../routine/routine_args.dart';
import '../controllers/safety_controllers.dart';
import '../data/safety_repository.dart';

/// The safety alerts of design deck v2 (slide 22, "kept plain on purpose"): no photo, no
/// decoration, red only here. Every sentence about the user's skin comes from the server; the app
/// writes only titles and button labels.
///
/// - 39: [showReferralSheet], the dermatologist referral (pause, recommended, or continue);
/// - 40: [SafetyPausedScreen], steps whose product became unsafe (another product or remove);
/// - 41: the changing spot, a card on "Your skin today" (routine screens) with
///   [FindClinicButton] (core);
/// - [SafetyAlerts]: their cards at the top of Today, and screen 39 opening by itself.

String _timeLabel(String timeOfDay) => switch (timeOfDay) {
  'morning' => 'Morning',
  'evening' => 'Evening',
  _ => timeOfDay,
};

// ---------------------------------------------------------------- 39 see a dermatologist

/// Opens screen 39 over any tab. True when the user answered (pause or continue); null or false
/// when it was closed without an answer (the steps then stay paused, the server's default).
Future<bool?> showReferralSheet(BuildContext context) =>
    showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      // above the tab bar, which would otherwise cover its buttons
      useRootNavigator: true,
      // as tall as its text needs (large fonts, small phones), scrolling beyond the screen
      isScrollControlled: true,
      builder: (context) => const ReferralSheet(),
    );

class ReferralSheet extends ConsumerWidget {
  const ReferralSheet({super.key});

  static const pauseLabel = 'Pause treatment (recommended)';
  static const continueLabel = 'Continue my treatment';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(safetyProvider);
    final referral = state.referral;
    final controller = ref.read(safetyProvider.notifier);
    final text = Theme.of(context).textTheme;
    if (referral == null) {
      return const Padding(
        padding: EdgeInsets.all(48),
        child: Center(child: CircularProgressIndicator()),
      );
    }

    Future<void> choose(String choice) async {
      final answered = await controller.choose(choice);
      if (answered && context.mounted) Navigator.of(context).pop(true);
    }

    final asked = referral.reasons.isNotEmpty;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Align(
              alignment: Alignment.centerLeft,
              child: IconCircle(
                Icons.medical_services_outlined,
                tone: Tone.alert,
                size: 48,
              ),
            ),
            const SizedBox(height: 14),
            Semantics(
              header: true,
              child: Text(
                asked
                    ? 'We recommend seeing a dermatologist'
                    : 'Your treatment steps are paused',
                style: text.titleLarge,
              ),
            ),
            for (final reason in referral.reasons) ...[
              const SizedBox(height: 8),
              Text(reason.message, style: text.bodyLarge),
            ],
            if (referral.message != null) ...[
              const SizedBox(height: 12),
              Text(
                referral.message!,
                style: text.bodyMedium!.copyWith(color: AppColors.muted),
              ),
            ],
            if (referral.pausedSteps.isNotEmpty) ...[
              const SizedBox(height: 14),
              Card(
                margin: EdgeInsets.zero,
                child: Column(
                  children: [
                    for (final (i, step) in referral.pausedSteps.indexed) ...[
                      if (i > 0) const Divider(height: 1),
                      ListTile(
                        leading: const IconCircle(
                          Icons.pause_rounded,
                          tone: Tone.grey,
                        ),
                        title: Text(step.title),
                        subtitle: Text('${_timeLabel(step.timeOfDay)} · Treat'),
                      ),
                    ],
                  ],
                ),
              ),
            ],
            if (state.message != null) ...[
              const SizedBox(height: 14),
              MessageCard(kind: MessageKind.warning, message: state.message!),
            ],
            const SizedBox(height: 20),
            FilledButton(
              onPressed: state.choosing ? null : () => choose(Referral.pause),
              child: const Text(pauseLabel),
            ),
            const SizedBox(height: 10),
            OutlinedButton(
              onPressed: state.choosing
                  ? null
                  : () => choose(Referral.continueTreatment),
              child: const Text(continueLabel),
            ),
            const SizedBox(height: 6),
            Center(
              child: FindClinicButton(
                onBeforeOpen: () => Navigator.of(context).pop(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- 40 paused for your safety

class SafetyPausedScreen extends ConsumerStatefulWidget {
  const SafetyPausedScreen({super.key});

  @override
  ConsumerState<SafetyPausedScreen> createState() => _SafetyPausedScreenState();
}

class _SafetyPausedScreenState extends ConsumerState<SafetyPausedScreen> {
  @override
  void initState() {
    super.initState();
    // the latest list (a step may have been fixed on another phone)
    Future.microtask(() {
      if (mounted) ref.read(safetyProvider.notifier).refresh();
    });
  }

  @override
  Widget build(BuildContext context) {
    final paused = ref.watch(safetyProvider.select((s) => s.pausedForSafety));
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Paused for your safety')),
      body: RefreshIndicator(
        onRefresh: ref.read(safetyProvider.notifier).refresh,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          children: [
            if (!paused.any)
              const EmptyState(
                icon: Icons.check_circle_outline_rounded,
                title: 'Nothing is paused',
                message: 'Every step of your routine is safe for you to use.',
              )
            else ...[
              MessageCard(
                kind: MessageKind.alert,
                icon: Icons.shield_outlined,
                message: paused.message ?? '',
              ),
              for (final step in paused.steps) ...[
                const SizedBox(height: 14),
                UnsafeStepCard(step: step),
              ],
              const SizedBox(height: 16),
              Text(
                'Wrong answer? Correct it in your profile and the step comes back.',
                style: text.bodyMedium!.copyWith(color: AppColors.muted),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () => context.go(Routes.profile),
                  child: const Text('Go to my profile'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// One unsafe step: its product, why, and the only two ways out.
class UnsafeStepCard extends StatelessWidget {
  const UnsafeStepCard({super.key, required this.step});

  final UnsafeStep step;

  static const chooseLabel = 'Choose another product';
  static const removeLabel = 'Remove';

  /// Opens the review with this step's product choice on top: the user chooses, then saves.
  void _chooseAnother(BuildContext context) {
    final key = step.key;
    context.push(Routes.routineReview);
    if (key != null) {
      context.push(Routes.routineChoose, extra: ChooseStepArgs(key, null));
    }
  }

  Future<void> _remove(BuildContext context) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove ${step.title}?'),
        content: const Text(
          'Your routine opens without this step. Check it, then save. You can add the step '
          'back later from "Edit my routine".',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text(removeLabel),
          ),
        ],
      ),
    );
    if (sure != true || !context.mounted) return;
    await context.push(
      Routes.routineReview,
      extra: ReviewArgs(leaveOut: step.key),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final palette = Tone.alert;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                ProductPicture(imageUrl: step.imageUrl, size: 56),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${_timeLabel(step.timeOfDay)} · ${step.title}',
                        style: text.bodySmall!.copyWith(color: AppColors.muted),
                      ),
                      Text(
                        step.productName ?? step.title,
                        style: text.titleMedium,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            for (final problem in step.problems) ...[
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Icon(
                      Icons.error_outline_rounded,
                      size: 18,
                      color: palette.icon,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(problem.message, style: text.bodyMedium),
                  ),
                ],
              ),
            ],
            if (step.note case final note?) ...[
              const SizedBox(height: 10),
              Text(
                note,
                style: text.bodyMedium!.copyWith(color: AppColors.muted),
              ),
            ],
            const SizedBox(height: 14),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                // no "continue" on purpose (decided 2026-11-30): only a safe product or no step
                if (step.key != null && step.canChooseAnother)
                  FilledButton(
                    onPressed: () => _chooseAnother(context),
                    child: const Text(chooseLabel),
                  ),
                OutlinedButton(
                  onPressed: () => _remove(context),
                  child: const Text(removeLabel),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- the cards on Today

/// At the top of Today: "Paused for your safety" (opens screen 40) and the referral ("Change my
/// answer" reopens screen 39). Screen 39 also opens by itself when the server asks, once Today
/// is the screen in front (never over another tab or a screen above the tabs).
class SafetyAlerts extends ConsumerStatefulWidget {
  const SafetyAlerts({super.key});

  @override
  ConsumerState<SafetyAlerts> createState() => _SafetyAlertsState();
}

class _SafetyAlertsState extends ConsumerState<SafetyAlerts> {
  bool _sheetOpen = false;

  Future<void> _openSheet() async {
    if (_sheetOpen) return;
    _sheetOpen = true;
    final controller = ref.read(safetyProvider.notifier)..clearMessage();
    final answered = await showReferralSheet(context);
    _sheetOpen = false;
    if (answered != true && mounted) controller.closedWithoutAnswer();
  }

  /// Today is what the user sees: its tab is selected and nothing is open above the tabs (a
  /// screen, a dialog such as the new badge, another sheet). A hidden tab or a covered screen is
  /// also paused by Riverpod; a dialog leaves Today visible, hence the root navigator check.
  bool _inFront(BuildContext context) =>
      TickerMode.valuesOf(context).enabled &&
      (ModalRoute.of(context)?.isCurrent ?? true) &&
      !Navigator.of(context, rootNavigator: true).canPop();

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(safetyProvider);
    // build runs again when the tab or the screen in front changes (both are dependencies)
    if (state.askNow && !_sheetOpen && _inFront(context)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ref.read(safetyProvider).askNow && _inFront(context)) {
          _openSheet();
        }
      });
    }

    final referral = state.referral;
    final paused = state.pausedForSafety;
    final cards = <Widget>[
      if (paused.any)
        MessageCard(
          kind: MessageKind.alert,
          icon: Icons.shield_outlined,
          title: 'Paused for your safety',
          message: paused.message ?? '',
          action: Align(
            alignment: Alignment.centerLeft,
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.alert,
                foregroundColor: Colors.white,
              ),
              onPressed: () => context.push(Routes.safetyPaused),
              child: const Text('See what to do'),
            ),
          ),
        ),
      if (referral != null && referral.hasNews)
        MessageCard(
          kind: MessageKind.alert,
          icon: Icons.medical_services_outlined,
          title: referral.reasons.isNotEmpty
              ? 'See a dermatologist'
              : 'Treatment steps paused',
          message: referral.message!,
          action: Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton(
                onPressed: () => _openSheet(),
                child: Text(
                  referral.needsChoice ? 'Answer' : 'Change my answer',
                ),
              ),
              if (referral.reasons.isNotEmpty) const FindClinicButton(),
            ],
          ),
        ),
    ];
    if (cards.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, card) in cards.indexed) ...[
            if (i > 0) const SizedBox(height: 12),
            card,
          ],
        ],
      ),
    );
  }
}
