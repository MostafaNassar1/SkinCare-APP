import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/care_signal.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_images.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_tag.dart';
import '../../../core/widgets/find_clinic_button.dart';
import '../../../core/widgets/icon_circle.dart';
import '../../../core/widgets/level_tag.dart';
import '../../../core/widgets/message_card.dart';
import '../../../core/widgets/state_views.dart';
import '../../../core/widgets/tone.dart';
import '../controllers/routine_builder.dart';
import '../controllers/routine_screen_controllers.dart';
import '../data/routine_repository.dart';
import '../routine_args.dart';
import 'own_product_sheet.dart';
import 'routine_widgets.dart';

export '../routine_args.dart';

/// Screens 19-24 (deck v2): "Your skin today" → choose a product per step → review and save →
/// "Your routine is ready". Every concern, step, product and message comes from the server; the
/// app decides nothing medical (which product is safe, warnings, clashes).

/// Content that scrolls, with the buttons kept at the bottom (small phones, large text).
class RoutinePage extends StatelessWidget {
  const RoutinePage({
    super.key,
    required this.content,
    this.bottom = const [],
    this.appBar,
  });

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
            if (bottom.isNotEmpty)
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

Widget _loadFailed(ApiException failure, VoidCallback retry) =>
    ErrorState.forFailure(failure, onRetry: retry);

/// Loading / failed / the page: the three states every routine screen shares.
Widget _builderPage(
  BuildContext context,
  WidgetRef ref,
  String title,
  Widget Function(RoutineBuilderState state) page,
) {
  final state = ref.watch(routineBuilderProvider);
  if (state.recommendations != null) return page(state);
  return Scaffold(
    appBar: AppBar(title: Text(title)),
    body: state.loadError != null
        ? _loadFailed(
            state.loadError!,
            ref.read(routineBuilderProvider.notifier).load,
          )
        : const Center(child: CircularProgressIndicator()),
  );
}

/// Opens screen 20 for one step; [wizard] = its position in the first-time walk through the steps.
void openChooseStep(BuildContext context, StepKey key, {int? wizard}) =>
    context.push(Routes.routineChoose, extra: ChooseStepArgs(key, wizard));

// ---------------------------------------------------------------- 19 your skin today

class SkinTodayScreen extends ConsumerWidget {
  const SkinTodayScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return _builderPage(context, ref, 'Your skin today', (state) {
      final r = state.recommendations!;
      final text = Theme.of(context).textTheme;
      final fromPhoto = r.concerns.any((c) => c.sources.contains('photo'));
      final severe = [
        for (final concern in r.concerns)
          if (r.seeDermatologist.contains(concern.name)) concern,
      ];
      return RoutinePage(
        appBar: AppBar(title: const Text('Your skin today')),
        content: [
          // alerts first, plain (never next to a photo)
          if (r.changingSpotWarning != null) ...[
            MessageCard(
              kind: MessageKind.alert,
              title: 'Please see a dermatologist',
              message: r.changingSpotWarning!,
              // screen 41: the clinic link right in the alert
              action: const FindClinicButton(filled: true),
            ),
            const SizedBox(height: 12),
          ],
          if (severe.isNotEmpty) ...[
            MessageCard(
              kind: MessageKind.alert,
              icon: Icons.medical_services_rounded,
              title: 'Please see a dermatologist',
              message: [
                for (final concern in severe)
                  concern.advice ??
                      '${concern.displayName}: a dermatologist can help.',
              ].join('\n'),
              // one clinic button is enough when the changing-spot alert above has it
              action: r.changingSpotWarning == null
                  ? const FindClinicButton(filled: true)
                  : null,
            ),
            const SizedBox(height: 12),
          ],
          Text(
            r.concerns.isEmpty
                ? 'Your answers point to no visible concern. Your routine keeps your skin clean, moisturised and protected.'
                : fromPhoto
                ? 'From your latest scan and your skin quiz.'
                : 'From your skin quiz.',
            style: text.bodyLarge!.copyWith(color: AppColors.muted),
          ),
          const SizedBox(height: 16),
          for (final (i, concern) in r.concerns.indexed) ...[
            _ConcernCard(concern: concern, initiallyOpen: i == 0),
            const SizedBox(height: 12),
          ],
          if (r.skipped.isNotEmpty) ...[
            const SizedBox(height: 8),
            Semantics(
              header: true,
              child: Text('Left out for you', style: text.titleLarge),
            ),
            const SizedBox(height: 12),
            for (final skipped in r.skipped) ...[
              MessageCard(
                kind: MessageKind.info,
                title:
                    '${timeOfDayLabel(skipped.timeOfDay)} · ${skipped.title}',
                message: skipped.message,
              ),
              const SizedBox(height: 12),
            ],
          ],
          const SizedBox(height: 8),
          Text(
            r.disclaimer,
            style: text.bodyMedium!.copyWith(color: AppColors.muted),
          ),
        ],
        bottom: [
          FilledButton(
            onPressed: state.steps.isEmpty
                ? null
                : () {
                    if (state.editing) {
                      context.push(Routes.routineReview);
                    } else {
                      openChooseStep(context, state.steps.first.key, wizard: 0);
                    }
                  },
            child: Text(
              state.editing ? 'Review my routine' : 'Build my routine',
            ),
          ),
        ],
      );
    });
  }
}

