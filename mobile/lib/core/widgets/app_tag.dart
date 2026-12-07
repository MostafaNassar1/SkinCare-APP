import 'package:flutter/material.dart';

import 'tone.dart';

/// A small label, e.g. "Top pick", "Automatic", "Not enough yet".
class AppTag extends StatelessWidget {
  const AppTag(this.text, {super.key, this.icon, this.tone = Tone.grey});

  final String text;
  final IconData? icon;
  final Tone tone;

  @override
  Widget build(BuildContext context) {
    return Container(
      // at least 24 high, taller with large text (a fixed height cut the word off at 200 %)
      constraints: const BoxConstraints(minHeight: 24),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: tone.background,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 14, color: tone.foreground),
            const SizedBox(width: 4),
          ],
          // wraps instead of overflowing when space is narrow (a long tag on a small phone)
          Flexible(
            child: Text(
              text,
              style: Theme.of(context).textTheme.labelSmall!.copyWith(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: tone.foreground,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
