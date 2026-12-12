import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:skincare/core/device/device_location.dart';
import 'package:skincare/core/device/link_opener.dart';
import 'package:skincare/core/map_request.dart';
import 'package:skincare/core/providers.dart';
import 'package:skincare/core/router/routes.dart';
import 'package:skincare/features/map/data/map_tiles.dart';
import 'package:skincare/features/map/screens/map_screen.dart';
import 'package:skincare/features/map/screens/map_widgets.dart';
import 'package:skincare/features/map/screens/nearby_screen.dart';
import 'package:skincare/features/map/screens/place_sheet.dart';

import '../../support/fake_backend.dart';
import '../../support/fake_device.dart';
import '../../support/fake_map.dart';
import '../../support/places_answers.dart';
import '../../support/today_answers.dart';
import '../routine/routine_screens_test.dart' show openToday, tap;

/// The dialer / browser: remembers what was opened; [works] = false when no app can open it.
class FakeLinks implements LinkOpener {
  final List<Uri> opened = [];
  bool works = true;

  @override
  Future<bool> open(Uri uri) async {
    opened.add(uri);
    return works;
  }
}

/// Places a few hundred metres from the map's start (Beirut), so they are on screen even on a
/// small phone.
Map<String, Object?> nearStart({bool truncated = false}) => areaJson(
  truncated: truncated,
  places: [
    markerJson(latitude: 33.8945, longitude: 35.5005),
    markerJson(
      id: 2,
      name: 'Clemenceau Medical Center',
      category: 'hospital',
      latitude: 33.8930,
      longitude: 35.5030,
    ),
  ],
);

class MapApp {
  MapApp(this.backend, this.links, this.location);

  final FakeBackend backend;
  final FakeLinks links;
  final FakeLocation location;

  List<Map<String, dynamic>> asked(String route) => [
    for (final r in backend.seen)
      if ('${r.method} ${r.path}' == route) r.query,
  ];
}

/// The app on Friday 11 December 2026, 10:00; [tab] opens the Map tab (and lets it settle).
Future<MapApp> openApp(
  WidgetTester tester, {
  Map<String, Object?>? area,
  FakeAnswer? areaAnswer,
  bool tab = true,
  bool hasRoutine = true,
}) async {
  final links = FakeLinks();
  final location = FakeLocation()
    ..next = (latitude: 33.8960, longitude: 35.4990);
  final backend = await openToday(
    tester,
    routine: hasRoutine ? todayJson() : null,
    overrides: [
      clockProvider.overrideWithValue(() => DateTime(2026, 12, 11, 10)),
      mapTilesProvider.overrideWithValue(BlankTiles()),
      linkOpenerProvider.overrideWithValue(links),
      deviceLocationProvider.overrideWithValue(location),
    ],
    before: (backend) => backend
      ..on('GET /places', areaAnswer ?? FakeAnswer(200, area ?? nearStart()))
      ..on('GET /places/1', FakeAnswer(200, detailJson()))
      ..on(
        'GET /places/2',
        FakeAnswer(
          200,
          detailJson(
            id: 2,
            name: 'Clemenceau Medical Center',
            category: 'hospital',
            openingHours: '24/7',
          ),
        ),
      )
      ..on('GET /places/nearby', FakeAnswer(200, nearbyJson())),
  );
  if (tab) await openMapTab(tester);
  return MapApp(backend, links, location);
}

Future<void> openMapTab(WidgetTester tester) async {
  await tester.tap(find.text('Map').last);
  await settleMap(tester);
}

/// The map asks for its places once it has stopped moving.
Future<void> settleMap(WidgetTester tester) async {
  await tester.pumpAndSettle();
  await tester.pump(MapScreen.settle + const Duration(milliseconds: 50));
  await tester.pumpAndSettle();
}

Finder key(String name) => find.byKey(ValueKey(name));

bool chipOn(WidgetTester tester, String name) =>
    tester.widget<FilterChip>(key('filter-$name')).selected;

