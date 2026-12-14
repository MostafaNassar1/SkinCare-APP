import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/device/device_location.dart';
import '../../../core/map_request.dart';
import '../../../core/providers.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/icon_circle.dart';
import '../controllers/map_controllers.dart';
import '../data/map_tiles.dart';
import '../data/place_text.dart';
import '../data/places_repository.dart';
import 'map_widgets.dart';
import 'place_sheet.dart';

/// Screen 35, the Map tab (deck v2): REAL OpenStreetMap clinics and pharmacies of Lebanon,
/// "Search a place", the Clinics / Pharmacies filters, "my location", the card of a tapped place
/// and its details (screen 36). "Show as list" gives the same places as a list, closest to the map
/// centre first (a screen reader cannot use the pins).
class MapScreen extends ConsumerStatefulWidget {
  const MapScreen({super.key});

  /// The map waits this long after it stops moving before asking for its places.
  static const settle = Duration(milliseconds: 300);

  @override
  ConsumerState<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends ConsumerState<MapScreen> {
  final _map = MapController();
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  Timer? _settle;
  LatLng _centre = LatLng(mapStart.latitude, mapStart.longitude);

  PlacesMapController get _places => ref.read(mapProvider.notifier);

  @override
  void initState() {
    super.initState();
    // "Find a clinic near me": only clinics (also when the tab was already open)
    ref.listenManual(
      mapRequestProvider,
      (_, request) => _apply(request),
      fireImmediately: true,
    );
    _searchFocus.addListener(() => setState(() {}));
  }

  void _apply(MapFilterRequest? request) {
    if (request == null) return;
    final filter = PlaceFilter.values.asNameMap()[request.filter];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(mapRequestProvider.notifier).consume();
      if (filter != null) unawaited(_places.showOnly(filter));
      // "near me": the map goes to the user (found in the 5.3 real run: it stayed where it was)
      unawaited(_locate());
    });
  }

  @override
  void dispose() {
    _settle?.cancel();
    _map.dispose();
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  /// Every camera change (finger, button, search); the places are asked once it settles.
  void _moved(MapCamera camera) {
    _centre = camera.center;
    _settle?.cancel();
    _settle = Timer(MapScreen.settle, () {
      if (!mounted) return;
      final bounds = camera.visibleBounds;
      unawaited(
        _places.showArea(
          MapArea(
            south: math.max(bounds.south, -90),
            west: math.max(bounds.west, -180),
            north: math.min(bounds.north, 90),
            east: math.min(bounds.east, 180),
          ),
        ),
      );
    });
  }

  Position get _centrePosition =>
      (latitude: _centre.latitude, longitude: _centre.longitude);

  Future<void> _locate() async {
    final position = await _places.locate();
    if (position == null || !mounted) return;
    _map.move(
      LatLng(position.latitude, position.longitude),
      math.max(_map.camera.zoom, 15),
    );
  }

  void _choose(FoundPlace place) {
    _places.select(place);
    _search.clear();
    ref.read(placeSearchProvider.notifier).clear();
    _searchFocus.unfocus();
    _map.move(
      LatLng(place.latitude, place.longitude),
      math.max(_map.camera.zoom, 16),
    );
  }

  double? _distanceFromMe(PlaceMarker place, Position? me) => me == null
      ? null
      : distanceKmBetween(
          me.latitude,
          me.longitude,
          place.latitude,
          place.longitude,
        );

  void _showList(Set<PlaceFilter> filters) => context.push(
    Routes.mapNearby,
    extra: NearbyArgs(filters: filters, centre: _centrePosition),
  );

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(mapProvider);
    final search = ref.watch(placeSearchProvider);
    final selected = state.selected;
    final me = state.me;

    final map = FlutterMap(
      mapController: _map,
      options: MapOptions(
        initialCenter: LatLng(mapStart.latitude, mapStart.longitude),
        // 15: central Beirut's pins piled on top of each other at 14 (5.3 real run)
        initialZoom: 15,
        minZoom: 7,
        maxZoom: 18,
        interactionOptions: const InteractionOptions(
          // no rotation: north stays up, like the deck
          flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
        ),
        onMapReady: () => _moved(_map.camera),
        onPositionChanged: (camera, _) => _moved(camera),
        onTap: (_, _) {
          _searchFocus.unfocus();
          _places.clearSelection();
        },
      ),
      children: [
        TileLayer(
          urlTemplate: osmTileUrl,
          userAgentPackageName: tileUserAgent,
          tileProvider: ref.watch(mapTilesProvider),
        ),
        MarkerLayer(
          markers: [
            // the tapped place last, so it is drawn above its neighbours
            for (final place in [
              ...state.visible.where((p) => p.id != selected?.id),
              ...state.visible.where((p) => p.id == selected?.id),
            ])
              Marker(
                key: ValueKey('pin-${place.id}'),
                point: LatLng(place.latitude, place.longitude),
                width: PlacePin.width,
                height: PlacePin.height,
                alignment: Alignment.topCenter,
                child: PlacePin(
                  place: place,
                  selected: place.id == selected?.id,
                  onTap: () => _places.select(place),
                ),
              ),
            if (me != null)
              Marker(
                point: LatLng(me.latitude, me.longitude),
                width: MyLocationDot.size,
                height: MyLocationDot.size,
                child: const MyLocationDot(),
              ),
          ],
        ),
      ],
    );

    final top = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SearchBox(
          controller: _search,
          focus: _searchFocus,
          onChanged: (value) => ref
              .read(placeSearchProvider.notifier)
              .typed(value, filters: state.filters, centre: _centrePosition),
          onClear: () {
            _search.clear();
            ref.read(placeSearchProvider.notifier).clear();
          },
        ),
        if (search.longEnough) _SearchResults(state: search, onChoose: _choose),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final filter in PlaceFilter.values)
              FilterChip(
                key: ValueKey('filter-${filter.name}'),
                selected: state.filters.contains(filter),
                showCheckmark: false,
                avatar: Icon(
                  filter == PlaceFilter.pharmacies
                      ? Icons.local_pharmacy_rounded
                      : Icons.local_hospital_rounded,
                  size: 18,
                ),
                label: Text(filter.label),
                onSelected: (_) => _places.toggle(filter),
              ),
            ActionChip(
              key: const ValueKey('show-list'),
              avatar: const Icon(Icons.view_list_rounded, size: 18),
              label: const Text('Show as list'),
              onPressed: () => _showList(state.filters),
            ),
          ],
        ),
        if (state.truncated)
          const _Note(
            key: ValueKey('zoom-in'),
            icon: Icons.zoom_in_rounded,
            message: 'Zoom in to see every place here.',
          ),
        if (state.failure != null)
          _Note(
            key: const ValueKey('map-failure'),
            icon: Icons.cloud_off_rounded,
            message:
                state.failure!.isConnectionProblem &&
                    !state.failure!.isServerOffline
                ? 'No connection: the places could not be loaded.'
                : state.failure!.message,
            action: TextButton(
              onPressed: _places.retry,
              child: const Text('Try again'),
            ),
          ),
        if (state.locationProblem != null)
          _Note(
            key: const ValueKey('location-problem'),
            icon: Icons.location_off_outlined,
            message: mapLocationMessages[state.locationProblem]!,
            action: Wrap(
              children: [
                if (needsSettings(state.locationProblem!))
                  TextButton(
                    onPressed: () => ref
                        .read(deviceLocationProvider)
                        .openSettings(state.locationProblem!),
                    child: const Text('Open settings'),
                  ),
                TextButton(
                  onPressed: _places.dismissLocationProblem,
                  child: const Text('OK'),
                ),
              ],
            ),
          ),
      ],
    );

    final bottom = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.bottomRight,
                child: OsmCredit(text: state.attribution, onMap: true),
              ),
            ),
            const SizedBox(width: 12),
            FloatingActionButton.small(
              heroTag: null,
              tooltip: 'Show my location',
              backgroundColor: AppColors.surface,
              foregroundColor: AppColors.teal,
              onPressed: state.locating ? null : _locate,
              child: state.locating
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    )
                  : const Icon(Icons.my_location_rounded),
            ),
          ],
        ),
        if (selected != null) ...[
          const SizedBox(height: 10),
          _PlaceCard(
            place: selected,
            distanceKm: _distanceFromMe(selected, me),
            onOpen: () => showPlaceSheet(
              context,
              place: selected,
              distanceKm: _distanceFromMe(selected, me),
            ),
            onClose: _places.clearSelection,
          ),
        ],
      ],
    );

    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(child: map),
          if (state.loading)
            const Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: LinearProgressIndicator(minHeight: 3),
            ),
          SafeArea(
            child: LayoutBuilder(
              builder: (context, box) => Column(
                children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: box.maxHeight * 0.55,
                    ),
                    child: SingleChildScrollView(
                      // the empty parts of the strip leave the map usable
                      hitTestBehavior: HitTestBehavior.deferToChild,
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                      child: Align(
                        alignment: Alignment.topCenter,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 560),
                          child: top,
                        ),
                      ),
                    ),
                  ),
                  const Spacer(),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: box.maxHeight * 0.42,
                    ),
                    child: SingleChildScrollView(
                      reverse: true,
                      hitTestBehavior: HitTestBehavior.deferToChild,
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 560),
                          child: bottom,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SearchBox extends StatelessWidget {
  const _SearchBox({
    required this.controller,
    required this.focus,
    required this.onChanged,
    required this.onClear,
  });

  final TextEditingController controller;
  final FocusNode focus;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return Material(
      elevation: 3,
      shadowColor: Colors.black26,
      borderRadius: BorderRadius.circular(28),
      color: AppColors.surface,
      child: ValueListenableBuilder(
        valueListenable: controller,
        builder: (context, value, _) => TextField(
          key: const ValueKey('place-search'),
          controller: controller,
          focusNode: focus,
          onChanged: onChanged,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: 'Search a place',
            prefixIcon: const Icon(Icons.search_rounded),
            suffixIcon: value.text.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: onClear,
                  ),
            filled: true,
            fillColor: AppColors.surface,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(28),
              borderSide: BorderSide.none,
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(28),
              borderSide: BorderSide.none,
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(28),
              borderSide: const BorderSide(color: AppColors.teal, width: 2),
            ),
          ),
        ),
      ),
    );
  }
}

