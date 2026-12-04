import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/dev/connection_screen.dart';
import '../../features/dev/design_gallery_screen.dart';
import '../../features/shell/main_shell.dart';
import '../../features/start/start_screens.dart';
import '../auth/profile_gate.dart';
import '../providers.dart';
import 'routes.dart';

final profileGateProvider = Provider<ProfileGate>((ref) {
  final gate = ProfileGate(
    ref.watch(sessionProvider),
    ref.watch(apiClientProvider),
  );
  ref.onDispose(gate.dispose);
  return gate;
});

/// The app's navigation. It listens to the login and the skin profile, and [appRedirect] decides
/// where the user must be after every change.
final routerProvider = Provider<GoRouter>((ref) {
  final session = ref.watch(sessionProvider);
  final gate = ref.watch(profileGateProvider);

  StatefulShellBranch tab(
    String path,
    String title,
    IconData icon,
    String phase,
  ) => StatefulShellBranch(
    routes: [
      GoRoute(
        path: path,
        builder: (context, state) =>
            PlaceholderTab(title: title, icon: icon, phase: phase),
      ),
    ],
  );

  final router = GoRouter(
    initialLocation: Routes.splash,
    refreshListenable: Listenable.merge([session, gate]),
    redirect: (context, state) =>
        appRedirect(state.matchedLocation, session.status, gate.state),
    routes: [
      GoRoute(
        path: Routes.splash,
        builder: (context, state) => const SplashScreen(),
      ),
      GoRoute(
        path: Routes.welcome,
        builder: (context, state) => const WelcomeScreen(),
      ),
      GoRoute(
        path: Routes.register,
        builder: (context, state) =>
            const AuthPlaceholderScreen(title: 'Create your account'),
      ),
      GoRoute(
        path: Routes.login,
        builder: (context, state) =>
            const AuthPlaceholderScreen(title: 'Log in'),
      ),
      GoRoute(
        path: Routes.onboarding,
        builder: (context, state) => const OnboardingScreen(),
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => MainShell(shell: shell),
        branches: [
          tab(Routes.today, 'Today', Icons.wb_sunny_rounded, 'Phase 5'),
          tab(
            Routes.calendar,
            'Calendar',
            Icons.calendar_month_rounded,
            'Phase 5',
          ),
          tab(Routes.scan, 'Scan', Icons.photo_camera_rounded, 'Phase 6'),
          tab(Routes.map, 'Map', Icons.location_on_rounded, 'Phase 5'),
          tab(
            Routes.profile,
            'Profile',
            Icons.person_rounded,
            'Phase 4, Step 7',
          ),
        ],
      ),
      if (kDebugMode) ...[
        GoRoute(
          path: Routes.devGallery,
          builder: (context, state) => const DesignGalleryScreen(),
        ),
        GoRoute(
          path: Routes.devConnection,
          builder: (context, state) => const ConnectionScreen(),
        ),
      ],
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});
