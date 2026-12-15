import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/format/date_text.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_images.dart';
import '../../../core/widgets/state_views.dart';
import '../controllers/scan_controllers.dart';
import '../data/scans_repository.dart';
import 'scan_flow_screen.dart';

/// The Scan tab: My scans (50), newest first, or No scans yet (52) with the first step.
class ScanTab extends ConsumerWidget {
  const ScanTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(scansListProvider);
    final controller = ref.read(scansListProvider.notifier);
    ref.listen(scansListProvider.select((s) => s.message), (_, message) {
      if (message == null) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
      controller.clearMessage();
    });
    final scans = state.scans;
    final hasScans = scans != null && scans.isNotEmpty;
    return Scaffold(
      appBar: AppBar(
        title: const Text('My scans'),
        actions: [
          if (hasScans)
            TextButton(
              onPressed: () => context.push(Routes.scanProgress),
              child: const Text('Progress'),
            ),
        ],
      ),
      floatingActionButton: hasScans
          ? FloatingActionButton.extended(
              onPressed: () => openNewScan(context),
              icon: const Icon(Icons.photo_camera_rounded),
              label: const Text('New scan'),
              shape: const StadiumBorder(),
            )
          : null,
      body: switch (scans) {
        null when state.failure != null => ErrorState.forFailure(
          state.failure!,
          onRetry: controller.refresh,
        ),
        null => const Center(child: CircularProgressIndicator()),
        [] => const NoScansYet(),
        _ => RefreshIndicator(
          onRefresh: controller.refresh,
          child: NotificationListener<ScrollNotification>(
            onNotification: (n) {
              if (n.metrics.extentAfter < 300) controller.loadMore();
              return false;
            },
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
              itemCount: scans.length + (state.hasMore ? 1 : 0),
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, i) => i == scans.length
                  ? const Padding(
                      padding: EdgeInsets.all(16),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  : ScanRow(
                      scan: scans[i],
                      // a photo link ended (10 minutes): read the list again for new ones
                      onPhotoFailed: controller.refresh,
                    ),
            ),
          ),
        ),
      },
    );
  }
}

/// One scan of the list: its face, the date, the concerns and the spots drawn.
class ScanRow extends StatelessWidget {
  const ScanRow({super.key, required this.scan, required this.onPhotoFailed});

  final ScanSummary scan;
  final VoidCallback onPhotoFailed;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final concerns = scan.concerns.isEmpty
        ? 'No visible concern'
        : scan.concerns.map((c) => c.displayName).join(' · ');
    final spots = '${scan.spotCount} spot${scan.spotCount == 1 ? '' : 's'}';
    final date = scan.scannedAt.year == DateTime.now().year
        ? shortDateText(scan.scannedAt)
        : dayText(scan.scannedAt);
    return Semantics(
      button: true,
      label: '${longDateText(scan.scannedAt)}. $concerns. $spots.',
      excludeSemantics: true,
      child: Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => context.push('${Routes.scanView}?id=${scan.id}'),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox.square(
                    dimension: 52,
                    child: ColoredBox(
                      color: AppColors.neutralSoft,
                      child: scan.photo.url == null
                          ? const Icon(
                              Icons.face_outlined,
                              color: AppColors.muted,
                            )
                          : Image.network(
                              scan.photo.url!,
                              fit: BoxFit.cover,
                              cacheWidth: 160,
                              errorBuilder: (context, _, _) {
                                // only an ENDED link is renewed (no internet must not loop)
                                if (!scan.photo.usableAt(DateTime.now())) {
                                  WidgetsBinding.instance.addPostFrameCallback(
                                    (_) => onPhotoFailed(),
                                  );
                                }
                                return const Icon(
                                  Icons.face_outlined,
                                  color: AppColors.muted,
                                );
                              },
                            ),
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(date, style: text.titleSmall),
                      const SizedBox(height: 2),
                      Text(
                        concerns,
                        style: text.bodySmall!.copyWith(color: AppColors.muted),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  spots,
                  style: text.bodySmall!.copyWith(color: AppColors.muted),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Screen 52: the olive-branch photo and the next step.
class NoScansYet extends StatelessWidget {
  const NoScansYet({super.key});

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          children: [
            ExcludeSemantics(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: const Image(
                  image: AssetImage(AppImages.oliveBranchBottle),
                  width: 220,
                  height: 240,
                  fit: BoxFit.cover,
                ),
              ),
            ),
            const SizedBox(height: 24),
            Semantics(
              header: true,
              child: Text(
                'No scans yet',
                style: text.headlineMedium,
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Take your first scan to see your visible skin concerns and how they change '
              'over time.',
              style: text.bodyMedium!.copyWith(color: AppColors.muted),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: () => openNewScan(context),
              icon: const Icon(Icons.photo_camera_rounded),
              label: const Text('Take a scan'),
            ),
          ],
        ),
      ),
    );
  }
}