class _SearchResults extends StatelessWidget {
  const _SearchResults({required this.state, required this.onChoose});

  final PlaceSearchState state;
  final ValueChanged<FoundPlace> onChoose;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final muted = text.bodyLarge!.copyWith(color: AppColors.muted);
    Widget note(String words) => Padding(
      padding: const EdgeInsets.all(16),
      child: Text(words, style: muted),
    );

    final Widget content;
    if (state.failure != null) {
      content = note(
        state.failure!.isConnectionProblem && !state.failure!.isServerOffline
            ? 'No connection. Check your internet and try again.'
            : state.failure!.message,
      );
    } else if (state.results.isEmpty) {
      content = state.loading
          ? const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            )
          : note('No place found for "${state.query}".');
    } else {
      content = Column(
        children: [
          for (final (index, place) in state.results.indexed) ...[
            if (index > 0) const Divider(height: 1),
            PlaceRow(
              key: ValueKey('found-${place.id}'),
              place: place,
              distanceKm: place.distanceKm,
              onTap: () => onChoose(place),
            ),
          ],
        ],
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: Semantics(liveRegion: true, container: true, child: content),
      ),
    );
  }
}

/// A short note over the map ("Zoom in...", "No connection", location problems).
class _Note extends StatelessWidget {
  const _Note({
    super.key,
    required this.icon,
    required this.message,
    this.action,
  });

