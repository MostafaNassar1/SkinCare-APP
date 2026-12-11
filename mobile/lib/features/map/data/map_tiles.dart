import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// OpenStreetMap's standard map pictures (tiles). Free for light use only, with the credit shown
/// and the app named in every request (`userAgent`): the OpenStreetMap Foundation's tile policy. A
/// real launch would use a tile provider's free plan instead (a limitation for the report).
const osmTileUrl = 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';

/// The app's package name, sent with every tile request (the tile policy asks for it).
const tileUserAgent = 'com.mostafanassar.skincare';

/// Where the tiles come from; tests replace it so they never download map pictures.
final mapTilesProvider = Provider<TileProvider>(
  (ref) => NetworkTileProvider(silenceExceptions: true),
);
