import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/core/auth/session_manager.dart';
import 'package:skincare/core/device/device_location.dart';
import 'package:skincare/core/network/api_exception.dart';
import 'package:skincare/features/map/controllers/map_controllers.dart';
import 'package:skincare/features/map/data/place_text.dart';
import 'package:skincare/features/map/data/places_repository.dart';

import '../../support/fake_backend.dart';
import '../../support/fake_device.dart';
import '../../support/places_answers.dart';
import '../auth/auth_test_support.dart';
import '../routine/routine_test.dart' show settle;

const beirut = MapArea(south: 33.88, west: 35.47, north: 33.91, east: 35.52);
const jounieh = MapArea(south: 33.97, west: 35.60, north: 34.0, east: 35.65);

/// A signed-in user; [location] is the phone's position (or a problem).
Future<(AuthHarness, FakeLocation)> signedIn() async {
  final location = FakeLocation();
  final h = AuthHarness(
    overrides: [deviceLocationProvider.overrideWithValue(location)],
  );
  await h.session.signIn(
    const TokenPair(accessToken: 'a', refreshToken: 'r', expiresIn: 900),
  );
  return (h, location);
}

List<Map<String, dynamic>> queries(AuthHarness h, String route) => [
  for (final r in h.backend.seen)
    if ('${r.method} ${r.path}' == route) r.query,
];