class _ConcernCard extends StatelessWidget {
  const _ConcernCard({required this.concern, required this.initiallyOpen});

  final Concern concern;
  final bool initiallyOpen;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        initiallyExpanded: initiallyOpen,
        shape: const Border(),
        collapsedShape: const Border(),
        tilePadding: const EdgeInsets.fromLTRB(18, 8, 12, 8),
        childrenPadding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        title: Wrap(
          spacing: 12,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(concern.displayName, style: text.titleLarge),
            LevelTag(concern.severity),
          ],
        ),
        subtitle: Text(
          sourcesLabel(concern.sources),
          style: text.bodyMedium!.copyWith(color: AppColors.muted),
        ),
        children: [
          if (concern.about != null) ...[
            Text(concern.about!, style: text.bodyLarge),
            const SizedBox(height: 12),
          ],
          Text('What your routine does', style: text.titleMedium),
          const SizedBox(height: 4),
          Text(concern.routineFocus, style: text.bodyLarge),
          if (concern.expect != null) ...[
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const ExcludeSemantics(
                  child: Icon(
                    Icons.schedule_rounded,
                    size: 20,
                    color: AppColors.muted,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    concern.expect!,
                    style: text.bodyMedium!.copyWith(color: AppColors.muted),
                  ),
                ),
              ],
            ),
          ],
          if (concern.advice != null) ...[
            const SizedBox(height: 12),
            Text(
              concern.advice!,
              style: text.bodyMedium!.copyWith(color: AppColors.muted),
            ),
          ],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- 20 choose a product

class ChooseProductScreen extends ConsumerWidget {
  const ChooseProductScreen({super.key, required this.args});

