import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/device/link_opener.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/providers.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/icon_circle.dart';
import '../../appointments/appointment_args.dart';
import '../controllers/map_controllers.dart';
import '../data/place_text.dart';
import '../data/places_repository.dart';
import 'map_widgets.dart';

/// Screen 36: a place's details in a sheet over the map or the list (deck v2). [distanceKm] is
/// from the user (or the list's centre) when known.
Future<void> showPlaceSheet(
  BuildContext context, {
  required PlaceMarker place,
  double? distanceKm,
}) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  // above the tab bar, which would otherwise cover its bottom
  useRootNavigator: true,
  // as tall as it needs (large text), scrolling beyond the screen
  isScrollControlled: true,
  builder: (context) => PlaceSheet(place: place, distanceKm: distanceKm),
);

class PlaceSheet extends ConsumerStatefulWidget {
  const PlaceSheet({super.key, required this.place, this.distanceKm});

  final PlaceMarker place;
  final double? distanceKm;

  @override
  ConsumerState<PlaceSheet> createState() => _PlaceSheetState();
}

class _PlaceSheetState extends ConsumerState<PlaceSheet> {
  /// A link no app could open (e.g. no dialer on a tablet), shown in the sheet itself.
  String? _linkProblem;

  Future<void> _open(Uri uri) async {
    final opened = await ref.read(linkOpenerProvider).open(uri);
    if (!mounted) return;
    setState(
      () => _linkProblem = opened ? null : 'No app on this phone can open it.',
    );
  }

