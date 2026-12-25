import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/device/device_location.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/providers.dart';
import 'place_text.dart';

/// Clinics and pharmacies (screens 35-37, deck v2): REAL OpenStreetMap places imported for
/// Lebanon by the server. Every answer carries the OpenStreetMap credit (ODbL licence), which the
/// app shows next to the map and the lists.

/// The map's two filters (the student's choice: no dermatologist filter, none is tagged).
enum PlaceFilter {
  /// clinics, doctors and hospitals
  clinics,
  pharmacies;

  String get label => switch (this) {
    clinics => 'Clinics',
    pharmacies => 'Pharmacies',
  };
}

/// The server's `type` for a set of filters (both or none = every place).
String placeType(Set<PlaceFilter> filters) => filters.length == 1
    ? filters
          .single
          .name // 'clinics' or 'pharmacies'
    : 'all';

/// "Pharmacy", "Hospital"... (an unknown category is written as it comes, never hidden).
String categoryLabel(String category) => switch (category) {
  'pharmacy' => 'Pharmacy',
  'hospital' => 'Hospital',
  'clinic' => 'Clinic',
  'doctor' => 'Doctor',
  '' => 'Place',
  _ => category[0].toUpperCase() + category.substring(1),
};

/// A place as a marker on the map.
class PlaceMarker {
  const PlaceMarker({
    required this.id,
    required this.name,
    required this.category,
    required this.latitude,
    required this.longitude,
  });

  factory PlaceMarker.fromJson(Json json) => PlaceMarker(
    id: json['id'] as int,
    name: json['name'] as String,
    category: json['category'] as String,
    latitude: (json['latitude'] as num).toDouble(),
    longitude: (json['longitude'] as num).toDouble(),
  );

  final int id;
  final String name;
  final String category;
  final double latitude;
  final double longitude;

  bool get isPharmacy => category == 'pharmacy';
}

/// The visible part of the map, in degrees.
class MapArea {
  const MapArea({
    required this.south,
    required this.west,
    required this.north,
    required this.east,
  });

  final double south;
  final double west;
  final double north;
  final double east;

  /// "south,west,north,east" with 4 decimals (about 11 m): small moves of the map ask the same.
  String get bbox => [
    south,
    west,
    north,
    east,
  ].map((degrees) => degrees.toStringAsFixed(4)).join(',');

  bool contains(MapArea other) =>
      south <= other.south &&
      west <= other.west &&
      north >= other.north &&
      east >= other.east;

  @override
  bool operator ==(Object other) => other is MapArea && other.bbox == bbox;

  @override
  int get hashCode => bbox.hashCode;
}

class PlacesInArea {
  const PlacesInArea({
    required this.places,
    required this.truncated,
    required this.attribution,
  });

  factory PlacesInArea.fromJson(Json json) => PlacesInArea(
    places: [
      for (final place in json['places'] as List)
        PlaceMarker.fromJson(place as Json),
    ],
    truncated: json['truncated'] as bool,
    attribution: json['attribution'] as String,
  );

  final List<PlaceMarker> places;

  /// More places in this area than the server sends (500): the app asks the user to zoom in.
  final bool truncated;
  final String attribution;
}

class NearbyPlace extends PlaceMarker {
  const NearbyPlace({
    required super.id,
    required super.name,
    required super.category,
    required super.latitude,
    required super.longitude,
    required this.distanceKm,
    this.openingHours,
  });

  factory NearbyPlace.fromJson(Json json) {
    final marker = PlaceMarker.fromJson(json);
    return NearbyPlace(
      id: marker.id,
      name: marker.name,
      category: marker.category,
      latitude: marker.latitude,
      longitude: marker.longitude,
      distanceKm: (json['distance_km'] as num).toDouble(),
      openingHours: switch ((json['opening_hours'] as String?)?.trim()) {
        final String hours when hours.isNotEmpty => hours,
        _ => null,
      },
    );
  }

  /// In a straight line (the server measures it; the road is longer).
  final double distanceKm;

  /// OpenStreetMap's opening_hours text (null = not listed), for "Open until 23:00".
  final String? openingHours;
}

class NearbyPlaces {
  const NearbyPlaces({required this.places, required this.attribution});

  factory NearbyPlaces.fromJson(Json json) => NearbyPlaces(
    places: [
      for (final place in json['places'] as List)
        NearbyPlace.fromJson(place as Json),
    ],
    attribution: json['attribution'] as String,
  );

  /// Closest first.
  final List<NearbyPlace> places;
  final String attribution;
}

/// A search result: a marker and, when the map centre was sent, its distance from there.
class FoundPlace extends PlaceMarker {
  const FoundPlace({
    required super.id,
    required super.name,
    required super.category,
    required super.latitude,
    required super.longitude,
    this.distanceKm,
  });

