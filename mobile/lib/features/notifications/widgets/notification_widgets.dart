import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/push/push_permission.dart';
import '../../../core/router/routes.dart';
import '../../../core/widgets/message_card.dart';
import '../controllers/notifications_controllers.dart';

/// The bell of the Today header, with the number of unread messages; opens the inbox.
class NotificationBell extends ConsumerWidget {
  const NotificationBell({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unread = ref.watch(unreadCountProvider) ?? 0;
    return IconButton(
      tooltip: unread == 0 ? 'Notifications' : 'Notifications, $unread unread',
      onPressed: () async {
        await context.push(Routes.notifications);
        await ref.read(unreadCountProvider.notifier).refresh();
      },
      icon: Badge(
        isLabelVisible: unread > 0,
        // the tooltip already says it; the bare number alone was read out as the bell's name.
        // Its size follows the phone's text only up to 130 %: at 200 % it reached the screen edge.
        label: ExcludeSemantics(
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.3,
            child: Text(unread > 99 ? '99+' : '$unread'),
          ),
        ),
        child: const Icon(Icons.notifications_none_rounded),
      ),
    );
  }
}

/// On Today while notifications are not allowed: why they help, and Android's question when
/// "Turn on" is tapped (never asked by surprise: the student's decision, 2026-12-04). "Not now"
/// hides it until the app starts again.
class TurnOnNotificationsCard extends ConsumerWidget {
  const TurnOnNotificationsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(pushPermissionProvider);
    if (state.permission != PushPermission.off || state.cardDismissed) {
      return const SizedBox.shrink();
    }
    final permission = ref.read(pushPermissionProvider.notifier);
    return MessageCard(
      kind: MessageKind.info,
      icon: Icons.notifications_active_outlined,
      title: 'Turn on notifications',
      message: 'Get your routine reminders, the daily skin forecast and appointment reminders on this phone.',
      action: Wrap(
        spacing: 8,
        children: [
          FilledButton(
            onPressed: state.asking
                ? null
                : () async {
                    if (!await permission.ask() && context.mounted) {
                      _offSnack(context, permission);
                    }
                  },
            child: const Text('Turn on'),
          ),
          TextButton(
            onPressed: permission.dismissCard,
            child: const Text('Not now'),
          ),
        ],
      ),
    );
  }
}

/// On the Reminders screen when a reminder is on but Android may not show notifications.
/// "Turn on" asks Android; when Android no longer asks, it opens the app's settings page.
class NotificationsOffCard extends ConsumerWidget {
  const NotificationsOffCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(pushPermissionProvider);
    final permission = ref.read(pushPermissionProvider.notifier);
    return MessageCard(
      kind: MessageKind.warning,
      icon: Icons.notifications_off_outlined,
      title: 'Notifications are off',
      message: 'Your choices are saved, but this phone will not show them until notifications are on for SkinCare.',
      action: TextButton(
        onPressed: state.asking
            ? null
            : () async {
                if (!await permission.ask()) await permission.openSettings();
              },
        child: const Text('Turn on'),
      ),
    );
  }
}

/// Android said no: after two refusals it no longer asks, so the way is the settings page.
void _offSnack(BuildContext context, PushPermissionController permission) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: const Text('Notifications are off for SkinCare on this phone.'),
      // closes by itself (an action would keep it until tapped); the Reminders screen has the
      // same way to the settings
      persist: false,
      duration: const Duration(seconds: 6),
      action: SnackBarAction(
        label: 'Settings',
        onPressed: permission.openSettings,
      ),
    ),
  );
}
