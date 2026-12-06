import 'package:flutter/material.dart';

import '../../core/widgets/state_views.dart';
import '../notifications/widgets/notification_widgets.dart';

/// The Today tab until Phase 5 builds it (screen 12): the bell of the inbox and the card that
/// asks for notifications are already here.
class TodayTab extends StatelessWidget {
  const TodayTab({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Today'),
        actions: const [NotificationBell(), SizedBox(width: 8)],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        children: const [
          TurnOnNotificationsCard(),
          SizedBox(height: 40),
          EmptyState(
            icon: Icons.wb_sunny_rounded,
            title: 'Today',
            message: 'Built in Phase 5.',
          ),
        ],
      ),
    );
  }
}
