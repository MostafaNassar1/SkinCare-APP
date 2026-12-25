import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/device/device_location.dart';
import '../../../core/network/api_exception.dart';
import '../data/place_text.dart';
import '../data/places_repository.dart';

typedef Position = ({double latitude, double longitude});

/// Where the map opens before the user's position is known: Beirut.
const Position mapStart = (latitude: 33.8938, longitude: 35.5018);

/// The OpenStreetMap credit, shown even before the first answer arrives (ODbL licence).
const osmCredit = '© OpenStreetMap contributors';

/// Whether [place] belongs to one of [filters] (clinics = clinic, doctor, hospital).
bool placeMatches(PlaceMarker place, Set<PlaceFilter> filters) => filters
    .contains(place.isPharmacy ? PlaceFilter.pharmacies : PlaceFilter.clinics);

// ---------------------------------------------------------------- the map (screen 35)

class MapState {
  const MapState({
    required this.filters,
    this.area,
    this.places = const [],
    this.truncated = false,
    this.attribution = osmCredit,
    this.loading = false,
    this.failure,
    this.me,
    this.locating = false,
    this.locationProblem,
    this.selected,
  });

  /// Clinics, pharmacies or both (never none).
  final Set<PlaceFilter> filters;

  /// The map area last asked for.
  final MapArea? area;
  final List<PlaceMarker> places;

  /// More than 500 places in the area: "Zoom in to see every place".
  final bool truncated;
  final String attribution;
  final bool loading;
  final ApiException? failure;

  /// The user's position, once they asked for it ("my location").
  final Position? me;
  final bool locating;
  final LocationProblem? locationProblem;

  /// The place whose card is shown at the bottom (a tapped marker or search result).
  final PlaceMarker? selected;

  /// The markers to draw: a filter turned off disappears at once, before the server answers.
  List<PlaceMarker> get visible => [
    for (final place in places)
      if (placeMatches(place, filters)) place,
  ];

  MapState copyWith({
    Set<PlaceFilter>? filters,
    MapArea? area,
    List<PlaceMarker>? places,
    bool? truncated,
    String? attribution,
    bool? loading,
    ApiException? failure,
    bool clearFailure = false,
    Position? me,
    bool? locating,
    LocationProblem? locationProblem,
    bool clearLocationProblem = false,
    PlaceMarker? selected,
    bool clearSelected = false,
  }) => MapState(
    filters: filters ?? this.filters,
    area: area ?? this.area,
    places: places ?? this.places,
    truncated: truncated ?? this.truncated,
    attribution: attribution ?? this.attribution,
    loading: loading ?? this.loading,
    failure: clearFailure ? null : (failure ?? this.failure),
    me: me ?? this.me,
    locating: locating ?? this.locating,
    locationProblem: clearLocationProblem
        ? null
        : (locationProblem ?? this.locationProblem),
    selected: clearSelected ? null : (selected ?? this.selected),
  );
}

class PlacesMapController extends Notifier<MapState> {
  @override
  MapState build() =>
      const MapState(filters: {PlaceFilter.clinics, PlaceFilter.pharmacies});

  PlacesRepository get _repository => ref.read(placesRepositoryProvider);

  /// Numbers the loads: only the LAST answer is kept (the map moves faster than the server).
  int _loads = 0;

  /// The map stopped moving on [area]: its places (the same area again asks nothing).
  Future<void> showArea(MapArea area) async {
    if (area == state.area && state.failure == null) return;
    state = state.copyWith(area: area);
    await _load();
  }

  /// Turns a filter on or off; the last one stays on (a map of nothing helps no one).
  Future<void> toggle(PlaceFilter filter) async {
    final filters = {...state.filters};
    if (filters.contains(filter)) {
      if (filters.length == 1) return;
      filters.remove(filter);
    } else {
      filters.add(filter);
    }
    _setFilters(filters);
    await _load();
  }

  /// Only [filter] (e.g. "Find a clinic near me" opens the map on clinics).
  Future<void> showOnly(PlaceFilter filter) async {
    if (state.filters.length == 1 && state.filters.contains(filter)) return;
    _setFilters({filter});
    await _load();
  }

