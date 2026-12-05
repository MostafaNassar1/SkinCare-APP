import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/icon_circle.dart';
import '../../../core/widgets/state_views.dart';
import '../../../core/widgets/tone.dart';

/// Pieces shared by the profile screens (deck v2, screens 14-18).

/// White rounded card holding rows separated by thin lines.
class SettingsCard extends StatelessWidget {
  const SettingsCard({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (final (i, child) in children.indexed) ...[
            if (i > 0) const Divider(height: 1),
            child,
          ],
        ],
      ),
    );
  }
}

/// One row: icon in a soft circle, title, an optional line under it, and a chevron (or [trailing]).
class SettingsRow extends StatelessWidget {
  const SettingsRow({
    super.key,
    this.icon,
    this.tone = Tone.teal,
    required this.title,
    this.subtitle,
    this.onTap,
    this.trailing,
  });

  /// null = indented without an icon (the time rows under "Routine reminders").
  final IconData? icon;
  final Tone tone;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      child: Row(
        children: [
          if (icon != null)
            ExcludeSemantics(child: IconCircle(icon!, tone: tone, size: 48))
          else
            const SizedBox(width: 48),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: text.titleMedium),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    style: text.bodyMedium!.copyWith(color: AppColors.muted),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          trailing ??
              (onTap == null
                  ? const SizedBox.shrink()
                  : const ExcludeSemantics(
                      child: Icon(
                        Icons.chevron_right_rounded,
                        color: AppColors.muted,
                      ),
                    )),
        ],
      ),
    );
    if (onTap == null) return MergeSemantics(child: content);
    return MergeSemantics(
      child: InkWell(onTap: onTap, child: content),
    );
  }
}

/// A page whose content could not be read: "No connection" or "Something went wrong" + retry.
Widget loadFailed(ApiException failure, VoidCallback retry) => ErrorState(
  title: failure.isConnectionProblem ? 'No connection' : 'Something went wrong',
  message: failure.message,
  requestId: (failure.status ?? 0) >= 500 ? failure.requestId : null,
  onRetry: retry,
);

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// "14 Mar 2003" (English only, like every text of the app).
String dayText(DateTime day) =>
    '${day.day} ${_months[day.month - 1]} ${day.year}';

/// The gender choices, in the words the app shows (the server stores the codes). An unknown
/// code from a newer server is shown as its own word.
const genderLabels = {
  'female': 'Female',
  'male': 'Male',
  'other': 'Other',
  'prefer_not_to_say': 'Prefer not to say',
};

String genderLabel(String code) => genderLabels[code] ?? code;

/// Shown at the bottom of the Profile tab (keep in step with `version:` in pubspec.yaml; a test
/// checks it).
const appVersionLabel = '1.0';
