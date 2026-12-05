import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/auth/controllers/auth_controllers.dart';
import '../../features/auth/screens/login_screen.dart';
import '../../features/auth/screens/password_reset_screens.dart';
import '../../features/auth/screens/register_screen.dart';
import '../../features/auth/screens/verify_email_screen.dart';
import '../../features/dev/connection_screen.dart';
import '../../features/dev/design_gallery_screen.dart';
import '../../features/onboarding/screens/onboarding_screens.dart';
import '../../features/shell/main_shell.dart';
import '../../features/start/start_screens.dart';
import '../auth/profile_gate.dart';
import '../device/device_time_zone.dart';
import '../providers.dart';
import 'routes.dart';

final profileGateProvider = Provider<ProfileGate>((ref) {
  final gate = ProfileGate(
    ref.watch(sessionProvider),
    ref.watch(apiClientProvider),
    timeZone: ref.watch(deviceTimeZoneProvider),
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
      // The account screens get what they need from the previous screen in `extra` (kept in
      // memory only: the pending password is never put in a path). Without it (e.g. an old
      // link), they fall back to the screen that starts that flow.
      GoRoute(
        path: Routes.register,
        builder: (context, state) => const RegisterScreen(),
      ),
      GoRoute(
        path: Routes.login,
        builder: (context, state) =>
            LoginScreen(prefill: state.extra as LoginPrefill?),
      ),
      GoRoute(
        path: Routes.verifyEmail,
        builder: (context, state) => switch (state.extra) {
          final PendingAccount account => VerifyEmailScreen(account: account),
          _ => const LoginScreen(),
        },
      ),
      GoRoute(
        path: Routes.forgotPassword,
        builder: (context, state) =>
            ForgotPasswordScreen(email: state.extra as String?),
      ),
      GoRoute(
        path: Routes.resetPassword,
        builder: (context, state) => switch (state.extra) {
          final String email => ResetPasswordScreen(email: email),
          _ => const ForgotPasswordScreen(),
        },
      ),
      // First-time setup: the quiz stays under the next screens (they share its answers).
      GoRoute(
        path: Routes.onboarding,
        builder: (context, state) => const SkinQuizScreen(),
      ),
      GoRoute(
        path: Routes.onboardingResult,
        builder: (context, state) => const SkinResultScreen(),
      ),
      GoRoute(
        path: Routes.onboardingAllergies,
        builder: (context, state) => AllergiesScreen(
          onSaved: (context) => context.push(Routes.onboardingReady),
        ),
      ),
      GoRoute(
        path: Routes.onboardingReady,
        builder: (context, state) => const OnboardingReadyScreen(),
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
