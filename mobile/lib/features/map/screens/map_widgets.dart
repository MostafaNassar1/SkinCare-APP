import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/device/device_location.dart';
import '../../../core/device/link_opener.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/icon_circle.dart';
import '../../../core/widgets/tone.dart';
import '../data/place_text.dart';
import '../data/places_repository.dart';

/// Pharmacies teal, clinics / doctors / hospitals red with a medical cross, as in the approved
/// deck (screens 35-36). The icon differs too, so colour is never the only difference.
IconData placeIcon(String category) => category == 'pharmacy'
    ? Icons.local_pharmacy_rounded
    : Icons.local_hospital_rounded;

Tone placeTone(String category) =>
    category == 'pharmacy' ? Tone.teal : Tone.alert;

Color _pinColour(String category) =>
    category == 'pharmacy' ? AppColors.teal : AppColors.alert;

/// Why the phone's position is unknown, in words (the map and the nearby lists).
const mapLocationMessages = {
  LocationProblem.serviceOff: 'Location is turned off on this phone. Turn it on to see places near you.',
  LocationProblem.denied:
      'SkinCare needs your approximate location to show places near you. '
      'You can allow it when you try again.',
  LocationProblem.deniedForever: 'Location is not allowed for SkinCare. You can allow it in the phone settings.',
  LocationProblem.failed: "We couldn't find your location. Please try again.",
};

/// Only these two can be fixed in the phone settings.
bool needsSettings(LocationProblem problem) =>
    problem == LocationProblem.serviceOff ||
    problem == LocationProblem.deniedForever;

/// A marker: a pin with the place's icon. A screen reader hears "Pharmacie Mazen, Pharmacy".
class PlacePin extends StatelessWidget {
  const PlacePin({
    super.key,
    required this.place,
    required this.selected,
    required this.onTap,
  });

  static const width = 44.0;
  static const height = 52.0;

  final PlaceMarker place;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colour = _pinColour(place.category);
    return Semantics(
      button: true,
      selected: selected,
      label: '${place.name}, ${categoryLabel(place.category)}',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ExcludeSemantics(
          child: AnimatedScale(
            scale: selected ? 1.2 : 1,
            alignment: Alignment.bottomCenter,
            duration: const Duration(milliseconds: 150),
            child: CustomPaint(
              painter: _PinPainter(colour, selected: selected),
              child: SizedBox(
                width: width,
                height: height,
                child: Align(
                  alignment: const Alignment(0, -0.42),
                  child: Icon(
                    placeIcon(place.category),
                    size: 20,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PinPainter extends CustomPainter {
  _PinPainter(this.colour, {required this.selected});

  final Color colour;
  final bool selected;

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.width / 2 - 3;
    final centre = Offset(size.width / 2, r + 3);
    final path = Path()
      ..addOval(Rect.fromCircle(center: centre, radius: r))
      ..moveTo(centre.dx - r * 0.62, centre.dy + r * 0.78)
      ..lineTo(size.width / 2, size.height - 1)
      ..lineTo(centre.dx + r * 0.62, centre.dy + r * 0.78)
      ..close();
    canvas.drawShadow(path, Colors.black, 2, false);
    canvas.drawPath(path, Paint()..color = colour);
    canvas.drawPath(
      path,
      Paint()
        ..color = selected ? AppColors.ink : Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = selected ? 2.5 : 2,
    );
  }

  @override
  bool shouldRepaint(_PinPainter old) =>
      old.colour != colour || old.selected != selected;
}

/// The user's position: a blue dot with a soft ring (the usual "you are here").
class MyLocationDot extends StatelessWidget {
  const MyLocationDot({super.key});

  static const size = 34.0;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Your approximate location',
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: const Color(0xFF3B6FD8).withValues(alpha: 0.18),
        ),
        alignment: Alignment.center,
        child: Container(
          width: 16,
          height: 16,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: const Color(0xFF3B6FD8),
            border: Border.all(color: Colors.white, width: 2.5),
          ),
        ),
      ),
    );
  }
}

/// "Pharmacy · 420 m" (the distance only when known).
String placeSubtitle(String category, double? distanceKm) => [
  categoryLabel(category),
  if (distanceKm != null) distanceText(distanceKm),
].join(' · ');

/// One place in a list: icon, name, kind and distance; opens its details.
class PlaceRow extends StatelessWidget {
  const PlaceRow({
    super.key,
    required this.place,
    required this.onTap,
    this.distanceKm,
  });

  final PlaceMarker place;
  final double? distanceKm;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            IconCircle(
              placeIcon(place.category),
              tone: placeTone(place.category),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(place.name, style: text.titleMedium),
                  Text(
                    placeSubtitle(place.category, distanceKm),
                    style: text.bodyMedium!.copyWith(color: AppColors.muted),
                  ),
                ],
              ),
            ),
            const ExcludeSemantics(
              child: Icon(Icons.chevron_right_rounded, color: AppColors.muted),
            ),
          ],
        ),
      ),
    );
  }
}

/// One place of screen 37 (deck): name, open status ("Open until 23:00", "Hours not listed"),
/// distance on the right. [showKind] adds "Hospital · " when the list mixes kinds.
class NearbyRow extends StatelessWidget {
  const NearbyRow({
    super.key,
    required this.place,
    required this.status,
    required this.showKind,
    required this.onTap,
  });

  final NearbyPlace place;

  /// From [openStatus]; null with hours listed = rules the app does not read (said so).
  final OpenStatus? status;
  final bool showKind;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    final hours = switch (status) {
      final OpenStatus s => s.text,
      null when place.openingHours == null => 'Hours not listed',
      null => 'See opening hours',
    };
    final distance = distanceText(place.distanceKm);
    return Semantics(
      button: true,
      label: [
        place.name,
        if (showKind) categoryLabel(place.category),
        hours,
        distance,
      ].join(', '),
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              IconCircle(
                placeIcon(place.category),
                tone: placeTone(place.category),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(place.name, style: text.titleMedium),
                    Text.rich(
                      TextSpan(
                        children: [
                          if (showKind)
                            TextSpan(
                              text: '${categoryLabel(place.category)} · ',
                            ),
                          TextSpan(
                            text: hours,
                            style: status?.open == true
                                ? TextStyle(
                                    color: palette.success,
                                    fontWeight: FontWeight.w600,
                                  )
                                : null,
                          ),
                        ],
                      ),
                      style: text.bodyMedium!.copyWith(color: AppColors.muted),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Text(
                distance,
                key: ValueKey('distance-${place.id}'),
                style: text.bodyMedium!.copyWith(color: AppColors.muted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "© OpenStreetMap contributors", required next to the map and the lists by the ODbL licence;
/// tapping it opens OpenStreetMap's copyright page.
class OsmCredit extends ConsumerWidget {
  const OsmCredit({super.key, required this.text, this.onMap = false});

  final String text;

  /// On the map: a small white label so it stays readable over any tile.
  final bool onMap;

  static final copyright = Uri.https('www.openstreetmap.org', '/copyright');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final style = Theme.of(context).textTheme.bodySmall!
        .copyWith(color: AppColors.ink);
    final label = Text(text, style: style);
    return Semantics(
      link: true,
      label: text,
      child: InkWell(
        key: const ValueKey('osm-credit'),
        onTap: () => ref.read(linkOpenerProvider).open(copyright),
        child: ExcludeSemantics(
          child: onMap
              ? Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.88),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: label,
                )
              : Padding(padding: const EdgeInsets.all(8), child: label),
        ),
      ),
    );
  }
}
