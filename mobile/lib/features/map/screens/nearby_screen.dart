import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/message_card.dart';
import '../../../core/widgets/state_views.dart';
import '../controllers/map_controllers.dart';
import '../data/place_text.dart';
import '../data/places_repository.dart';
import 'map_widgets.dart';
import 'place_sheet.dart';

/// Screen 37: places closest first, with the distance. "Pharmacies near you" from a product's
/// "Find nearby" (around the phone); the map's "Show as list" (around the map's centre) is the same
/// places for a screen reader, which cannot use the pins.
class NearbyScreen extends ConsumerWidget {
  const NearbyScreen({super.key, required this.args});

  final NearbyArgs args;

  String get title {
    final what = switch (placeType(args.filters)) {
      'pharmacies' => 'Pharmacies',
      'clinics' => 'Clinics',
      _ => 'Places',
    };
    return args.centre == null ? '$what near you' : '$what in this area';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(nearbyProvider(args));
    final controller = ref.read(nearbyProvider(args).notifier);
    final text = Theme.of(context).textTheme;
    final what = title.split(' ').first.toLowerCase();

    final Widget body;
    if (state.loading) {
      body = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text(
              args.centre == null
                  ? 'Finding $what near you…'
                  : 'Finding $what…',
              style: text.bodyLarge,
            ),
          ],
        ),
      );
    } else if (state.locationProblem != null) {
      final problem = state.locationProblem!;
      body = EmptyState(
        icon: Icons.location_off_outlined,
        title: 'Where are you?',
        message: mapLocationMessages[problem]!,
        action: Wrap(
          alignment: WrapAlignment.center,
          spacing: 12,
          runSpacing: 8,
          children: [
            if (needsSettings(problem))
              OutlinedButton(
                onPressed: () => controller.openSettings(problem),
                child: const Text('Open settings'),
              ),
            FilledButton(
              onPressed: controller.load,
              child: const Text('Try again'),
            ),
          ],
        ),
      );
    } else if (state.failure != null) {
      final failure = state.failure!;
      body = ErrorState(
        title: failure.isConnectionProblem
            ? 'No connection'
            : 'Something went wrong',
        message: failure.message,
        requestId: (failure.status ?? 0) >= 500 ? failure.requestId : null,
        onRetry: controller.load,
      );
    } else if (state.places.isEmpty) {
      body = EmptyState(
        icon: Icons.travel_explore_rounded,
        title: 'Nothing nearby',
        message:
            'No $what within ${NearbyController.widestRadiusKm.round()} km'
            '${args.centre == null ? ' of you' : ' of this area'}.',
      );
    } else {
      final widened = state.radiusKm == NearbyController.widestRadiusKm;
      final now = ref.read(clockProvider)();
      final mixed = placeType(args.filters) == 'all';
      body = RefreshIndicator(
        onRefresh: controller.load,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 16),
          children: [
            if (args.product case final String product
                when product.trim().isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: MessageCard(
                  key: const ValueKey('product-note'),
                  kind: MessageKind.info,
                  icon: Icons.storefront_outlined,
                  message:
                      '${product.trim()} is available in pharmacies. '
                      "Call ahead to check it's in stock.",
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Text(
                widened
                    ? 'Nothing within ${NearbyController.firstRadiusKm.round()} km, so '
                          'places up to ${NearbyController.widestRadiusKm.round()} km '
                          'are shown. Closest first, in a straight line.'
                    : 'Closest first. Distances are in a straight line.',
                style: text.bodyMedium!.copyWith(color: AppColors.muted),
              ),
            ),
            Card(
              margin: const EdgeInsets.symmetric(horizontal: 16),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (final (index, place) in state.places.indexed) ...[
                    if (index > 0) const Divider(height: 1),
                    NearbyRow(
                      key: ValueKey('nearby-${place.id}'),
                      place: place,
                      status: place.openingHours == null
                          ? null
                          : openStatus(place.openingHours!, now),
                      showKind: mixed,
                      onTap: () => showPlaceSheet(
                        context,
                        place: place,
                        distanceKm: place.distanceKm,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Center(child: OsmCredit(text: state.attribution)),
          ],
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: body,
          ),
        ),
      ),
    );
  }
}
