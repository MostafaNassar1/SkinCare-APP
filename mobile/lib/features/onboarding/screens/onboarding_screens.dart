import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_images.dart';
import '../../../core/widgets/icon_circle.dart';
import '../../../core/widgets/level_tag.dart';
import '../../../core/widgets/message_card.dart';
import '../../../core/widgets/state_views.dart';
import '../../../core/widgets/tone.dart';
import '../../auth/data/auth_repository.dart';
import '../../auth/screens/auth_widgets.dart';
import '../controllers/onboarding_controllers.dart';
import '../data/onboarding_repository.dart';

/// Screens 8-11 (deck v2): skin quiz → "Your skin profile" → allergies → forecast and reminders.
/// Every question, answer, skin type, concern and message comes from the server.

/// Content that scrolls, with the buttons kept at the bottom (small phones, large text).
class _Page extends StatelessWidget {
  const _Page({required this.content, required this.bottom, this.appBar});

  final PreferredSizeWidget? appBar;
  final List<Widget> content;
  final List<Widget> bottom;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: appBar,
      body: SafeArea(
        top: appBar == null,
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: content,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: bottom,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Widget _loadFailed(ApiException failure, VoidCallback retry) => ErrorState(
  title: failure.isConnectionProblem ? 'No connection' : 'Something went wrong',
  message: failure.message,
  requestId: (failure.status ?? 0) >= 500 ? failure.requestId : null,
  onRetry: retry,
);

// ---------------------------------------------------------------- 8 skin quiz

class SkinQuizScreen extends ConsumerWidget {
  const SkinQuizScreen({super.key, this.retake = false});

  /// Retaken from the profile: a back arrow instead of "Log out", then the profile's result page.
  final bool retake;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(skinQuizControllerProvider);
    final quiz = ref.read(skinQuizControllerProvider.notifier);
    final text = Theme.of(context).textTheme;
    final question = state.question;
    final first = state.index == 0;

    Future<void> submit() async {
      if (await quiz.submit() && context.mounted) {
        unawaited(
          context.push(
            retake ? Routes.profileQuizResult : Routes.onboardingResult,
          ),
        );
      }
    }

    return PopScope(
      // Android's back goes to the previous question, not out of the quiz
      canPop: first,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) quiz.back();
      },
      child: _Page(
        appBar: AppBar(
          leading: first
              ? (retake ? const BackButton() : null)
              : IconButton(
                  tooltip: 'Previous question',
                  icon: const Icon(Icons.arrow_back_rounded),
                  onPressed: quiz.back,
                ),
          automaticallyImplyLeading: false,
          title: const Text('Skin quiz'),
          actions: [
            // a way out before the quiz (e.g. the wrong Google account was chosen)
            if (first && !retake)
              TextButton(
                onPressed: () => ref.read(authRepositoryProvider).logout(),
                child: const Text('Log out'),
              ),
            const SizedBox(width: 8),
          ],
        ),
        content: [
          if (state.loading)
            const Padding(
              padding: EdgeInsets.only(top: 120),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (state.loadError != null)
            _loadFailed(state.loadError!, quiz.load)
          else if (question != null) ...[
            // Screen readers hear one sentence ("Question 2 of 11"), not the bar's percentage
            // followed by its label ("9, Quiz progress": found in the Phase 4 real run).
            Semantics(
              label: 'Question ${state.index + 1} of ${state.count}',
              excludeSemantics: true,
              child: Row(
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: (state.index + 1) / state.count,
                        minHeight: 6,
                        backgroundColor: AppColors.line,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    '${state.index + 1} of ${state.count}',
                    style: text.bodyMedium!.copyWith(color: AppColors.muted),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 28),
            Semantics(
              header: true,
              child: Text(question.text, style: text.titleLarge),
            ),
            const SizedBox(height: 24),
            for (final option in question.options) ...[
              _AnswerCard(
                label: option.label,
                selected: state.chosen == option.id,
                onTap: state.busy ? null : () => quiz.choose(option.id),
              ),
              const SizedBox(height: 12),
            ],
          ],
        ],
        bottom: [
          if (state.message != null) ...[
            if (state.message == SkinQuizController.questionsUpdated)
              NoteCard(
                message: state.message!,
                icon: Icons.info_outline_rounded,
                tone: Tone.teal,
              )
            else
              FormErrorCard(
                message: state.message!,
                requestId: state.requestId,
              ),
            const SizedBox(height: 12),
          ],
          if (question != null)
            Row(
              children: [
                if (!first) ...[
                  Expanded(
                    flex: 2,
                    child: OutlinedButton(
                      onPressed: state.busy ? null : quiz.back,
                      child: const Text('Back'),
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  flex: 3,
                  child: BusyButton(
                    label: state.isLast ? 'See my result' : 'Next',
                    busy: state.busy,
                    onPressed: state.chosen == null
                        ? null
                        : state.isLast
                        ? submit
                        : quiz.next,
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

/// One answer: a card with a radio circle; the chosen one is teal.
class _AnswerCard extends StatelessWidget {
  const _AnswerCard({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      button: true,
      child: Material(
        color: selected ? AppColors.mist : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(
            color: selected ? AppColors.teal : AppColors.line,
            width: selected ? 2 : 1.5,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
            child: Row(
              children: [
                ExcludeSemantics(
                  child: Icon(
                    selected
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_unchecked_rounded,
                    color: selected ? AppColors.teal : AppColors.muted,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    label,
                    style: Theme.of(context).textTheme.bodyLarge,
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

// ---------------------------------------------------------------- 9 your skin profile

class SkinResultScreen extends ConsumerWidget {
  const SkinResultScreen({super.key, this.onDone});

  /// Retaken from the profile: "Done" runs this instead of going on to the allergies.
  final void Function(BuildContext context)? onDone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final result = ref.watch(skinQuizControllerProvider).result;
    if (result == null) {
      // opened without a saved quiz (e.g. an old link): back to the quiz
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) {
          context.go(onDone == null ? Routes.onboarding : Routes.profileQuiz);
        }
      });
      return const Scaffold();
    }
    final text = Theme.of(context).textTheme;
    final alerts = [
      // a changing spot is shown first (then a severe concern)
      if (result.changingSpotWarning != null)
        MessageCard(
          kind: MessageKind.alert,
          title: 'Please see a dermatologist',
          message: result.changingSpotWarning!,
        ),
      if (result.dermatologistMessage != null)
        MessageCard(
          kind: MessageKind.alert,
          icon: Icons.medical_services_rounded,
          title: 'Please see a dermatologist',
          message: result.dermatologistMessage!,
        ),
    ];
    return _Page(
      appBar: AppBar(title: const Text('Your skin profile')),
      content: [
        // photos are decoration: never next to an alert
        if (alerts.isEmpty)
          ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: const ExcludeSemantics(
              child: Image(
                image: AssetImage(AppImages.serumSwatches),
                height: 150,
                fit: BoxFit.cover,
              ),
            ),
          )
        else
          for (final alert in alerts) ...[alert, const SizedBox(height: 12)],
        const SizedBox(height: 16),
        _ProfileCard(
          icon: Icons.water_drop_outlined,
          tone: Tone.teal,
          caption: 'Skin type',
          value: result.skinTypeLabel,
          description: result.skinTypeDescription,
        ),
        const SizedBox(height: 12),
        _ProfileCard(
          icon: Icons.wb_sunny_outlined,
          tone: Tone.peach,
          caption: 'Skin tone type',
          value: result.skinToneLabel,
          description: result.skinToneDescription,
        ),
        const SizedBox(height: 24),
        Semantics(
          header: true,
          child: Text('What the quiz noticed', style: text.titleLarge),
        ),
        const SizedBox(height: 12),
        if (result.concerns.isEmpty)
          Text(
            'Your answers point to no visible concern. A photo scan can look further.',
            style: text.bodyLarge!.copyWith(color: AppColors.muted),
          )
        else
          Card(
            child: Column(
              children: [
                for (final (i, concern) in result.concerns.indexed) ...[
                  if (i > 0) const Divider(height: 1),
                  _ConcernRow(concern: concern),
                ],
              ],
            ),
          ),
        if (onDone == null) ...[
          const SizedBox(height: 16),
          Text(
            'You can retake the quiz any time from your profile.',
            style: text.bodyMedium!.copyWith(color: AppColors.muted),
          ),
        ],
      ],
      bottom: [
        if (onDone != null)
          FilledButton(
            onPressed: () => onDone!(context),
            child: const Text('Done'),
          )
        else
          FilledButton(
            onPressed: () => context.push(Routes.onboardingAllergies),
            child: const Text('Continue'),
          ),
      ],
    );
  }
}

class _ProfileCard extends StatelessWidget {
  const _ProfileCard({
    required this.icon,
    required this.tone,
    required this.caption,
    required this.value,
    required this.description,
  });

  final IconData icon;
  final Tone tone;
  final String caption;
  final String value;
  final String description;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                ExcludeSemantics(child: IconCircle(icon, tone: tone, size: 52)),
                const SizedBox(width: 16),
                Expanded(
                  child: MergeSemantics(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          caption,
                          style: text.bodyMedium!.copyWith(
                            color: AppColors.muted,
                          ),
                        ),
                        Text(value, style: text.titleLarge),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              description,
              style: text.bodyLarge!.copyWith(color: AppColors.muted),
            ),
          ],
        ),
      ),
    );
  }
}

class _ConcernRow extends StatelessWidget {
  const _ConcernRow({required this.concern});

  final FoundConcern concern;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(concern.displayName, style: text.titleMedium),
                  Text(
                    'From your answers',
                    style: text.bodyMedium!.copyWith(color: AppColors.muted),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            LevelTag(concern.severity),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- 10 allergies

/// The allergy list (onboarding now; the profile in Step 7 with its own [onSaved]).
class AllergiesScreen extends ConsumerStatefulWidget {
  const AllergiesScreen({super.key, required this.onSaved});

  /// What happens once the list is saved.
  final void Function(BuildContext context) onSaved;

  @override
  ConsumerState<AllergiesScreen> createState() => _AllergiesScreenState();
}

class _AllergiesScreenState extends ConsumerState<AllergiesScreen> {
  /// Skincare ingredients shown before "Show all".
  static const _firstActives = 6;

  final _notes = TextEditingController();
  bool _showAll = false;

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(allergiesControllerProvider);
    final controller = ref.read(allergiesControllerProvider.notifier);
    // the saved notes arrive with the list: put them in the field once
    ref.listen(allergiesControllerProvider, (before, now) {
      if ((before?.loading ?? true) && !now.loading) _notes.text = now.notes;
    });
    final text = Theme.of(context).textTheme;

    final actives = state.actives;
    final shownActives = _showAll || actives.length <= _firstActives
        ? actives
        : [
            for (final (i, ingredient) in actives.indexed)
              // a ticked one is never hidden
              if (i < _firstActives || state.selected.contains(ingredient.id))
                ingredient,
          ];

    Widget chips(List<Ingredient> ingredients) => Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final ingredient in ingredients)
          FilterChip(
            label: Text(ingredient.name),
            tooltip: ingredient.description,
            selected: state.selected.contains(ingredient.id),
            onSelected: state.busy
                ? null
                : (_) => controller.toggle(ingredient.id),
          ),
      ],
    );

    Future<void> save() async {
      if (await controller.save() && context.mounted) widget.onSaved(context);
    }

    return _Page(
      appBar: AppBar(title: const Text('Allergies')),
      content: [
        Text(
          'Products with these ingredients will never be suggested to you.',
          style: text.bodyLarge!.copyWith(color: AppColors.muted),
        ),
        const SizedBox(height: 20),
        if (state.loading)
          const Padding(
            padding: EdgeInsets.only(top: 80),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (state.loadError != null)
          _loadFailed(state.loadError!, controller.load)
        else ...[
          if (state.allergens.isNotEmpty) ...[
            Semantics(
              header: true,
              child: Text('Common allergens', style: text.titleMedium),
            ),
            const SizedBox(height: 12),
            chips(state.allergens),
            const SizedBox(height: 24),
          ],
          if (actives.isNotEmpty) ...[
            Semantics(
              header: true,
              child: Text('Skincare ingredients', style: text.titleMedium),
            ),
            const SizedBox(height: 12),
            chips(shownActives),
            if (shownActives.length < actives.length)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () => setState(() => _showAll = true),
                  child: Text('Show all ${actives.length}'),
                ),
              ),
            const SizedBox(height: 24),
          ],
          LabeledField(
            label: 'Anything else? (optional)',
            child: TextField(
              key: const ValueKey('allergy-notes'),
              controller: _notes,
              enabled: !state.busy,
              minLines: 3,
              maxLines: 5,
              maxLength: allergyNotesMaxLength,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                hintText: 'e.g. nickel, latex',
                // honest: free text is not read by the product filter
                helperText: 'Kept in your profile. Products are filtered by the ticked ingredients only.',
                helperMaxLines: 3,
              ),
              onChanged: controller.setNotes,
            ),
          ),
        ],
      ],
      bottom: [
        if (state.message != null) ...[
          FormErrorCard(message: state.message!, requestId: state.requestId),
          const SizedBox(height: 12),
        ],
        BusyButton(
          label: 'Save',
          busy: state.busy,
          onPressed: state.ingredients == null ? null : save,
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------- 11 forecast and reminders

/// Explains the daily forecast and the reminders. Android's own permission questions come later,
/// when each one is first needed (location: Phase 5; notifications: Step 8), the student's choice.
class OnboardingReadyScreen extends ConsumerWidget {
  const OnboardingReadyScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;

    Widget point(IconData icon, String title, String body) => Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: MergeSemantics(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExcludeSemantics(child: Icon(icon, color: AppColors.teal)),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: text.titleMedium),
                  const SizedBox(height: 2),
                  Text(
                    body,
                    style: text.bodyLarge!.copyWith(color: AppColors.muted),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    return Scaffold(
      backgroundColor: Colors.white,
      body: LayoutBuilder(
        builder: (context, box) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ExcludeSemantics(
                      child: Image(
                        image: const AssetImage(AppImages.oliveBranchWhite),
                        height: box.maxHeight * 0.34,
                        fit: BoxFit.cover,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 24, 24, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Semantics(
                            header: true,
                            child: Text(
                              'Your daily skin forecast',
                              style: text.headlineMedium,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            'Every day at 11:00, we combine your local weather and air quality '
                            'with your skin type, and send one useful tip.',
                            style: text.bodyLarge!.copyWith(
                              color: AppColors.muted,
                            ),
                          ),
                          const SizedBox(height: 24),
                          point(
                            Icons.location_on_outlined,
                            'Your area, not your address',
                            'Stored rounded to about 1 km.',
                          ),
                          point(
                            Icons.notifications_none_rounded,
                            'Gentle reminders',
                            'Morning and evening, for your routine. Change the times any time.',
                          ),
                          point(
                            Icons.verified_user_outlined,
                            'You decide',
                            'Your phone asks for location and notifications the first time '
                                'each one is used. "Not now" always works.',
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                child: FilledButton(
                  onPressed: () =>
                      ref.read(onboardingFinisherProvider).finish(),
                  child: const Text('Continue'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
