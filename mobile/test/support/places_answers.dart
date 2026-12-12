/// The server's place answers (GET /places, /places/nearby, /places/{id}) as the tests use them.
library;

const osm = '© OpenStreetMap contributors';

Map<String, Object?> markerJson({
  int id = 1,
  String name = 'Pharmacie Mazen',
  String category = 'pharmacy',
  double latitude = 33.8951,
  double longitude = 35.4842,
}) => {
  'id': id,
  'name': name,
  'category': category,
  'latitude': latitude,
  'longitude': longitude,
};

Map<String, Object?> areaJson({
  List<Map<String, Object?>>? places,
  bool truncated = false,
}) => {
  'attribution': osm,
  'truncated': truncated,
  'places':
      places ??
      [
        markerJson(),
        markerJson(
          id: 2,
          name: 'Clemenceau Medical Center',
          category: 'hospital',
          latitude: 33.8967,
          longitude: 35.4889,
        ),
      ],
};

Map<String, Object?> nearbyJson([List<Map<String, Object?>>? places]) => {
  'attribution': osm,
  'places':
      places ??
      [
        {
          ...markerJson(),
          'distance_km': 0.42,
          'opening_hours': 'Mo-Sa 08:00-22:00; Su off',
        },
        {
          ...markerJson(id: 3, name: 'Pharmacie Hamra', latitude: 33.8990),
          'distance_km': 1.27,
          'opening_hours': null,
        },
      ],
};

Map<String, Object?> detailJson({
  int id = 1,
  String name = 'Pharmacie Mazen',
  String category = 'pharmacy',
  String? address = 'Hamra Street, Beirut',
  String? phone = '+961 1 345 678',
  String? website = 'www.example-pharmacy.com',
  String? openingHours = 'Mo-Sa 08:00-22:00; Su off',
}) => {
  'id': id,
  'name': name,
  'category': category,
  'address': address,
  'phone_number': phone,
  'website': website,
  'opening_hours': openingHours,
  'latitude': 33.8951,
  'longitude': 35.4842,
  'osm_url': 'https://www.openstreetmap.org/node/123',
  'last_synced_at': '2026-12-06T04:00:00Z',
  'attribution': osm,
};