  final IconData icon;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ExcludeSemantics(child: Icon(icon, color: AppColors.muted)),
                  const SizedBox(width: 10),
                  Expanded(child: Text(message, style: text.bodyMedium)),
                ],
              ),
              if (action != null)
                Align(alignment: Alignment.centerRight, child: action),
            ],
          ),
        ),
      ),
    );
  }
}

/// The card of the tapped place at the bottom (deck: "Hnayni · 0.4 km · Open until 23:00").
class _PlaceCard extends ConsumerWidget {
  const _PlaceCard({
    required this.place,
    required this.distanceKm,
    required this.onOpen,
    required this.onClose,
  });

  final PlaceMarker place;
  final double? distanceKm;
  final VoidCallback onOpen;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    // the details give the open status (read once, kept for the sheet)
    final hours = ref.watch(placeDetailProvider(place.id)).value?.openingHours;
    final status = hours == null
        ? null
        : openStatus(hours, ref.read(clockProvider)());
    final subtitle = placeSubtitle(place.category, distanceKm);
    return Card(
      key: const ValueKey('place-card'),
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 4, 12),
          child: Row(
            children: [
              IconCircle(
                placeIcon(place.category),
                tone: placeTone(place.category),
                size: 48,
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
                          TextSpan(text: subtitle),
                          if (status != null)
                            TextSpan(
                              text: ' · ${status.text}',
                              style: TextStyle(
                                color: status.open
                                    ? palette.success
                                    : AppColors.muted,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                        ],
                      ),
                      style: text.bodyMedium!.copyWith(color: AppColors.muted),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Close',
                icon: const Icon(Icons.close_rounded),
                onPressed: onClose,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