Future<void> tapPin(WidgetTester tester, int id) async {
  await tester.tap(
    find.descendant(of: key('pin-$id'), matching: find.byType(PlacePin)),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('35 map', () {
    testWidgets('asks for the places of what is on screen, both kinds', (
      tester,
    ) async {
      final app = await openApp(tester);

      expect(find.byType(MapScreen), findsOneWidget);
      final query = app.asked('GET /places').single;
      expect(query['type'], 'all');
      final bbox = (query['bbox'] as String).split(',').map(double.parse);
      final [south, west, north, east] = bbox.toList();
      expect(south < 33.8938 && 33.8938 < north, isTrue);
      expect(west < 35.5018 && 35.5018 < east, isTrue);
      expect(key('pin-1'), findsOneWidget);
      expect(key('pin-2'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Pharmacie Mazen, Pharmacy'),
        findsOneWidget,
      );
      expect(find.text('Search a place'), findsOneWidget);
      expect(chipOn(tester, 'clinics') && chipOn(tester, 'pharmacies'), isTrue);
      expect(find.textContaining('OpenStreetMap'), findsOneWidget);
    });

    testWidgets('filters: asked again with the kind; the last one stays on', (
      tester,
    ) async {
      final app = await openApp(tester);
      await tapPin(tester, 2); // the hospital's card is open

      await tester.tap(key('filter-clinics'));
      await tester.pumpAndSettle();
      expect(chipOn(tester, 'clinics'), isFalse);
      expect(key('place-card'), findsNothing, reason: 'its kind is hidden');
      expect(app.asked('GET /places').last['type'], 'pharmacies');
      // the hospital is hidden at once (no waiting for the server)
      expect(key('pin-2'), findsNothing);

      await tester.tap(key('filter-pharmacies'));
      await tester.pumpAndSettle();
      expect(chipOn(tester, 'pharmacies'), isTrue, reason: 'one stays on');
      expect(app.asked('GET /places').map((q) => q['type']), [
        'all',
        'pharmacies',
      ]);
    });

    testWidgets('too many places: "Zoom in"; a failure offers Try again', (
      tester,
    ) async {
      final app = await openApp(
        tester,
        areaAnswer: const FakeAnswer.unreachable(),
      );
      expect(key('map-failure'), findsOneWidget);
      expect(
        find.text('No connection: the places could not be loaded.'),
        findsOneWidget,
      );

      app.backend.answers['GET /places'] = [
        FakeAnswer(200, nearStart(truncated: true)),
      ];
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(key('map-failure'), findsNothing);
      expect(find.text('Zoom in to see every place here.'), findsOneWidget);
      expect(key('pin-1'), findsOneWidget);
    });

    testWidgets('a pin: its card with the open status; the card opens 36', (
      tester,
    ) async {
      final app = await openApp(tester);

      await tapPin(tester, 1);
      expect(key('place-card'), findsOneWidget);
      expect(
        tester.widget<MarkerLayer>(find.byType(MarkerLayer)).markers.last.key,
        const ValueKey('pin-1'),
        reason: 'the tapped pin is drawn above the others',
      );
      expect(
        find.descendant(
          of: key('place-card'),
          matching: find.textContaining('Open until 22:00'),
        ),
        findsOneWidget,
      );

      await tester.tap(key('place-card'));
      await tester.pumpAndSettle();
      expect(find.byType(PlaceSheet), findsOneWidget);
      expect(find.text('Hamra Street, Beirut'), findsOneWidget);
      expect(find.text('+961 1 345 678'), findsOneWidget);
      expect(find.text('Mon–Sat: 08:00–22:00'), findsOneWidget);

      await tester.ensureVisible(key('place-call'));
      await tester.tap(key('place-call'));
      await tester.pumpAndSettle();
      expect(app.links.opened.last, Uri.parse('tel:+9611345678'));

      await tester.ensureVisible(key('place-directions'));
      await tester.tap(key('place-directions'));
      await tester.pumpAndSettle();
      expect(app.links.opened.last.queryParameters, {
        'api': '1',
        'destination': '33.895100,35.484200',
      });

      app.links.works = false;
      await tester.ensureVisible(key('place-website'));
      await tester.tap(key('place-website'));
      await tester.pumpAndSettle();
      expect(app.links.opened.last.host, 'www.example-pharmacy.com');
      expect(key('link-problem'), findsOneWidget);
    });

    testWidgets('tapping the map closes the card, also beside the boxes', (
      tester,
    ) async {
      await openApp(tester);
      Future<void> tapMap(Offset at) async {
        await tester.tapAt(at);
        // the map waits to see whether it is a double tap (zoom)
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();
      }

      // the empty part of the top strip (right of the chips) and of the bottom strip (left of
      // the card) are the map too, not dead zones
      final chips = tester.getRect(key('show-list'));
      Rect card() => tester.getRect(key('place-card'));
      for (final at in [
        const Offset(40, 250),
        Offset(chips.right + 60, chips.center.dy),
        null, // left of the card: known once it is shown
      ]) {
        await tapPin(tester, 2);
        expect(find.textContaining('Open 24 hours'), findsOneWidget);
        await tapMap(at ?? Offset(card().left - 30, card().center.dy));
        expect(key('place-card'), findsNothing, reason: '$at');
      }
    });

    testWidgets('a place that is gone: said plainly, no Try again', (
      tester,
    ) async {
      final app = await openApp(tester);
      app.backend.answers['GET /places/1'] = [
        FakeAnswer(404, errorBody('place_not_found', 'Place not found.')),
      ];
      await tapPin(tester, 1);
      await tester.tap(key('place-card'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'This place is no longer on the map: it may have closed or moved.',
        ),
        findsOneWidget,
      );
      expect(find.text('Try again'), findsNothing);
    });

    testWidgets('my location: the dot, and places asked around it', (
      tester,
    ) async {
      final app = await openApp(tester);
      await tester.tap(find.byTooltip('Show my location'));
      await settleMap(tester);
      expect(app.location.asks, 1);
      expect(find.byType(MyLocationDot), findsOneWidget);
      expect(app.asked('GET /places'), hasLength(2), reason: 'the map moved');

      // the distance from the user appears on the card
      await tapPin(tester, 1);
      expect(
        find.descendant(
          of: key('place-card'),
          matching: find.textContaining(' m'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('location refused for good: settings offered', (tester) async {
      final app = await openApp(tester);
      app.location.next = LocationProblem.deniedForever;
      await tester.tap(find.byTooltip('Show my location'));
      await tester.pumpAndSettle();
      expect(key('location-problem'), findsOneWidget);
      expect(
        find.text(mapLocationMessages[LocationProblem.deniedForever]!),
        findsOneWidget,
      );
      await tester.tap(find.text('Open settings'));
      await tester.pumpAndSettle();
      expect(app.location.settingsOpened, [LocationProblem.deniedForever]);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(key('location-problem'), findsNothing);
    });
  });

  group('search', () {
    testWidgets('waits for the typing to stop; a result opens its card', (
      tester,
    ) async {
      final app = await openApp(tester);
      app.backend.on(
        'GET /places/search',
        FakeAnswer(200, {
          'attribution': osm,
          'places': [
            {
              ...markerJson(
                id: 2,
                name: 'Clemenceau Medical Center',
                category: 'hospital',
                latitude: 33.8930,
                longitude: 35.5030,
              ),
              'distance_km': 0.31,
            },
          ],
        }),
      );

      await tester.enterText(key('place-search'), 'c');
      await tester.pump(const Duration(milliseconds: 500));
      expect(app.asked('GET /places/search'), isEmpty, reason: 'too short');

      await tester.enterText(key('place-search'), 'cle');
      await tester.pump(const Duration(milliseconds: 100));
      await tester.enterText(key('place-search'), 'clem');
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      final query = app.asked('GET /places/search').single;
      expect(query['q'], 'clem');
      expect(query['type'], 'all');
      expect(query['lat'], isNotNull, reason: 'closest to the map first');
      expect(find.textContaining('310 m'), findsOneWidget);

      await tester.tap(key('found-2'));
      await tester.pumpAndSettle();
      expect(key('found-2'), findsNothing, reason: 'results closed');
      expect(key('place-card'), findsOneWidget);
      expect(
        find.descendant(
          of: key('place-card'),
          matching: find.text('Clemenceau Medical Center'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('nothing found is said', (tester) async {
      final app = await openApp(tester);
      app.backend.on(
        'GET /places/search',
        const FakeAnswer(200, {'attribution': osm, 'places': []}),
      );
      await tester.enterText(key('place-search'), 'zzz');
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(find.text('No place found for "zzz".'), findsOneWidget);
    });
  });

  group('37 list', () {
    testWidgets('"Show as list": closest to the map centre, a row opens 36', (
      tester,
    ) async {
      final app = await openApp(tester);
      await tester.tap(key('filter-clinics'));
      await tester.pumpAndSettle();
      await tester.tap(key('show-list'));
      await tester.pumpAndSettle();

      expect(find.byType(NearbyScreen), findsOneWidget);
      expect(find.text('Pharmacies in this area'), findsOneWidget);
      final query = app.asked('GET /places/nearby').single;
      expect(query['type'], 'pharmacies');
      expect(double.parse(query['lat'] as String), closeTo(33.8938, 0.001));
      expect(app.location.asks, 0, reason: 'the map centre, not the GPS');
      // the deck's rows: open status (Friday 10:00), distance on the right
      expect(find.text('Open until 22:00'), findsOneWidget);
      expect(find.text('Hours not listed'), findsOneWidget);
      expect(find.text('420 m'), findsOneWidget);
      expect(
        tester.getCenter(key('distance-1')).dx,
        greaterThan(tester.getCenter(find.text('Open until 22:00')).dx),
      );
      expect(
        find.bySemanticsLabel('Pharmacie Mazen, Open until 22:00, 420 m'),
        findsOneWidget,
      );
      expect(key('product-note'), findsNothing, reason: 'not from a product');

      await tester.tap(key('nearby-3'));
      await tester.pumpAndSettle();
      expect(find.byType(PlaceSheet), findsOneWidget);
    });

    testWidgets('"Find pharmacies nearby" on a product: around the user', (
      tester,
    ) async {
      final app = await openApp(tester, tab: false, hasRoutine: false);
      await tap(tester, 'See my recommendations');
      await tap(tester, 'Build my routine');
      // on the chosen product only (the Top pick, chosen at first)
      expect(find.text('Find pharmacies nearby'), findsOneWidget);
      await tap(tester, 'Gentle Gel'); // the link moves to the product chosen
      expect(find.text('Find pharmacies nearby'), findsOneWidget);
      final button = find.text('Find pharmacies nearby');
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();

      expect(find.text('Pharmacies near you'), findsOneWidget);
      expect(app.location.asks, 1);
      expect(app.asked('GET /places/nearby').single['type'], 'pharmacies');
      expect(find.text('Pharmacie Hamra'), findsOneWidget);
      // screen 37's note names the chosen product
      expect(
        find.descendant(
          of: key('product-note'),
          matching: find.textContaining(
            "is available in pharmacies. Call ahead to check it's in stock.",
          ),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Gentle Gel is available'), findsOneWidget);
    });

    testWidgets('a list of both kinds names each kind', (tester) async {
      final app = await openApp(tester);
      app.backend.answers['GET /places/nearby'] = [
        FakeAnswer(
          200,
          nearbyJson([
            {
              ...markerJson(
                id: 2,
                name: 'Clemenceau Medical Center',
                category: 'hospital',
              ),
              'distance_km': 0.5,
              'opening_hours': '24/7',
            },
          ]),
        ),
      ];
      await tester.tap(key('show-list'));
      await tester.pumpAndSettle();
      expect(find.text('Places in this area'), findsOneWidget);
      expect(find.text('Hospital · Open 24 hours'), findsOneWidget);
    });
  });

  group('"Find a clinic near me"', () {
    testWidgets('opens the map on clinics only, open before or not', (
      tester,
    ) async {
      final app = await openApp(tester, tab: false);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(MaterialApp)),
      );
      container.read(mapRequestProvider.notifier).showOnly('clinics');
      GoRouter.of(tester.element(find.byType(Navigator).first)).go(Routes.map);
      await settleMap(tester);
      expect(chipOn(tester, 'pharmacies'), isFalse);
      expect(app.asked('GET /places').last['type'], 'clinics');
      expect(container.read(mapRequestProvider), isNull, reason: 'used once');
      // "near me": the map went to the user
      expect(app.location.asks, 1);
      expect(find.byType(MyLocationDot), findsOneWidget);

      // the user turns pharmacies back on, then asks again from another screen
      await tester.tap(key('filter-pharmacies'));
      await tester.pumpAndSettle();
      expect(chipOn(tester, 'pharmacies'), isTrue);
      container.read(mapRequestProvider.notifier).showOnly('clinics');
      await tester.pumpAndSettle();
      expect(chipOn(tester, 'pharmacies'), isFalse);
      expect(app.asked('GET /places').last['type'], 'clinics');
    });
  });

  group('every size', () {
    for (final (name, size) in [
      ('small phone', const Size(360, 640)),
      ('landscape', const Size(800, 360)),
    ]) {
      for (final scale in [1.0, 2.0]) {
        testWidgets('$name at ${scale}x: map, card, sheet and list fit', (
          tester,
        ) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

          final app = await openApp(tester, area: nearStart(truncated: true));
          expect(tester.takeException(), isNull);
          // on a small screen the pins may sit under the search box: choose by name
          app.backend.on(
            'GET /places/search',
            FakeAnswer(200, {
              'attribution': osm,
              'places': [
                {...markerJson(), 'distance_km': null},
              ],
            }),
          );
          await tester.enterText(key('place-search'), 'mazen');
          await tester.pump(const Duration(milliseconds: 500));
          await tester.pumpAndSettle();
          await tester.ensureVisible(key('found-1'));
          await tester.pumpAndSettle();
          await tester.tap(key('found-1'));
          await tester.pumpAndSettle();
          FocusManager.instance.primaryFocus?.unfocus();
          await tester.pumpAndSettle();
          await tester.ensureVisible(key('place-card'));
          await tester.pumpAndSettle();
          expect(key('place-card'), findsOneWidget);
          await tester.tap(key('place-card'));
          await tester.pumpAndSettle();
          await tester.drag(find.byType(PlaceSheet), const Offset(0, -3000));
          await tester.pumpAndSettle();
          expect(key('place-improve'), findsOneWidget);
          Navigator.of(tester.element(find.byType(PlaceSheet))).pop();
          await tester.pumpAndSettle();

          await tester.ensureVisible(key('show-list'));
          await tester.pumpAndSettle();
          await tester.tap(key('show-list'));
          await tester.pumpAndSettle();
          expect(find.byType(NearbyScreen), findsOneWidget);
          expect(tester.takeException(), isNull);
        });
      }
    }
  });
}
