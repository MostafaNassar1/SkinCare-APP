import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import 'app_tag.dart';
import 'tone.dart';

/// The icon of a badge by its kind (unknown kinds: a trophy).
IconData achievementIcon(String criteriaType) => switch (criteriaType) {
  'streak_days' => Icons.local_fire_department_rounded,
  'scans_completed' => Icons.photo_camera_rounded,
  'routine_adherence' => Icons.task_alt_rounded,
  _ => Icons.emoji_events_rounded,
};

/// Screen 27: a badge just earned (after a tick on Today, or a scan). Closed by "Great!"; the
/// caller shows the next one, if any.
Future<void> showNewBadge(
  BuildContext context, {
  required String title,
  required String? earnedText,
  required String criteriaType,
}) {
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
                      achievementIcon(criteriaType),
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
                  title,
                  textAlign: TextAlign.center,
                  style: text.headlineMedium,
                ),
              ),
              // what the user did, never the goal: "Log your routine..." read like an order
              if (earnedText != null) ...[
                const SizedBox(height: 8),
                Text(
                  earnedText,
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