  /// A tapped place of a kind now hidden is closed too (found in the 5.3 real run: a pharmacy's
  /// card stayed open on the clinics map).
  void _setFilters(Set<PlaceFilter> filters) {
    final selected = state.selected;
    state = state.copyWith(
      filters: filters,
      clearSelected: selected != null && !placeMatches(selected, filters),
    );
  }

  Future<void> retry() => _load();

  Future<void> _load() async {
    final area = state.area;
    if (area == null || !ref.mounted) return; // the map has not drawn yet
    final load = ++_loads;
    final filters = state.filters;
    state = state.copyWith(loading: true, clearFailure: true);
    try {
      final answer = await _repository.inArea(area, filters);
      if (!ref.mounted || load != _loads) return;
      state = state.copyWith(
        places: answer.places,
        truncated: answer.truncated,
        attribution: answer.attribution,
        loading: false,
      );
    } on ApiException catch (failure) {
      if (!ref.mounted || load != _loads) return;
      state = state.copyWith(loading: false, failure: failure);
    }
  }

  /// The phone's precise position (Android asks the first time), kept on the phone; null with
  /// [MapState.locationProblem] set when it cannot be known.
  Future<Position?> locate() async {
    if (state.locating) return null;
    state = state.copyWith(locating: true, clearLocationProblem: true);
    try {
      final position = await ref
          .read(deviceLocationProvider)
          .current(precise: true);
      if (!ref.mounted) return null;
      state = state.copyWith(me: position, locating: false);
      return position;
    } on LocationUnavailable catch (error) {
      if (!ref.mounted) return null;
      state = state.copyWith(locating: false, locationProblem: error.problem);
      return null;
    }
  }

  void dismissLocationProblem() =>
      state = state.copyWith(clearLocationProblem: true);

  /// Shows [place]'s card (a search result is added to the markers if it is not there yet).
  void select(PlaceMarker place) {
    final known = state.places.any((p) => p.id == place.id);
    state = state.copyWith(
      selected: place,
      places: known ? null : [...state.places, place],
    );
  }

  void clearSelection() => state = state.copyWith(clearSelected: true);
}

final mapProvider = NotifierProvider.autoDispose<PlacesMapController, MapState>(
  PlacesMapController.new,
);

// ---------------------------------------------------------------- search a place (screen 35)

class PlaceSearchState {
  const PlaceSearchState({
    this.query = '',
    this.results = const [],
    this.loading = false,
    this.failure,
  });

  final String query;
  final List<FoundPlace> results;
  final bool loading;
  final ApiException? failure;

  /// The server needs 2 letters (spaces do not count).
  bool get longEnough =>
      query.replaceAll(' ', '').length >= PlaceSearchController.minLetters;
}

class PlaceSearchController extends Notifier<PlaceSearchState> {
  static const minLetters = 2;

  /// The search starts when the user stops typing this long (one request, not one per letter).
  static const wait = Duration(milliseconds: 350);

  Timer? _timer;
  int _searches = 0;

  @override
  PlaceSearchState build() {
    ref.onDispose(() => _timer?.cancel());
    return const PlaceSearchState();
  }

  /// The text in the search box changed.
  void typed(
    String text, {
    required Set<PlaceFilter> filters,
    Position? centre,
  }) {
    _timer?.cancel();
    final query = text.trim();
    _searches += 1; // an answer for older text is thrown away
    final next = PlaceSearchState(query: query);
    if (!next.longEnough) {
      state = next;
      return;
    }
    state = PlaceSearchState(
      query: query,
      results: state.results,
      loading: true,
    );
    final search = _searches;
    _timer = Timer(wait, () => _search(search, query, filters, centre));
  }

  Future<void> _search(
    int search,
    String query,
    Set<PlaceFilter> filters,
    Position? centre,
  ) async {
    try {
      final results = await ref
          .read(placesRepositoryProvider)
          .search(query, filters: filters, centre: centre);
      if (!ref.mounted || search != _searches) return;
      state = PlaceSearchState(query: query, results: results);
    } on ApiException catch (failure) {
      if (!ref.mounted || search != _searches) return;
      state = PlaceSearchState(query: query, failure: failure);
    }
  }

  void clear() {
    _timer?.cancel();
    _searches += 1;
    state = const PlaceSearchState();
  }
}

final placeSearchProvider =
    NotifierProvider.autoDispose<PlaceSearchController, PlaceSearchState>(
      PlaceSearchController.new,
    );

