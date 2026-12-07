import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// A severity level as the server sends it ("mild", "moderate", "severe"): dots plus the word,
/// never colour alone (deck, principle 4), never red (red is for dermatologist and safety).
///
/// The app makes no decision from the level: it only draws it. A level it does not know yet is
/// still shown, as its word without dots, so a new server value never breaks the screen.
class LevelTag extends StatelessWidget {
  const LevelTag(this.level, {super.key});

  final String level;

  /// How many of the 3 dots are filled, for the levels known today (backend `SEVERITIES`).
  static const _dots = {'mild': 1, 'moderate': 2, 'severe': 3};

  static String label(String level) {
    final words = level.replaceAll('_', ' ').trim();
    return words.isEmpty ? '' : words[0].toUpperCase() + words.substring(1);
  }

  @override
  Widget build(BuildContext context) {
    final filled = _dots[level];
    final text = label(level);
    return Semantics(
      label: 'Level: $text',
      excludeSemantics: true,
      child: Container(
        // at least 24 high, taller with large text (a fixed 24 cut the word at 200 %)
        constraints: const BoxConstraints(minHeight: 24),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: AppColors.neutralSoft,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (filled != null) ...[
              for (var i = 0; i < 3; i++)
                Container(
                  key: ValueKey('dot-$i-${i < filled ? 'on' : 'off'}'),
                  width: 7,
                  height: 7,
                  margin: const EdgeInsets.only(right: 3),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: i < filled ? AppColors.ink : AppColors.neutral,
                  ),
                ),
              const SizedBox(width: 2),
            ],
            Text(
              text,
              style: Theme.of(context).textTheme.labelSmall!
                  .copyWith(fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}