  final ChooseStepArgs args;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return _builderPage(context, ref, 'Choose a product', (state) {
      final step = state.recommendations!.stepByKey(args.key);
      final draft = state.draftOf(args.key);
      if (step == null || draft == null) {
        // the recommendations changed meanwhile: this step is gone
        return RoutinePage(
          appBar: AppBar(title: const Text('Choose a product')),
          content: const [
            EmptyState(
              icon: Icons.update_rounded,
              title: 'This step changed',
              message:
                  'Your recommendations were updated. Go back to see them.',
            ),
          ],
        );
      }
      final builder = ref.read(routineBuilderProvider.notifier);
      final text = Theme.of(context).textTheme;
      final names = {
        for (final c in state.recommendations!.concerns) c.name: c.displayName,
      };
      final forConcerns = [for (final c in step.concerns) names[c] ?? c]
          .join(', ');
      final total = state.steps.length;
      final wizard = args.wizard;
      final showDays =
          step.category == 'treat' ||
          step.days.length < weekdays.length ||
          draft.days != null;

      void next() {
        // back in the walk on a step skipped before: "Choose" takes it again
        builder.include(step.key, true);
        if (wizard == null) {
          context.pop();
        } else if (wizard + 1 < total) {
          openChooseStep(
            context,
            state.steps[wizard + 1].key,
            wizard: wizard + 1,
          );
        } else {
          context.push(Routes.routineReview);
        }
      }

      return RoutinePage(
        appBar: AppBar(
          title: Text('${timeOfDayLabel(step.timeOfDay)} · ${step.title}'),
        ),
        content: [
          Text(
            forConcerns.isEmpty
                ? step.productType
                : '${step.productType} · for $forConcerns',
            style: text.bodyLarge!.copyWith(color: AppColors.muted),
          ),
          if (step.description != null) ...[
            const SizedBox(height: 4),
            Text(
              step.description!,
              style: text.bodyMedium!.copyWith(color: AppColors.muted),
            ),
          ],
          const SizedBox(height: 16),
          if (draft.productGone) ...[
            const MessageCard(
              kind: MessageKind.info,
              message: 'The product you chose before is no longer suggested for you. Please choose another one.',
            ),
            const SizedBox(height: 12),
          ],
          if (draft.replaces != null && draft.needsChoice) ...[
            MessageCard(
              kind: MessageKind.info,
              message:
                  'Your skin answers changed, so ${_productOf(draft.replaces!)} is no longer suggested. Choose the one you will use instead.',
            ),
            const SizedBox(height: 12),
          ],
          for (final product in step.products) ...[
            _ProductChoice(
              product: product,
              selected: draft.own == null && draft.productId == product.id,
              onTap: () => builder.chooseProduct(step.key, product.id),
            ),
            const SizedBox(height: 12),
          ],
          _OwnProductChoice(
            own: draft.own,
            onTap: () => showOwnProductSheet(context, step, draft.own),
          ),
          const SizedBox(height: 16),
          Card(
            child: CheckboxListTile(
              value: !draft.hasProduct,
              onChanged: (value) =>
                  builder.setHasProduct(step.key, !(value ?? false)),
              title: const Text("I don't have it yet"),
              subtitle: const Text(
                'This step is not counted until you tap "I have it now".',
              ),
              contentPadding: const EdgeInsets.symmetric(horizontal: 16),
            ),
          ),
          if (showDays) ...[
            const SizedBox(height: 20),
            _DaysEditor(step: step, draft: draft),
          ],
          // removing a step from the review (in the walk: "Skip this step" under the button)
          if (wizard == null) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () async {
                  if (!await confirmLeaveOut(context, step)) return;
                  builder.include(step.key, false);
                  if (context.mounted) context.pop();
                },
                icon: const Icon(Icons.remove_circle_outline_rounded),
                label: const Text('Leave this step out'),
              ),
            ),
          ],
        ],
        bottom: [
          FilledButton(
            onPressed: draft.needsChoice ? null : next,
            child: Text(
              wizard == null ? 'Choose' : 'Choose · ${wizard + 1} of $total',
            ),
          ),
          // real phone, 2026-12-25: a user who does not want a step (a third serum...) had to
          // choose a product anyway; skipped steps can be added back on the review screen
          if (wizard != null)
            TextButton(
              key: const ValueKey('skip-step'),
              onPressed: () async {
                if (!await confirmLeaveOut(context, step)) return;
                builder.include(step.key, false);
                // the next step, or the review (a skipped step waits there under "Add")
                if (!context.mounted) return;
                if (wizard + 1 < total) {
                  openChooseStep(
                    context,
                    state.steps[wizard + 1].key,
                    wizard: wizard + 1,
                  );
                } else {
                  await context.push<void>(Routes.routineReview);
                }
              },
              child: const Text(skipStepLabel),
            ),
        ],
      );
    });
  }
}

const skipStepLabel = 'Skip this step';

