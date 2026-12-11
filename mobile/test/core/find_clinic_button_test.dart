import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:skincare/core/map_request.dart';
import 'package:skincare/core/router/routes.dart';
import 'package:skincare/core/widgets/find_clinic_button.dart';

void main() {
  testWidgets('"Find a clinic near me" opens the map and asks it for clinics', (
    tester,
  ) async {
    var closed = 0;
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => Scaffold(
            body: FindClinicButton(filled: true, onBeforeOpen: () => closed++),
          ),
        ),
        GoRoute(
          path: Routes.map,
          builder: (_, _) => const Scaffold(body: Text('the map')),
        ),
      ],
    );
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(routerConfig: router),
      ),
    );

    await tester.tap(find.text(FindClinicButton.label));
    await tester.pumpAndSettle();
    expect(find.text('the map'), findsOneWidget);
    expect(closed, 1);
    expect(container.read(mapRequestProvider)?.filter, 'clinics');
  });
}
