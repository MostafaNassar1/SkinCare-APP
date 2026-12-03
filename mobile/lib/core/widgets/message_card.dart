import 'package:flutter/material.dart';

import 'tone.dart';

/// What a message means, and so its colour and icon:
/// - info: a helpful note (teal);
/// - success: something was done ("Saved");
/// - warning: the user's choice, with a warning (own product with an allergen);
/// - alert: dermatologist or safety ONLY (red keeps its meaning).
enum MessageKind {
  info(Tone.teal, Icons.info_outline_rounded),
  success(Tone.success, Icons.check_circle_rounded),
  warning(Tone.warn, Icons.warning_rounded),
  alert(Tone.alert, Icons.error_rounded);

  const MessageKind(this.tone, this.icon);

  final Tone tone;
  final IconData icon;
}

/// A coloured card with an icon, an optional title, the message and an optional action.
class MessageCard extends StatelessWidget {
  const MessageCard({
    super.key,
    required this.kind,
    required this.message,
    this.title,
    this.icon,
    this.action,
  });

  final MessageKind kind;
  final String message;
  final String? title;

  /// Replaces the kind's own icon (e.g. a stethoscope for the dermatologist alert).
  final IconData? icon;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final tone = kind.tone;
    return Semantics(
      container: true,
      liveRegion: kind == MessageKind.alert,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: tone.background,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon ?? kind.icon, size: 22, color: tone.icon),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (title != null) ...[
                        Text(
                          title!,
                          style: text.titleMedium!.copyWith(
                            color: tone.foreground,
                          ),
                        ),
                        const SizedBox(height: 4),
                      ],
                      Text(
                        message,
                        style: text.bodyMedium!.copyWith(
                          // the title carries the colour; long text stays ink for reading comfort
                          color: title == null ? tone.foreground : null,
                          fontWeight: title == null ? FontWeight.w600 : null,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (action != null) ...[const SizedBox(height: 12), action!],
          ],
        ),
      ),
    );
  }
}