/// Leaving a step out: a treatment goes at once; a cleanser, moisturizer or sunscreen (the basic
/// steps every routine keeps, `baseCategories`) asks first. true = leave it out.
Future<bool> confirmLeaveOut(BuildContext context, RecommendedStep step) async {
  if (!baseCategories.contains(step.category)) return true;
  final answer = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      scrollable: true,
      title: Text('Skip ${step.title}?'),
      content: Text(
        '${step.title} is one of the basic steps every skin needs: cleanse, '
        'moisturize and protect. You can add it back later from your routine.',
      ),
      actionsAlignment: MainAxisAlignment.center,
      actionsOverflowDirection: VerticalDirection.down,
      actions: [
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: const Text('Keep this step'),
          ),
        ),
        SizedBox(
          width: double.infinity,
          child: TextButton(
            onPressed: () => Navigator.of(dialog).pop(true),
            child: const Text('Skip it'),
          ),
        ),
      ],
    ),
  );
  return answer ?? false;
}

/// One product as a selectable card (only one per step).
class _ProductChoice extends StatelessWidget {
  const _ProductChoice({
    required this.product,
    required this.selected,
    required this.onTap,
  });

  final Product product;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      selected: selected,
      inMutuallyExclusiveGroup: true,
      child: Material(
        color: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(
            color: selected ? AppColors.teal : AppColors.line,
            width: selected ? 2 : 1,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ProductPicture(imageUrl: product.imageUrl),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            product.brand,
                            style: text.bodyMedium!.copyWith(
                              color: AppColors.muted,
                            ),
                          ),
                          if (product.topPick)
                            const AppTag(
                              'Top pick',
                              icon: Icons.star_rounded,
                              tone: Tone.peach,
                            ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(product.name, style: text.titleMedium),
                      if (product.keyIngredients.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final ingredient in product.keyIngredients)
                              AppTag(ingredient, tone: Tone.teal),
                          ],
                        ),
                      ],
                      if (selected) ...[
                        const SizedBox(height: 10),
                        Text(product.directions, style: text.bodyMedium),
                      ],
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          const ExcludeSemantics(
                            child: Icon(
                              Icons.local_pharmacy_outlined,
                              size: 18,
                              color: AppColors.muted,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              product.whereToBuy,
                              style: text.bodySmall!.copyWith(
                                color: AppColors.muted,
                              ),
                            ),
                          ),
                        ],
                      ),
                      // screen 37: the closest pharmacies, around the user's location; on the
                      // chosen product only (on every card it was too heavy: 5.3 real run)
                      if (selected)
                        TextButton.icon(
                          key: ValueKey('find-nearby-${product.id}'),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            alignment: Alignment.centerLeft,
                            textStyle: text.labelMedium,
                            visualDensity: VisualDensity.compact,
                          ),
                          onPressed: () => context.push(
                            Uri(
                              path: Routes.mapNearby,
                              queryParameters: {
                                'type': 'pharmacies',
                                'product': product.name,
                              },
                            ).toString(),
                          ),
                          icon: const Icon(Icons.near_me_outlined, size: 18),
                          label: const Text('Find pharmacies nearby'),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                ExcludeSemantics(
                  child: Icon(
                    selected
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_unchecked_rounded,
                    color: selected ? AppColors.teal : AppColors.neutral,
                    size: 28,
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

class _OwnProductChoice extends StatelessWidget {
  const _OwnProductChoice({required this.own, required this.onTap});

  final OwnProduct? own;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final selected = own != null;
    return Semantics(
      button: true,
      selected: selected,
      inMutuallyExclusiveGroup: true,
      child: Material(
        color: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(
            color: selected ? AppColors.teal : AppColors.line,
            width: selected ? 2 : 1,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                const ExcludeSemantics(
                  child: IconCircle(Icons.edit_note_rounded, size: 44),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text("I'll use my own product", style: text.titleMedium),
                      Text(
                        selected
                            ? own!.name
                            : 'Type its name and what it contains.',
                        style: text.bodyMedium!.copyWith(
                          color: AppColors.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                ExcludeSemantics(
                  child: Icon(
                    selected
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_unchecked_rounded,
                    color: selected ? AppColors.teal : AppColors.neutral,
                    size: 28,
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

/// The days of a step: the recommended ones, or the user's (at least one).
class _DaysEditor extends ConsumerWidget {
  const _DaysEditor({required this.step, required this.draft});

  final RecommendedStep step;
  final StepDraft draft;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final builder = ref.read(routineBuilderProvider.notifier);
    final days = draft.days ?? step.days;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(header: true, child: Text('Days', style: text.titleMedium)),
        const SizedBox(height: 4),
        Text(
          draft.days == null
              ? 'Recommended: ${daysSentence(step.days)}.'
              : 'Your days. Recommended: ${daysSentence(step.days)}.',
          style: text.bodyMedium!.copyWith(color: AppColors.muted),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final day in weekdays)
              FilterChip(
                label: Text(dayShort[day]!, semanticsLabel: dayLong[day]),
                selected: days.contains(day),
                showCheckmark: false,
                onSelected: (on) => builder.setDays(step.key, [
                  for (final d in days)
                    if (d != day) d,
                  if (on) day,
                ]),
              ),
          ],
        ),
        if (draft.days != null)
          TextButton(
            onPressed: () => builder.setDays(step.key, null),
            child: const Text('Use the recommended days'),
          ),
      ],
    );
  }
}

// ---------------------------------------------------------------- 22 review and save

class ReviewRoutineScreen extends ConsumerStatefulWidget {
  const ReviewRoutineScreen({super.key, this.leaveOut});

  /// Screen 40's "Remove": this step starts left out (the user still saves).
  final StepKey? leaveOut;

  @override
  ConsumerState<ReviewRoutineScreen> createState() =>
      _ReviewRoutineScreenState();
}

class _ReviewRoutineScreenState extends ConsumerState<ReviewRoutineScreen> {
  @override
  void initState() {
    super.initState();
    final key = widget.leaveOut;
    // the body below watches the builder in this same frame, which keeps it alive
    if (key != null) ref.read(routineBuilderProvider.notifier).leaveOut(key);
  }

  @override
  Widget build(BuildContext context) => const _ReviewRoutineBody();
}

class _ReviewRoutineBody extends ConsumerWidget {
  const _ReviewRoutineBody();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(routineBuilderProvider, (before, now) {
      if (now.conflict != null && before?.conflict == null) {
        showStepsConflict(context, now);
      }
    });
    return _builderPage(context, ref, 'Your routine', (state) {
      final builder = ref.read(routineBuilderProvider.notifier);
      final text = Theme.of(context).textTheme;
      final out = [
        for (final step in state.steps)
          if (!(state.draftOf(step.key)?.included ?? false)) step,
      ];

      Future<void> save() async {
        final warnings = await builder.warningsBeforeSave();
        if (!context.mounted) return;
        if (warnings.isNotEmpty &&
            !await confirmUnsafeOwnProducts(context, warnings)) {
          return;
        }
        if (!context.mounted) return;
        if (!await builder.save() || !context.mounted) return;
        ref.invalidate(savedRoutineProvider);
        ref.read(careChangedSignalProvider.notifier).changed();
        context.go(
          Routes.routineReady,
          extra: ref.read(routineBuilderProvider).result,
        );
      }

      return RoutinePage(
        appBar: AppBar(title: const Text('Your routine')),
        content: [
          for (final time in ['morning', 'evening']) ...[
            if (state.includedSteps.any((s) => s.timeOfDay == time)) ...[
              TimeOfDayHeader(time),
              const SizedBox(height: 12),
              Card(
                child: Column(
                  children: [
                    for (final (i, step)
                        in state.includedSteps
                            .where((s) => s.timeOfDay == time)
                            .indexed) ...[
                      if (i > 0) const Divider(height: 1),
                      if (state.draftOf(step.key)!.swapPending)
                        _SwapRow(
                          step: step,
                          old: state.draftOf(step.key)!.replaces!,
                          onReplace: () => builder.replaceWithTopPick(step.key),
                          onChooseAnother: () =>
                              openChooseStep(context, step.key),
                        )
                      else
                        _ReviewRow(
                          step: step,
                          draft: state.draftOf(step.key)!,
                          warnings: state.draftOf(step.key)!.own == null
                              ? const []
                              : state.ownWarnings[step.key] ?? const [],
                          onEdit: () => openChooseStep(context, step.key),
                        ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 20),
            ],
          ],
          if (state.includedSteps.isEmpty)
            const EmptyState(
              icon: Icons.playlist_add_rounded,
              title: 'No steps',
              message: 'Add at least one step to save your routine.',
            ),
          if (out.isNotEmpty) ...[
            Semantics(
              header: true,
              child: Text('Not in your routine', style: text.titleLarge),
            ),
            const SizedBox(height: 12),
            Card(
              child: Column(
                children: [
                  for (final (i, step) in out.indexed) ...[
                    if (i > 0) const Divider(height: 1),
                    ListTile(
                      title: Text(step.title),
                      subtitle: Text(timeOfDayLabel(step.timeOfDay)),
                      trailing: TextButton(
                        onPressed: () => builder.include(step.key, true),
                        child: Text('Add', semanticsLabel: 'Add ${step.title}'),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 20),
          ],
          if (state.leaving.isNotEmpty) ...[
            Semantics(
              header: true,
              child: Text('No longer recommended', style: text.titleLarge),
            ),
            const SizedBox(height: 4),
            Text(
              'Your skin answers changed, so these steps will be removed when you save.',
              style: text.bodyMedium!.copyWith(color: AppColors.muted),
            ),
            const SizedBox(height: 12),
            Card(
              child: Column(
                children: [
                  for (final (i, step) in state.leaving.indexed) ...[
                    if (i > 0) const Divider(height: 1),
                    ListTile(
                      leading: const ExcludeSemantics(
                        child: Icon(Icons.remove_circle_outline_rounded),
                      ),
                      title: Text(step.title),
                      subtitle: Text(
                        [
                          timeOfDayLabel(step.timeOfDay),
                          ?step.product?.name ?? step.ownProductName,
                        ].join(' · '),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
        bottom: [
          if (state.message != null) ...[
            MessageCard(
              kind: MessageKind.info,
              message: state.requestId == null
                  ? state.message!
                  : '${state.message!} (${state.requestId!.substring(0, state.requestId!.length.clamp(0, 8))})',
            ),
            const SizedBox(height: 12),
          ],
          FilledButton(
            onPressed: state.busy || state.includedSteps.isEmpty ? null : save,
            child: state.busy
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2.5),
                  )
                : const Text('Save my routine'),
          ),
        ],
      );
    });
  }
}

class _ReviewRow extends ConsumerWidget {
  const _ReviewRow({
    required this.step,
    required this.draft,
    required this.onEdit,
    this.warnings = const [],
  });

  final RecommendedStep step;
  final StepDraft draft;
  final VoidCallback onEdit;

  /// The server's warnings about this own product (allergy, pregnancy).
  final List<IngredientWarning> warnings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final product = draft.productId == null
        ? null
        : step.productById(draft.productId!);
    final days = draft.days ?? step.days;
    return InkWell(
      onTap: onEdit,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 4, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ProductPicture(imageUrl: product?.imageUrl, size: 64),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    step.title,
                    style: text.bodyMedium!.copyWith(color: AppColors.muted),
                  ),
                  Text(
                    draft.own?.name ??
                        (product == null
                            ? 'Choose a product'
                            : '${product.brand} ${product.name}'),
                    style: text.titleMedium,
                  ),
                  if (draft.own != null ||
                      !draft.hasProduct ||
                      draft.needsChoice) ...[
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        if (draft.own != null)
                          const AppTag('Your own product', tone: Tone.teal),
                        if (!draft.hasProduct)
                          const AppTag("Don't have it yet"),
                        if (draft.needsChoice)
                          const AppTag('Needs a product', tone: Tone.warn),
                      ],
                    ),
                  ],
                  for (final warning in warnings) ...[
                    const SizedBox(height: 8),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ExcludeSemantics(
                          child: Icon(
                            Icons.warning_amber_rounded,
                            size: 20,
                            color: AppPalette.of(context).alert,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            warning.message,
                            semanticsLabel: 'Warning: ${warning.message}',
                            style: text.bodyMedium!.copyWith(
                              color: AppPalette.of(context).alert,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  if (days.length < weekdays.length) ...[
                    const SizedBox(height: 8),
                    DayChips(days),
                  ],
                  if (draft.replaces != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      'Replaces ${_productOf(draft.replaces!)}',
                      style: text.bodySmall!.copyWith(color: AppColors.muted),
                    ),
                  ],
                ],
              ),
            ),
            IconButton(
              tooltip: 'Change ${step.title}',
              onPressed: onEdit,
              icon: const Icon(Icons.edit_outlined),
            ),
          ],
        ),
      ),
    );
  }
}

/// The saved product's name, as the user knows it.
String _productOf(RoutineStep step) => step.product == null
    ? (step.ownProductName ?? step.title)
    : '${step.product!.brand} ${step.product!.name}';

/// A saved cleanser, moisturizer or sunscreen whose recommendation changed: old → new, and the
/// user replaces it or chooses another (never lost, never swapped silently).
class _SwapRow extends StatelessWidget {
  const _SwapRow({
    required this.step,
    required this.old,
    required this.onReplace,
    required this.onChooseAnother,
  });

  final RecommendedStep step;
  final RoutineStep old;
  final VoidCallback onReplace;
  final VoidCallback onChooseAnother;

  static const replaceLabel = 'Replace';
  static const chooseAnotherLabel = 'Choose another';

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final topPick = step.products.isEmpty ? null : step.products.first;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const IconCircle(Icons.swap_horiz_rounded, tone: Tone.warn),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  '${step.title}: new product suggested',
                  style: text.titleMedium,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            _productOf(old),
            style: text.bodyMedium!.copyWith(
              color: AppColors.muted,
              decoration: TextDecoration.lineThrough,
            ),
          ),
          if (topPick != null) ...[
            const SizedBox(height: 4),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const ExcludeSemantics(
                  child: Icon(Icons.arrow_forward_rounded, size: 20),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '${topPick.brand} ${topPick.name}',
                    semanticsLabel:
                        'New suggestion: ${topPick.brand} ${topPick.name}',
                    style: text.titleMedium,
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 8),
          Text(
            'Your skin answers changed, so a different product is suggested for this step.',
            style: text.bodyMedium!.copyWith(color: AppColors.muted),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              if (topPick != null)
                FilledButton(
                  onPressed: onReplace,
                  child: const Text(replaceLabel),
                ),
              OutlinedButton(
                onPressed: onChooseAnother,
                child: const Text(chooseAnotherLabel),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Asked before saving a routine whose own product contains something the user is allergic to
/// (or should avoid during a pregnancy): true = "Save anyway", false = go back, nothing saved.
Future<bool> confirmUnsafeOwnProducts(
  BuildContext context,
  List<(RecommendedStep, IngredientWarning)> warnings,
) async {
  final text = Theme.of(context).textTheme;
  final answer = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      // icon, title, text AND buttons scroll together: at 200 % text on a small phone they do
      // not fit (found by the small-phone test)
      scrollable: true,
      icon: const IconCircle(
        Icons.warning_amber_rounded,
        tone: Tone.alert,
        size: 56,
      ),
      title: const Text('Check your own product'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (step, warning) in warnings) ...[
            Text(step.title, style: text.titleSmall),
            const SizedBox(height: 2),
            Text(warning.message),
            const SizedBox(height: 12),
          ],
          const Text(
            'Nothing is saved yet. You can go back and choose another product.',
          ),
        ],
      ),
      actionsAlignment: MainAxisAlignment.center,
      actionsOverflowDirection: VerticalDirection.down,
      actions: [
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: const Text(goBackLabel),
          ),
        ),
        SizedBox(
          width: double.infinity,
          child: TextButton(
            onPressed: () => Navigator.of(dialog).pop(true),
            child: const Text(saveAnywayLabel),
          ),
        ),
      ],
    ),
  );
  return answer ?? false;
}

const goBackLabel = 'Go back and change it';
const saveAnywayLabel = 'Save anyway';

// ---------------------------------------------------------------- 23 two treatments clash

/// The steps of a clash, found by their titles (the server names them).
List<RecommendedStep> _clashingSteps(RoutineBuilderState state) {
  final conflict = state.conflict!;
  return [
    for (final title in conflict.titles)
      ...state.includedSteps.where(
        (s) =>
            s.title == title &&
            (conflict.timeOfDay == null || s.timeOfDay == conflict.timeOfDay),
      ),
  ];
}

Future<void> showStepsConflict(
  BuildContext context,
  RoutineBuilderState state,
) {
  final steps = _clashingSteps(state);
  final night = state.conflict!.timeOfDay == 'morning' ? 'morning' : 'night';
  return showDialog<void>(
    context: context,
    builder: (dialog) => AlertDialog(
      icon: const IconCircle(
        Icons.sync_problem_rounded,
        tone: Tone.warn,
        size: 56,
      ),
      title: Text("These two can't share a $night"),
      content: Text(state.conflict!.message),
      actionsAlignment: MainAxisAlignment.center,
      actionsOverflowDirection: VerticalDirection.down,
      actions: [
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: () {
              Navigator.of(dialog).pop();
              if (steps.isNotEmpty) openChooseStep(context, steps.first.key);
            },
            child: const Text('Change a product'),
          ),
        ),
        SizedBox(
          width: double.infinity,
          child: TextButton(
            onPressed: () {
              Navigator.of(dialog).pop();
              if (steps.isNotEmpty) openChooseStep(context, steps.last.key);
            },
            child: const Text('Change the days'),
          ),
        ),
      ],
    ),
  );
}

// ---------------------------------------------------------------- 24 your routine is ready

class RoutineReadyScreen extends ConsumerWidget {
  const RoutineReadyScreen({super.key, required this.result});

  final RoutineSaved result;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final reminders = ref.watch(routineReadyRemindersProvider).value;
    final morning = result.day.morning.length;
    final evening = result.day.evening.length;
    final total = morning + evening;
    String count(int n, String what) => '$n $what';

    void start() => context.go(Routes.today);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) start();
      },
      child: Scaffold(
        body: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // decoration only; never on a safety warning (warnings are below, plain)
                    const ExcludeSemantics(
                      child: Image(
                        image: AssetImage(AppImages.creamJarStone),
                        height: 260,
                        fit: BoxFit.cover,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
                      child: Column(
                        children: [
                          const ExcludeSemantics(
                            child: Icon(
                              Icons.eco_outlined,
                              color: AppColors.teal,
                              size: 32,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Semantics(
                            header: true,
                            child: Text.rich(
                              TextSpan(
                                text: 'Your routine\n',
                                children: [
                                  TextSpan(
                                    text: 'is ready',
                                    style: TextStyle(
                                      fontStyle: FontStyle.italic,
                                      color: AppColors.teal,
                                      fontFamily: AppText.serif,
                                    ),
                                  ),
                                ],
                              ),
                              textAlign: TextAlign.center,
                              style: text.headlineLarge,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            [
                              '${count(total, total == 1 ? 'step' : 'steps')}: '
                                  '$morning in the morning, $evening in the evening.',
                              if (reminders != null && reminders.routine)
                                "We'll remind you at ${reminders.morning.label} and ${reminders.evening.label}.",
                            ].join('\n'),
                            textAlign: TextAlign.center,
                            style: text.bodyLarge!.copyWith(
                              color: AppColors.muted,
                            ),
                          ),
                          for (final warning in result.warnings) ...[
                            const SizedBox(height: 12),
                            MessageCard(
                              kind: MessageKind.warning,
                              title: warning.stepTitle,
                              message:
                                  "${warning.message} You can still use it: it's your choice.",
                            ),
                          ],
                          // steps the server moved to other days, and why (its own words)
                          for (final kept in result.keptApart) ...[
                            const SizedBox(height: 12),
                            MessageCard(
                              kind: MessageKind.info,
                              title: '${kept.stepTitle}: on different days',
                              message: kept.message,
                            ),
                          ],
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
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: start,
                    child: const Text('Start today'),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
