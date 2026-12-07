import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/message_card.dart';
import '../../../core/widgets/state_views.dart';
import '../../onboarding/data/onboarding_repository.dart';
import '../controllers/routine_builder.dart';
import '../controllers/routine_screen_controllers.dart';
import '../data/routine_repository.dart';

/// Screen 21: "Your own product", a sheet above "Choose a product". The user types the name and
/// ticks what it contains; the SERVER answers with the pregnancy / allergy warnings while they
/// tick (the student's choice A, 2026-12-07: one rule, never copied into the app). The choice
/// stays the user's.
Future<void> showOwnProductSheet(
  BuildContext context,
  RecommendedStep step,
  OwnProduct? own,
) => showModalBottomSheet<void>(
  context: context,
  useRootNavigator: true,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => OwnProductSheet(step: step, own: own),
);

class OwnProductSheet extends ConsumerStatefulWidget {
  const OwnProductSheet({super.key, required this.step, this.own});

  final RecommendedStep step;
  final OwnProduct? own;

  @override
  ConsumerState<OwnProductSheet> createState() => _OwnProductSheetState();
}

class _OwnProductSheetState extends ConsumerState<OwnProductSheet> {
  late final _name = TextEditingController(text: widget.own?.name ?? '');
  String? _nameError;

  @override
  void initState() {
    super.initState();
    final ticked = widget.own?.ingredientIds ?? const <int>{};
    Future.microtask(
      () => ref.read(ownProductSheetProvider.notifier).start(ticked),
    );
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _use() {
    final name = _name.text.trim();
    if (name.length < ownProductNameMin) {
      setState(() => _nameError = 'Type the product name.');
      return;
    }
    if (name.length > ownProductNameMax) {
      setState(
        () => _nameError = 'At most $ownProductNameMax characters, please.',
      );
      return;
    }
    final ticked = ref.read(ownProductSheetProvider).ticked;
    if (ref
        .read(routineBuilderProvider.notifier)
        .useOwnProduct(widget.step.key, name, ticked)) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(ownProductSheetProvider);
    final sheet = ref.read(ownProductSheetProvider.notifier);
    // keeps the routine's choices alive while the sheet is open
    ref.watch(routineBuilderProvider);
    final text = Theme.of(context).textTheme;
    final ingredients = state.ingredients ?? const <Ingredient>[];
    final tooMany = state.ticked.length >= ownProductIngredientsMax;

    Widget chips(List<Ingredient> list) => Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final ingredient in list)
          FilterChip(
            label: Text(ingredient.name),
            selected: state.ticked.contains(ingredient.id),
            onSelected: tooMany && !state.ticked.contains(ingredient.id)
                ? null
                : (_) => sheet.toggle(ingredient.id),
          ),
      ],
    );

    return Padding(
      // above the keyboard
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.9,
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Semantics(
                        header: true,
                        child: Text(
                          'Your own product',
                          style: text.headlineSmall,
                        ),
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: _name,
                        maxLength: ownProductNameMax,
                        textCapitalization: TextCapitalization.sentences,
                        decoration: InputDecoration(
                          labelText: 'Product name',
                          counterText: '',
                          errorText: _nameError,
                        ),
                        onChanged: (_) {
                          if (_nameError != null) {
                            setState(() => _nameError = null);
                          }
                        },
                      ),
                      const SizedBox(height: 20),
                      Semantics(
                        header: true,
                        child: Text(
                          'Does it contain any of these?',
                          style: text.titleMedium,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        "Check its label. We'll tell you if one of them is not advised for you.",
                        style: text.bodyMedium!.copyWith(
                          color: AppColors.muted,
                        ),
                      ),
                      const SizedBox(height: 12),
                      if (state.loading)
                        const Padding(
                          padding: EdgeInsets.all(24),
                          child: Center(child: CircularProgressIndicator()),
                        )
                      else if (state.loadError != null)
                        ErrorState(
                          title: state.loadError!.isConnectionProblem
                              ? 'No connection'
                              : 'Something went wrong',
                          message: state.loadError!.message,
                          onRetry: sheet.load,
                        )
                      else ...[
                        Text('Skincare ingredients', style: text.labelLarge),
                        const SizedBox(height: 8),
                        chips([
                          for (final i in ingredients)
                            if (!i.isAllergen) i,
                        ]),
                        const SizedBox(height: 16),
                        Text('Common allergens', style: text.labelLarge),
                        const SizedBox(height: 8),
                        chips([
                          for (final i in ingredients)
                            if (i.isAllergen) i,
                        ]),
                      ],
                      // the server's warnings, live; the choice stays the user's
                      for (final warning in state.warnings) ...[
                        const SizedBox(height: 12),
                        MessageCard(
                          kind: MessageKind.warning,
                          message:
                              "${warning.message} You can still use it: it's your choice.",
                        ),
                      ],
                      if (state.checkFailed) ...[
                        const SizedBox(height: 12),
                        Text(
                          "We couldn't check it right now. We'll check again when you save your routine.",
                          style: text.bodyMedium!.copyWith(
                            color: AppColors.muted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _use,
                    child: const Text('Use my product'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
