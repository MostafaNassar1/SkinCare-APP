import 'package:flutter/material.dart';

import '../notifications/widgets/notification_widgets.dart';
import '../routine/screens/routine_card.dart';

/// The Today tab until Phase 5 Step 2 builds it: the bell of the inbox, the card that asks for
/// notifications and the routine card (screen 12, Step 1).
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
          SizedBox(height: 16),
          RoutineCard(),
        ],
      ),
    );
  }
}