// ---------------------------------------------------------------- closest first (screen 37)

/// What a nearby list shows: [filters] around [centre], or around the phone when null
/// ("Pharmacies near you"; the map's "Show as list" passes the map's centre).
class NearbyArgs {
  const NearbyArgs({required this.filters, this.centre, this.product});

  final Set<PlaceFilter> filters;
  final Position? centre;

  /// The product name when opened from its "Find pharmacies nearby" (screen 37's note); it does
  /// not change which places are asked, so it is not part of the equality.
  final String? product;

  @override
  bool operator ==(Object other) =>
      other is NearbyArgs &&
      placeType(other.filters) == placeType(filters) &&
      other.centre == centre;

  @override
  int get hashCode => Object.hash(placeType(filters), centre);
}

class NearbyState {
  const NearbyState({
    this.loading = false,
    this.places = const [],
    this.attribution = osmCredit,
    this.radiusKm,
    this.failure,
    this.locationProblem,
  });

  final bool loading;

  /// Closest first.
  final List<NearbyPlace> places;
  final String attribution;

  /// How far the list looked (10 km, or 50 km when nothing was closer); null before an answer.
  final double? radiusKm;
  final ApiException? failure;
  final LocationProblem? locationProblem;
}

class NearbyController extends Notifier<NearbyState> {
  NearbyController(this.args);

  final NearbyArgs args;

  /// First this far; nothing there = the server's largest distance.
  static const firstRadiusKm = 10.0;
  static const widestRadiusKm = 50.0;

  @override
  NearbyState build() {
    Future.microtask(load);
    return const NearbyState(loading: true);
  }

  int _loads = 0;

  Future<void> load() async {
    if (!ref.mounted) return;
    final load = ++_loads;
    state = const NearbyState(loading: true);
    var centre = args.centre;
    if (centre == null) {
      try {
        centre = await ref.read(deviceLocationProvider).current(precise: true);
      } on LocationUnavailable catch (error) {
        if (!ref.mounted || load != _loads) return;
        state = NearbyState(locationProblem: error.problem);
        return;
      }
    }
    final repository = ref.read(placesRepositoryProvider);
    try {
      var radius = firstRadiusKm;
      var answer = await repository.nearby(
        latitude: centre.latitude,
        longitude: centre.longitude,
        filters: args.filters,
        radiusKm: radius,
      );
      if (answer.places.isEmpty) {
        radius = widestRadiusKm;
        answer = await repository.nearby(
          latitude: centre.latitude,
          longitude: centre.longitude,
          filters: args.filters,
          radiusKm: radius,
        );
      }
      if (!ref.mounted || load != _loads) return;
      state = NearbyState(
        // the server only got the rounded centre: measured again from the real one, closest first
        places: closestFirst(answer.places, centre),
        attribution: answer.attribution,
        radiusKm: radius,
      );
    } on ApiException catch (failure) {
      if (!ref.mounted || load != _loads) return;
      state = NearbyState(failure: failure);
    }
  }

  Future<void> openSettings(LocationProblem problem) =>
      ref.read(deviceLocationProvider).openSettings(problem);
}

/// [places] with their distance from [centre] (measured on the phone, in a straight line), the
/// closest first.
List<NearbyPlace> closestFirst(List<NearbyPlace> places, Position centre) => [
  for (final place in places)
    NearbyPlace(
      id: place.id,
      name: place.name,
      category: place.category,
      latitude: place.latitude,
      longitude: place.longitude,
      distanceKm: distanceKmBetween(
        centre.latitude,
        centre.longitude,
        place.latitude,
        place.longitude,
      ),
      openingHours: place.openingHours,
    ),
]..sort((a, b) => a.distanceKm.compareTo(b.distanceKm));

final nearbyProvider = NotifierProvider.autoDispose
    .family<NearbyController, NearbyState, NearbyArgs>(NearbyController.new);

// ---------------------------------------------------------------- place details (screen 36)

/// Everything known about a place. No automatic retry: a closed place (404) would be asked for
/// again and again; the screen has "Try again" (`ref.invalidate`).
final placeDetailProvider = FutureProvider.autoDispose.family<PlaceDetail, int>(
  (ref, id) => ref.read(placesRepositoryProvider).detail(id),
  retry: (_, _) => null,
);
