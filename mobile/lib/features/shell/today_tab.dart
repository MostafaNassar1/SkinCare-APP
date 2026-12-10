import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../routine/screens/routine_card.dart';
import '../safety/controllers/safety_controllers.dart';
import '../safety/screens/safety_screens.dart';
import '../today/screens/today_screen.dart';

/// The Today tab (Phase 5 Step 2, screens 25-26). Before a routine is saved it shows the routine
/// card of screen 12 ("Get your routine"); the safety alerts (Step 3, screens 39-40) sit at its
/// top: the shell joins the features, which never import each other's screens.
class TodayTab extends ConsumerWidget {
  const TodayTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // kept alive with the tab: the alert cards are built only while on screen, and each return
    // would otherwise ask the server again (listen, not watch: no rebuild of the whole tab)
    ref.listen(safetyProvider, (_, _) {});
    return TodayScreen(
      noRoutine: const RoutineCard(),
      alerts: const SafetyAlerts(),
      refreshAlerts: (ref) => ref.read(safetyProvider.notifier).refresh(),
    );
  }
}
