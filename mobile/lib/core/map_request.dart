import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Asks the Map tab to show only one kind of place, e.g. "Find a clinic near me" (screens 19, 39,
/// 41) opens the map on clinics. In core so those features never import the map's screens.
///
/// [filter] = 'clinics' or 'pharmacies' (the map's filter names); [count] makes the same request
/// twice a new one (the user may have changed the filters in between).
typedef MapFilterRequest = ({String filter, int count});

class MapRequest extends Notifier<MapFilterRequest?> {
  @override
  MapFilterRequest? build() => null;

  void showOnly(String filter) =>
      state = (filter: filter, count: (state?.count ?? 0) + 1);

  /// The map applied the request: forget it, so reopening the tab later keeps the user's filters.
  void consume() => state = null;
}

final mapRequestProvider = NotifierProvider<MapRequest, MapFilterRequest?>(
  MapRequest.new,
);