void main() {
  group('reading places', () {
    test('markers of an area, with the server type of the filters', () async {
      final (h, _) = await signedIn();
      h.backend.on('GET /places', FakeAnswer(200, areaJson(truncated: true)));
      final repository = h.read(placesRepositoryProvider);

      final area = await repository.inArea(beirut, {PlaceFilter.pharmacies});
      expect(queries(h, 'GET /places').single, {
        'bbox': '33.8800,35.4700,33.9100,35.5200',
        'type': 'pharmacies',
      });
      expect(area.truncated, isTrue);
      expect(area.attribution, osm);
      expect(area.places.map((p) => p.name), [
        'Pharmacie Mazen',
        'Clemenceau Medical Center',
      ]);
      expect(area.places.first.isPharmacy, isTrue);
      expect(area.places.last.isPharmacy, isFalse);

      await repository.inArea(beirut, {
        PlaceFilter.clinics,
        PlaceFilter.pharmacies,
      });
      await repository.inArea(beirut, {PlaceFilter.clinics});
      expect(queries(h, 'GET /places').map((q) => q['type']), [
        'pharmacies',
        'all',
        'clinics',
      ]);
    });

    test('details: several phone numbers, empty texts as nothing', () async {
      final (h, _) = await signedIn();
      h.backend.on(
        'GET /places/1',
        FakeAnswer(
          200,
          detailJson(phone: '+961 1 345 678; 01 765 432 / ext', website: ' '),
        ),
      );
      final place = await h.read(placesRepositoryProvider).detail(1);
      expect(place.phoneNumbers, ['+961 1 345 678', '01 765 432']);
      expect(place.website, isNull);
      expect(place.address, 'Hamra Street, Beirut');
      expect(place.osmUrl, 'https://www.openstreetmap.org/node/123');
    });

    test('a wrong-shaped answer is one clear error, never a crash', () async {
      final (h, _) = await signedIn();
      h.backend.on('GET /places/1', const FakeAnswer(200, {'id': 'one'}));
      await expectLater(
        h.read(placesRepositoryProvider).detail(1),
        throwsA(
          isA<ApiException>().having(
            (e) => e.code,
            'code',
            ApiException.unexpectedResponse,
          ),
        ),
      );
    });

    test('labels', () {
      expect(categoryLabel('pharmacy'), 'Pharmacy');
      expect(categoryLabel('doctor'), 'Doctor');
      expect(categoryLabel('dentist'), 'Dentist', reason: 'unknown: shown');
      expect(placeType({}), 'all');
    });
  });

  group('the map (screen 35)', () {
    test('an area is read once; a new area or a filter reads again', () async {
      final (h, _) = await signedIn();
      h.backend.on('GET /places', FakeAnswer(200, areaJson()));
      final map = h.read(mapProvider.notifier);
      MapState state() => h.container.read(mapProvider);

      expect(state().filters, {PlaceFilter.clinics, PlaceFilter.pharmacies});
      await map.showArea(beirut);
      expect(state().visible, hasLength(2));
      expect(state().attribution, osm);
      await map.showArea(beirut); // the map settled on the same place
      expect(h.backend.count('GET /places'), 1);

      await map.showArea(jounieh);
      expect(h.backend.count('GET /places'), 2);

      // a filter off: its markers go at once, then the server is asked
      final toggled = map.toggle(PlaceFilter.clinics);
      expect(state().visible.map((p) => p.name), ['Pharmacie Mazen']);
      await toggled;
      expect(queries(h, 'GET /places').last['type'], 'pharmacies');

      // the last filter stays on
      await map.toggle(PlaceFilter.pharmacies);
      expect(state().filters, {PlaceFilter.pharmacies});
      expect(h.backend.count('GET /places'), 3);

      await map.showOnly(PlaceFilter.clinics);
      expect(state().filters, {PlaceFilter.clinics});
      expect(queries(h, 'GET /places').last['type'], 'clinics');
    });

    test('only the LAST area counts when answers arrive late', () async {
      final (h, _) = await signedIn();
      h.backend
        ..on(
          'GET /places',
          FakeAnswer(
            200,
            areaJson(places: [markerJson(name: 'Old area')]),
            const {},
            const Duration(milliseconds: 80),
          ),
        )
        ..on(
          'GET /places',
          FakeAnswer(200, areaJson(places: [markerJson(name: 'New area')])),
        );
      final map = h.read(mapProvider.notifier);
      unawaited(map.showArea(beirut));
      await map.showArea(jounieh);
      await settle(() => h.backend.count('GET /places') == 2);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(h.container.read(mapProvider).places.single.name, 'New area');
      expect(h.container.read(mapProvider).loading, isFalse);
    });

    test('no connection: the error, the old markers stay; retry', () async {
      final (h, _) = await signedIn();
      h.backend
        ..on('GET /places', FakeAnswer(200, areaJson()))
        ..on('GET /places', const FakeAnswer.unreachable())
        ..on('GET /places', FakeAnswer(200, areaJson()));
      final map = h.read(mapProvider.notifier);
      await map.showArea(beirut);
      await map.showArea(jounieh);
      final state = h.container.read(mapProvider);
      expect(state.failure!.isConnectionProblem, isTrue);
      expect(state.places, hasLength(2));

      await map.showArea(jounieh); // the same area after a failure asks again
      expect(h.container.read(mapProvider).failure, isNull);
      expect(h.backend.count('GET /places'), 3);
    });

    test('my location, or why it is unknown', () async {
      final (h, location) = await signedIn();
      final map = h.read(mapProvider.notifier);

      expect(await map.locate(), (latitude: 33.8938, longitude: 35.5018));
      expect(h.container.read(mapProvider).me, isNotNull);

      location.next = LocationProblem.denied;
      expect(await map.locate(), isNull);
      expect(
        h.container.read(mapProvider).locationProblem,
        LocationProblem.denied,
      );
      map.dismissLocationProblem();
      expect(h.container.read(mapProvider).locationProblem, isNull);
    });
  });

  group('closest first (screen 37)', () {
    test('around the phone: 10 km first, precise on the phone, rounded to the server', () async {
      final (h, location) = await signedIn();
      h.backend.on('GET /places/nearby', FakeAnswer(200, nearbyJson()));
      const args = NearbyArgs(filters: {PlaceFilter.pharmacies});
      h.read(nearbyProvider(args));
      await settle(() => !h.container.read(nearbyProvider(args)).loading);

      final state = h.container.read(nearbyProvider(args));
      expect(location.asks, 1);
      expect(location.preciseAsks, [true]);
      expect(state.places.map((p) => p.distanceKm), [
        closeTo(0.42, 0.001),
        closeTo(1.27, 0.001),
      ]);
      expect(state.radiusKm, 10);
      // real phone, 2026-12-25: the precise position never leaves the phone (about 1 km)
      expect(queries(h, 'GET /places/nearby').single, {
        'lat': '33.89',
        'lon': '35.50',
        'type': 'pharmacies',
        'radius_km': 10.0,
        'limit': 20,
      });
    });

    test('nothing within 10 km: looks up to 50 km', () async {
      final (h, _) = await signedIn();
      h.backend
        ..on('GET /places/nearby', FakeAnswer(200, nearbyJson(const [])))
        ..on('GET /places/nearby', FakeAnswer(200, nearbyJson()));
      const args = NearbyArgs(filters: {PlaceFilter.clinics});
      h.read(nearbyProvider(args));
      await settle(() => !h.container.read(nearbyProvider(args)).loading);
      expect(h.container.read(nearbyProvider(args)).radiusKm, 50);
      expect(queries(h, 'GET /places/nearby').map((q) => q['radius_km']), [
        10.0,
        50.0,
      ]);
    });

    test('around the map centre: the phone is not asked', () async {
      final (h, location) = await signedIn();
      h.backend.on('GET /places/nearby', FakeAnswer(200, nearbyJson()));
      const args = NearbyArgs(
        filters: {PlaceFilter.clinics, PlaceFilter.pharmacies},
        centre: (latitude: 34.0, longitude: 35.6),
      );
      h.read(nearbyProvider(args));
      await settle(() => !h.container.read(nearbyProvider(args)).loading);
      expect(location.asks, 0);
      expect(queries(h, 'GET /places/nearby').single['type'], 'all');
      expect(queries(h, 'GET /places/nearby').single['lat'], '34.00');
    });

    test('measured again on the phone: the closest first, whatever the server said', () {
      // the server measured from the rounded centre: up to ~700 m off
      const centre = (latitude: 33.8938, longitude: 35.5018);
      NearbyPlace at(int id, double northKm, double serverKm) => NearbyPlace(
        id: id,
        name: 'P$id',
        category: 'pharmacy',
        latitude: 33.8938 + northKm / kmPerDegree,
        longitude: 35.5018,
        distanceKm: serverKm,
      );
      final sorted = closestFirst([at(1, 0.9, 0.3), at(2, 0.2, 0.8)], centre);
      expect(sorted.map((p) => p.id), [2, 1]);
      expect(sorted.first.distanceKm, closeTo(0.2, 0.001));
    });

    test('the map asks for the precise position', () async {
      final (h, location) = await signedIn();
      await h.read(mapProvider.notifier).locate();
      expect(location.preciseAsks, [true]);
    });

    test('location off: why, the right settings page, then again', () async {
      final (h, location) = await signedIn();
      location.next = LocationProblem.serviceOff;
      h.backend.on('GET /places/nearby', FakeAnswer(200, nearbyJson()));
      const args = NearbyArgs(filters: {PlaceFilter.pharmacies});
      final nearby = h.read(nearbyProvider(args).notifier);
      await settle(
        () => h.container.read(nearbyProvider(args)).locationProblem != null,
      );
      expect(h.backend.count('GET /places/nearby'), 0);
      await nearby.openSettings(LocationProblem.serviceOff);
      expect(location.settingsOpened, [LocationProblem.serviceOff]);

      location.next = (latitude: 33.89, longitude: 35.5);
      await nearby.load();
      expect(h.container.read(nearbyProvider(args)).places, hasLength(2));
    });

    test('no connection: the error to show', () async {
      final (h, _) = await signedIn();
      h.backend.on('GET /places/nearby', const FakeAnswer.unreachable());
      const args = NearbyArgs(filters: {PlaceFilter.pharmacies});
      h.read(nearbyProvider(args));
      await settle(() => !h.container.read(nearbyProvider(args)).loading);
      expect(
        h.container.read(nearbyProvider(args)).failure!.isConnectionProblem,
        isTrue,
      );
    });
  });

  group('place details (screen 36)', () {
    test('a closed place: 404 place_not_found, asked once only', () async {
      final (h, _) = await signedIn();
      h.backend.on(
        'GET /places/9',
        FakeAnswer(
          404,
          errorBody(
            'place_not_found',
            'This place does not exist or has closed.',
          ),
        ),
      );
      final sub = h.container.listen(placeDetailProvider(9), (_, _) {});
      await settle(
        () => h.container.read(placeDetailProvider(9)).error != null,
      );
      final error = h.container.read(placeDetailProvider(9)).error;
      expect((error! as ApiException).code, 'place_not_found');
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(h.backend.count('GET /places/9'), 1, reason: 'no automatic retry');
      sub.close();
    });
  });

  group('texts and links', () {
    test('distances', () {
      expect(distanceText(0.004), '10 m');
      expect(distanceText(0.42), '420 m');
      expect(distanceText(0.996), '1000 m');
      expect(distanceText(1.27), '1.3 km');
      expect(distanceText(23.6), '24 km');
    });

    test('opening hours in plain English', () {
      expect(openingHoursLines('Mo-Sa 08:00-22:00; Su off'), [
        'Mon–Sat: 08:00–22:00',
        'Sun: closed',
      ]);
      expect(openingHoursLines('24/7'), ['Open 24 hours']);
      expect(
        openingHoursLines('Mo-Fr 08:00-13:00,15:00-19:00; Sa,Su 09:00-12:00'),
        ['Mon–Fri: 08:00–13:00, 15:00–19:00', 'Sat, Sun: 09:00–12:00'],
      );
      expect(openingHoursLines('Mo-Su 00:00-24:00; PH off'), [
        'Mon–Sun: open 24 hours',
        'Public holidays: closed',
      ]);
      // not understood: shown as written, never guessed
      expect(openingHoursLines('sunrise-sunset'), ['sunrise-sunset']);
      expect(openingHoursLines(' ; '), isEmpty);
    });

    test('call, directions and website links', () {
      expect(callUri('+961 1 345-678').toString(), 'tel:+9611345678');
      expect(
        directionsUri(33.8951, 35.4842).toString(),
        'https://www.google.com/maps/dir/?api=1&destination=33.895100%2C35.484200',
      );
      expect(
        websiteUri('www.example.com/shop')!.toString(),
        'https://www.example.com/shop',
      );
      expect(websiteUri('http://example.com')!.scheme, 'http');
      expect(websiteUri('not a website'), isNull);
      expect(websiteUri('javascript:alert(1)'), isNull);
      expect(websiteText(Uri.parse('https://www.example.com/')), 'example.com');
    });
  });
}
