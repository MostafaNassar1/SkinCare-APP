import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers.dart';
import '../../../core/push/notification_route.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/icon_circle.dart';
import '../../../core/widgets/state_views.dart';
import '../../../core/widgets/tone.dart';
import '../controllers/notifications_controllers.dart';
import '../data/notifications_repository.dart';

/// Screen 13 of deck v2: the inbox, newest first; unread ones on teal mist with a dot, read ones white
/// (the student chose teal mist on 2026-12-06: the first light grey was hardly visible).
class NotificationsScreen extends ConsumerWidget {
  const NotificationsScreen({super.key});

  /// A tapped row: read, and its screen opens above the inbox (Back comes back here), or the
  /// Today tab for a routine reminder; a kind the app does not know stays here.
  static void _open(
    BuildContext context,
    InboxController inbox,
    AppNotification notification,
  ) {
    unawaited(inbox.open(notification));
    final target = notificationTarget(
      notification.type,
      appointmentId: notification.appointmentId,
    );
    if (target.isInbox) return;
    if (target.tab) {
      context.go(target.path);
    } else {
      unawaited(context.push(target.path));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(inboxControllerProvider);
    final inbox = ref.read(inboxControllerProvider.notifier);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Notifications'),
        actions: [
          if (state.hasUnread)
            TextButton(
              onPressed: inbox.markAllRead,
              child: const Text('Mark all read'),
            ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(top: false, child: _body(context, ref, state, inbox)),
    );
  }

  Widget _body(
    BuildContext context,
    WidgetRef ref,
    InboxState state,
    InboxController inbox,
  ) {
    if (state.loading && state.items.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    final error = state.error;
    if (error != null && state.items.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: ErrorState(
          title: error.isConnectionProblem
              ? 'No connection'
              : 'Something went wrong',
          message: error.message,
          requestId: (error.status ?? 0) >= 500 ? error.requestId : null,
          onRetry: inbox.load,
        ),
      );
    }
    if (state.items.isEmpty) {
      return RefreshIndicator(
        onRefresh: inbox.refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(24),
          children: const [
            SizedBox(height: 60),
            EmptyState(
              icon: Icons.notifications_none_rounded,
              title: 'No notifications yet',
              message: 'Your reminders, daily skin forecast, badges and appointment reminders will appear here.',
            ),
          ],
        ),
      );
    }
    final now = ref.watch(clockProvider)();
    return RefreshIndicator(
      onRefresh: inbox.refresh,
      child: NotificationListener<ScrollNotification>(
        onNotification: (scroll) {
          if (scroll.metrics.extentAfter < 300) inbox.loadMore();
          return false;
        },
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          children: [
            Card(
              margin: EdgeInsets.zero,
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (final (i, n) in state.items.indexed) ...[
                    if (i > 0) const Divider(height: 1),
                    _NotificationRow(
                      notification: n,
                      when: sentLabel(n.sentAt, now),
                      onTap: () => _open(context, inbox, n),
                    ),
                  ],
                ],
              ),
            ),
            if (state.loadingMore)
              const Padding(
                padding: EdgeInsets.all(20),
                child: Center(child: CircularProgressIndicator()),
              ),
          ],
        ),
      ),
    );
  }
}

/// Icon and colour of a notification type; an unknown type gets a neutral bell.
(IconData, Tone) notificationLook(String type) => switch (type) {
  'weather_alert' => (Icons.wb_sunny_outlined, Tone.teal),
  'achievement' => (Icons.emoji_events_outlined, Tone.peach),
  'reminder' => (Icons.alarm_rounded, Tone.grey),
  'appointment_update' => (Icons.event_rounded, Tone.grey),
  _ => (Icons.notifications_none_rounded, Tone.grey),
};

class _NotificationRow extends StatelessWidget {
  const _NotificationRow({
    required this.notification,
    required this.when,
    required this.onTap,
  });

  final AppNotification notification;
  final String when;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final (icon, tone) = notificationLook(notification.type);
    final unread = !notification.isRead;
    final title = inboxTitle(notification);
    return Semantics(
      button: unread,
      label: unread ? 'Unread' : null,
      child: Material(
        color: unread ? AppColors.mist : AppColors.surface,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ExcludeSemantics(child: IconCircle(icon, tone: tone, size: 48)),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Text(
                              title,
                              style: text.titleMedium!.copyWith(
                                fontWeight: unread
                                    ? FontWeight.w700
                                    : FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            when,
                            style: text.bodySmall!.copyWith(
                              color: AppColors.muted,
                            ),
                          ),
                          if (unread) ...[
                            const SizedBox(width: 10),
                            const Padding(
                              padding: EdgeInsets.only(top: 4),
                              child: ExcludeSemantics(
                                child: CircleAvatar(
                                  radius: 5,
                                  backgroundColor: AppColors.teal,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        notification.message,
                        style: text.bodyMedium!.copyWith(
                          color: AppColors.muted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