  /// "I booked an appointment": screen 34 with this place (the sheet closes first).
  void _booked(PlaceDetail detail) {
    final router = GoRouter.of(context);
    Navigator.of(context).pop();
    unawaited(
      router.push(
        Routes.appointmentEdit,
        extra: AppointmentArgs(
          place: AppointmentPlace(
            id: detail.id,
            name: detail.name,
            category: detail.category,
            latitude: detail.latitude,
            longitude: detail.longitude,
            address: detail.address,
            phoneNumber: detail.phone,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final place = widget.place;
    final detail = ref.watch(placeDetailProvider(place.id));

    final header = Row(
      children: [
        IconCircle(
          placeIcon(place.category),
          tone: placeTone(place.category),
          size: 52,
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(place.name, style: text.titleLarge),
              ),
              Text(
                placeSubtitle(place.category, widget.distanceKm),
                style: text.bodyLarge!.copyWith(color: AppColors.muted),
              ),
            ],
          ),
        ),
      ],
    );

    final body = switch (detail) {
      AsyncData(:final value) => _Details(
        detail: value,
        now: ref.read(clockProvider)(),
        onOpen: _open,
        // appointments are for clinics, doctors and hospitals (the server refuses pharmacies)
        onBooked: value.category == 'pharmacy' ? null : () => _booked(value),
      ),
      AsyncError(:final error) => _Problem(
        error: error,
        onRetry: () => ref.invalidate(placeDetailProvider(place.id)),
      ),
      _ => const Padding(
        padding: EdgeInsets.symmetric(vertical: 32),
        child: Center(child: CircularProgressIndicator()),
      ),
    };

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            header,
            const SizedBox(height: 16),
            body,
            if (_linkProblem != null) ...[
              const SizedBox(height: 8),
              Text(
                _linkProblem!,
                key: const ValueKey('link-problem'),
                style: text.bodyMedium!.copyWith(color: AppColors.muted),
                textAlign: TextAlign.center,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Details extends StatelessWidget {
  const _Details({
    required this.detail,
    required this.now,
    required this.onOpen,
    this.onBooked,
  });

  final PlaceDetail detail;
  final DateTime now;
  final ValueChanged<Uri> onOpen;
  final VoidCallback? onBooked;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    final hours = detail.openingHours;
    final status = hours == null ? null : openStatus(hours, now);
    final numbers = detail.phoneNumbers;
    final website = detail.website == null ? null : websiteUri(detail.website!);
    final muted = text.bodyMedium!.copyWith(color: AppColors.muted);

    Widget line(IconData icon, Widget child, {Key? key}) => Padding(
      key: key,
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(child: Icon(icon, color: AppColors.muted)),
          const SizedBox(width: 14),
          Expanded(child: child),
        ],
      ),
    );

    final directions = OutlinedButton.icon(
      key: const ValueKey('place-directions'),
      onPressed: () => onOpen(directionsUri(detail.latitude, detail.longitude)),
      icon: const Icon(Icons.directions_rounded),
      label: const Text('Directions'),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        line(
          Icons.schedule_rounded,
          hours == null
              ? Text('Opening hours not listed', style: text.bodyLarge)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (status != null)
                      Text(
                        status.text,
                        key: const ValueKey('open-status'),
                        style: text.bodyLarge!.copyWith(
                          fontWeight: FontWeight.w700,
                          color: status.open ? palette.success : AppColors.ink,
                        ),
                      ),
                    for (final hoursLine in openingHoursLines(hours))
                      Text(
                        hoursLine,
                        style: status == null ? text.bodyLarge : muted,
                      ),
                  ],
                ),
        ),
        if (detail.address != null)
          line(
            Icons.place_outlined,
            Text(detail.address!, style: text.bodyLarge),
          ),
        for (final number in numbers)
          line(
            Icons.call_outlined,
            Semantics(
              button: true,
              label: 'Call $number',
              child: InkWell(
                onTap: () => onOpen(callUri(number)),
                child: ExcludeSemantics(
                  child: Text(number, style: text.bodyLarge),
                ),
              ),
            ),
          ),
        if (website != null)
          line(
            Icons.language_rounded,
            Semantics(
              link: true,
              label: 'Website, ${websiteText(website)}',
              child: InkWell(
                key: const ValueKey('place-website'),
                onTap: () => onOpen(website),
                child: ExcludeSemantics(
                  child: Text(
                    websiteText(website),
                    style: text.bodyLarge!.copyWith(
                      color: AppColors.teal,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          ),
        const SizedBox(height: 16),
        if (numbers.isEmpty)
          directions
        else
          _CallAndDirections(
            call: FilledButton.icon(
              key: const ValueKey('place-call'),
              onPressed: () => onOpen(callUri(numbers.first)),
              icon: const Icon(Icons.call_rounded),
              label: const Text('Call'),
            ),
            directions: directions,
          ),
        if (onBooked != null) ...[
          const SizedBox(height: 8),
          TextButton.icon(
            key: const ValueKey('place-booked'),
            onPressed: onBooked,
            icon: const Icon(Icons.event_available_rounded),
            label: const Text('I booked an appointment'),
          ),
        ],
        const SizedBox(height: 12),
        Text(
          'Hours and phone numbers come from OpenStreetMap and may be out of date. '
          'Call before you go.',
          style: muted,
          textAlign: TextAlign.center,
        ),
        if (detail.osmUrl != null)
          TextButton(
            key: const ValueKey('place-improve'),
            onPressed: () => onOpen(Uri.parse(detail.osmUrl!)),
            child: const Text(
              'Wrong details? Improve this place on OpenStreetMap',
              textAlign: TextAlign.center,
            ),
          ),
        Center(child: OsmCredit(text: detail.attribution)),
      ],
    );
  }
}

/// Call and Directions side by side as in the deck; one under the other at large text sizes.
class _CallAndDirections extends StatelessWidget {
  const _CallAndDirections({required this.call, required this.directions});

  final Widget call;
  final Widget directions;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.textScalerOf(context).scale(1) > 1.3) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [call, const SizedBox(height: 12), directions],
      );
    }
    return Row(
      children: [
        Expanded(child: call),
        const SizedBox(width: 12),
        Expanded(child: directions),
      ],
    );
  }
}

class _Problem extends StatelessWidget {
  const _Problem({required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final failure = error is ApiException ? error as ApiException : null;
    final gone = failure?.code == 'place_not_found';
    final message = gone
        ? 'This place is no longer on the map: it may have closed or moved.'
        : (failure?.isConnectionProblem ?? false) &&
              !(failure?.isServerOffline ?? false)
        ? 'No connection. Check your internet and try again.'
        : failure?.message ?? 'Something went wrong. Please try again.';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          message,
          style: text.bodyLarge,
          key: const ValueKey('place-problem'),
        ),
        if (!gone)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: onRetry,
              child: const Text('Try again'),
            ),
          ),
      ],
    );
  }
}
