import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_images.dart';
import '../../../core/widgets/app_tag.dart';
import '../../../core/widgets/tone.dart';
import '../controllers/routine_screen_controllers.dart';

/// Screen 12 (deck v2): on Today, the photo card that leads to the recommendations ("Get your
/// routine"), or, once a routine is saved, to editing it. Step 2 builds the rest of Today.
class RoutineCard extends ConsumerWidget {
  const RoutineCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final saved = ref.watch(savedRoutineProvider);
    final text = Theme.of(context).textTheme;
    if (saved.isLoading && !saved.hasValue) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (saved.hasError && !saved.hasValue) {
      return Card(
        child: ListTile(
          leading: const Icon(Icons.cloud_off_rounded),
          title: const Text("Your routine couldn't be loaded"),
          trailing: TextButton(
            onPressed: () => ref.invalidate(savedRoutineProvider),
            child: const Text('Try again'),
          ),
        ),
      );
    }
    final hasRoutine = saved.value != null;
    return ClipRRect(
      borderRadius: BorderRadius.circular(28),
      child: Stack(
        children: [
          const Positioned.fill(
            child: ExcludeSemantics(
              child: Image(
                image: AssetImage(AppImages.dropperMarble),
                fit: BoxFit.cover,
                alignment: Alignment.topCenter,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 110, 14, 14),
            child: Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: AppColors.surface.withValues(alpha: 0.96),
                borderRadius: BorderRadius.circular(22),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: AppTag(
                      hasRoutine ? 'Routine saved' : 'Skin profile ready',
                      icon: Icons.check_circle_rounded,
                      tone: Tone.teal,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Semantics(
                    header: true,
                    child: Text(
                      hasRoutine ? 'Your routine' : 'Get your routine',
                      style: text.headlineMedium,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    hasRoutine
                        ? 'Change a product, the days or the steps any time.'
                        : 'The real products that suit your skin, best first.',
                    style: text.bodyLarge!.copyWith(color: AppColors.muted),
                  ),
                  const SizedBox(height: 14),
                  if (hasRoutine) ...[
                    FilledButton(
                      onPressed: () => context.push(Routes.routineReview),
                      child: const Text('Edit my routine'),
                    ),
                    const SizedBox(height: 4),
                    TextButton(
                      onPressed: () => context.push(Routes.routine),
                      child: const Text('See your skin today'),
                    ),
                  ] else
                    FilledButton(
                      onPressed: () => context.push(Routes.routine),
                      child: const Text('See my recommendations'),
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
