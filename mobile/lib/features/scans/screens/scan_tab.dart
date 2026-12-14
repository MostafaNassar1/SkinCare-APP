import 'package:flutter/material.dart';

import '../../../core/widgets/state_views.dart';
import 'scan_flow_screen.dart';

/// The Scan tab. Part 2.4 turns it into "My scans" (50) or "No scans yet" (52); until then it only
/// starts a new scan.
class ScanTab extends StatelessWidget {
  const ScanTab({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Scan')),
    body: EmptyState(
      icon: Icons.photo_camera_rounded,
      title: 'Scan your skin',
      message: 'Take a photo of your face to see its visible concerns.',
      action: FilledButton.icon(
        onPressed: () => openNewScan(context),
        icon: const Icon(Icons.photo_camera_rounded),
        label: const Text('Take a scan'),
      ),
    ),
  );
}
