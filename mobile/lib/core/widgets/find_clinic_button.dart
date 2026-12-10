import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../router/routes.dart';
import '../theme/app_colors.dart';

/// "Find a clinic near me": the map of clinics (its placeholder until the map is built in
/// Phase 5 Step 5: the student's choice, 2026-12-09).
class FindClinicButton extends StatelessWidget {
  const FindClinicButton({super.key, this.filled = false, this.onBeforeOpen});

  /// The red button of screen 41; otherwise a plain link.
  final bool filled;

  /// E.g. close the sheet first.
  final VoidCallback? onBeforeOpen;

  static const label = 'Find a clinic near me';

  void _open(BuildContext context) {
    final router = GoRouter.of(context);
    onBeforeOpen?.call();
    router.go(Routes.map);
  }

  @override
  Widget build(BuildContext context) {
    const icon = Icon(Icons.location_on_outlined);
    if (filled) {
      return FilledButton.icon(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.alert,
          foregroundColor: Colors.white,
        ),
        onPressed: () => _open(context),
        icon: icon,
        label: const Text(label),
      );
    }
    return TextButton.icon(
      onPressed: () => _open(context),
      icon: icon,
      label: const Text(label),
    );
  }
}