  factory FoundPlace.fromJson(Json json) {
    final marker = PlaceMarker.fromJson(json);
    return FoundPlace(
      id: marker.id,
      name: marker.name,
      category: marker.category,
      latitude: marker.latitude,
      longitude: marker.longitude,
      distanceKm: (json['distance_km'] as num?)?.toDouble(),
    );
  }

  final double? distanceKm;
}

class PlaceDetail {
  const PlaceDetail({
    required this.id,
    required this.name,
    required this.category,
    required this.latitude,
    required this.longitude,
    required this.attribution,
    this.address,
    this.phone,
    this.website,
    this.openingHours,
    this.osmUrl,
  });

  factory PlaceDetail.fromJson(Json json) => PlaceDetail(
    id: json['id'] as int,
    name: json['name'] as String,
    category: json['category'] as String,
    latitude: (json['latitude'] as num).toDouble(),
    longitude: (json['longitude'] as num).toDouble(),
    attribution: json['attribution'] as String,
    address: _text(json['address']),
    phone: _text(json['phone_number']),
    website: _text(json['website']),
    openingHours: _text(json['opening_hours']),
    osmUrl: _text(json['osm_url']),
  );

  final int id;
  final String name;
  final String category;
  final double latitude;
  final double longitude;
  final String attribution;
  final String? address;

  /// As written in OpenStreetMap; can hold several numbers (see [phoneNumbers]).
  final String? phone;
  final String? website;

  /// OpenStreetMap's format, e.g. "Mo-Sa 08:00-22:00" (see `openingHoursLines`).
  final String? openingHours;

  /// The place on openstreetmap.org, where anyone can check or correct it.
  final String? osmUrl;

  /// Each number separately ("+961 1 234 567; 01 765 432" = two).
  List<String> get phoneNumbers => phoneNumbersIn(phone);

  static String? _text(Object? value) {
    final text = (value as String?)?.trim() ?? '';
    return text.isEmpty ? null : text;
  }
}

class PlacesRepository {
  const PlacesRepository(this._api);

  final ApiClient _api;

  /// Markers inside [area] for [filters] (at most 500, then `truncated`).
  Future<PlacesInArea> inArea(MapArea area, Set<PlaceFilter> filters) async =>
      _parse(
        '/places',
        await _api.getMap(
          '/places',
          query: {'bbox': area.bbox, 'type': placeType(filters)},
        ),
        PlacesInArea.fromJson,
      );

  /// The closest places to a point, within [radiusKm] (the server allows up to 50).
  Future<NearbyPlaces> nearby({
    required double latitude,
    required double longitude,
    required Set<PlaceFilter> filters,
    double radiusKm = 10,
    int limit = 20,
  }) async => _parse(
    '/places/nearby',
    await _api.getMap(
      '/places/nearby',
      query: {
        // the precise position never leaves the phone (privacy notice: about 1 km)
        'lat': roundedForServer(latitude).toStringAsFixed(2),
        'lon': roundedForServer(longitude).toStringAsFixed(2),
        'type': placeType(filters),
        'radius_km': radiusKm,
        'limit': limit,
      },
    ),
    NearbyPlaces.fromJson,
  );

  /// Places whose name contains every word of [query] (2 letters at least), closest to
  /// [centre] first.
  Future<List<FoundPlace>> search(
    String query, {
    required Set<PlaceFilter> filters,
    ({double latitude, double longitude})? centre,
  }) async => _parse(
    '/places/search',
    await _api.getMap(
      '/places/search',
      query: {
        'q': query,
        'type': placeType(filters),
        'lat': centre == null
            ? null
            : roundedForServer(centre.latitude).toStringAsFixed(2),
        'lon': centre == null
            ? null
            : roundedForServer(centre.longitude).toStringAsFixed(2),
      },
    ),
    (json) => [
      for (final place in json['places'] as List)
        FoundPlace.fromJson(place as Json),
    ],
  );

  /// Everything known about a place; 404 `place_not_found` when it closed or disappeared.
  Future<PlaceDetail> detail(int id) async => _parse(
    '/places/$id',
    await _api.getMap('/places/$id'),
    PlaceDetail.fromJson,
  );

  /// A 200 answer that is not what the server promises: one clear error, never a crash.
  static T _parse<T>(String path, Json json, T Function(Json) read) {
    try {
      return read(json);
    } on TypeError {
      throw _unexpected(path);
    } on FormatException {
      throw _unexpected(path);
    }
  }

  static ApiException _unexpected(String path) => ApiException(
    code: ApiException.unexpectedResponse,
    message: 'Something went wrong. Please try again.',
    details: {'path': path},
  );
}

final placesRepositoryProvider = Provider<PlacesRepository>(
  (ref) => PlacesRepository(ref.watch(apiClientProvider)),
);
