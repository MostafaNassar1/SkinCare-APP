import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../map_request.dart';

import '../router/routes.dart';
import '../theme/app_colors.dart';

/// "Find a clinic near me": the Map tab showing clinics only (through [mapRequestProvider], so
/// this works whether the map was open before or not).
class FindClinicButton extends ConsumerWidget {
  const FindClinicButton({
    super.key,
    this.filled = false,
    this.teal = false,
    this.text = label,
    this.onBeforeOpen,
  });

  /// The red button of screen 41; otherwise a plain link.
  final bool filled;

  /// The teal button of screen 38 ("No appointments yet").
  final bool teal;

  final String text;

  /// E.g. close the sheet first.
  final VoidCallback? onBeforeOpen;

  static const label = 'Find a clinic near me';

  void _open(BuildContext context, WidgetRef ref) {
    // read before onBeforeOpen: closing a sheet unmounts this button
    final router = GoRouter.of(context);
    final request = ref.read(mapRequestProvider.notifier);
    onBeforeOpen?.call();
    request.showOnly('clinics');
    router.go(Routes.map);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const icon = Icon(Icons.location_on_outlined);
    if (filled) {
      return FilledButton.icon(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.alert,
          foregroundColor: Colors.white,
        ),
        onPressed: () => _open(context, ref),
        icon: icon,
        label: Text(text),
      );
    }
    if (teal) {
      return FilledButton.icon(
        onPressed: () => _open(context, ref),
        icon: icon,
        label: Text(text),
      );
    }
    return TextButton.icon(
      onPressed: () => _open(context, ref),
      icon: icon,
      label: Text(text),
    );
  }
}
