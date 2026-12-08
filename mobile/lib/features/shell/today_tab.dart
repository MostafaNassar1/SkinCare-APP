import 'package:flutter/material.dart';

import '../routine/screens/routine_card.dart';
import '../today/screens/today_screen.dart';

/// The Today tab (Phase 5 Step 2, screens 25-26). Before a routine is saved it shows the routine
/// card of screen 12 ("Get your routine"): the shell joins the two features, which never import
/// each other's screens.
class TodayTab extends StatelessWidget {
  const TodayTab({super.key});

  @override
  Widget build(BuildContext context) {
    return const TodayScreen(noRoutine: RoutineCard());
  }
}
