import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/appointments/appointment_args.dart';
import '../../features/appointments/screens/appointment_editor_screen.dart';
import '../../features/appointments/screens/appointments_screen.dart';
import '../../features/auth/controllers/auth_controllers.dart';
import '../../features/auth/screens/login_screen.dart';
import '../../features/auth/screens/password_reset_screens.dart';
import '../../features/auth/screens/register_screen.dart';
import '../../features/auth/screens/verify_email_screen.dart';
import '../../features/calendar/screens/calendar_screen.dart';
import '../../features/calendar/screens/event_screen.dart';
import '../../features/dev/connection_screen.dart';
import '../../features/dev/design_gallery_screen.dart';
import '../../features/map/controllers/map_controllers.dart';
import '../../features/map/data/places_repository.dart';
import '../../features/map/screens/map_screen.dart';
import '../../features/map/screens/nearby_screen.dart';
import '../../features/notifications/screens/notifications_screen.dart';
import '../../features/onboarding/screens/onboarding_screens.dart';
import '../../features/profile/controllers/profile_controllers.dart';
import '../../features/profile/data/profile_repository.dart';
import '../../features/profile/screens/account_screens.dart';
import '../../features/profile/screens/edit_profile_screen.dart';
import '../../features/profile/screens/profile_screen.dart';
import '../../features/profile/screens/reminders_screen.dart';
import '../../features/routine/data/routine_repository.dart';
import '../../features/routine/screens/routine_screens.dart';
import '../../features/safety/screens/safety_screens.dart';
import '../../features/scans/screens/consent_screens.dart';
import '../../features/scans/screens/progress_screen.dart';
import '../../features/scans/screens/scan_flow_screen.dart';
import '../../features/scans/screens/scan_result_screens.dart';
import '../../features/scans/screens/scan_tab.dart';
import '../../features/shell/main_shell.dart';
import '../../features/shell/today_tab.dart';
import '../../features/start/start_screens.dart';
import '../../features/today/screens/today_more_screens.dart';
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

  // the profile's screens open above the tabs (no tab bar), as in the deck
  final rootKey = GlobalKey<NavigatorState>();

  GoRoute above(String path, Widget Function(GoRouterState state) build) =>
      GoRoute(
        // a child path is relative to /profile
        path: path.substring(Routes.profile.length + 1),
        parentNavigatorKey: rootKey,
        builder: (context, state) => build(state),
      );

  /// The screen needs the profile the tab already read (passed in `extra`); without it (e.g. an
  /// old link) the Profile tab is shown.
  Widget withProfile(GoRouterState state, Widget Function(Profile) build) =>
      switch (state.extra) {
        final Profile profile => build(profile),
        _ => const ProfileScreen(),
      };

  void backToProfile(BuildContext context) {
    unawaited(ref.read(profileControllerProvider.notifier).refresh());
    context.go(Routes.profile);
  }

  final router = GoRouter(
    navigatorKey: rootKey,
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
      // recommendations and the routine (Phase 5 Step 1), above the tabs
      GoRoute(
        path: Routes.routine,
        builder: (context, state) => const SkinTodayScreen(),
      ),
      GoRoute(
        path: Routes.routineChoose,
        builder: (context, state) => switch (state.extra) {
          final ChooseStepArgs args => ChooseProductScreen(args: args),
          _ => const ReviewRoutineScreen(),
        },
      ),
      GoRoute(
        path: Routes.routineReview,
        builder: (context, state) => switch (state.extra) {
          final ReviewArgs args => ReviewRoutineScreen(leaveOut: args.leaveOut),
          _ => const ReviewRoutineScreen(),
        },
      ),
      GoRoute(
        path: Routes.routineReady,
        builder: (context, state) => switch (state.extra) {
          final RoutineSaved result => RoutineReadyScreen(result: result),
          _ => const ReviewRoutineScreen(),
        },
      ),
      // opened from Today (Phase 5 Step 2), above the tabs
      GoRoute(
        path: Routes.streak,
        builder: (context, state) => const StreakBadgesScreen(),
      ),
      GoRoute(
        path: Routes.forecast,
        builder: (context, state) => const ForecastScreen(),
      ),
      GoRoute(
        path: Routes.tips,
        builder: (context, state) => const SkinTipsScreen(),
      ),
      // the safety alerts (Phase 5 Step 3), above the tabs
      GoRoute(
        path: Routes.safetyPaused,
        builder: (context, state) => const SafetyPausedScreen(),
      ),
      // the face scan (Phase 6 Step 2), above the tabs
      GoRoute(
        path: Routes.scanNew,
        builder: (context, state) => const ScanFlowScreen(),
      ),
      GoRoute(
        path: Routes.scanView,
        builder: (context, state) =>
            switch (int.tryParse(state.uri.queryParameters['id'] ?? '')) {
              final int id => ScanResultScreen(
                id: id,
                args: state.extra is ScanResultArgs
                    ? state.extra! as ScanResultArgs
                    : null,
              ),
              null => const ScanTab(),
            },
      ),
      GoRoute(
        path: Routes.scanAbout,
        builder: (context, state) =>
            switch (int.tryParse(state.uri.queryParameters['id'] ?? '')) {
              final int id => AboutScanScreen(id: id),
              null => const ScanTab(),
            },
      ),
      GoRoute(
        path: Routes.scanProgress,
        builder: (context, state) => const ProgressScreen(),
      ),
      GoRoute(
        path: Routes.privacy,
        builder: (context, state) => const PrivacyNoticeScreen(),
      ),
      GoRoute(
        path: Routes.notifications,
        builder: (context, state) => const NotificationsScreen(),
      ),
      // the appointment tracker (Phase 5 Step 6), above the tabs
      GoRoute(
        path: Routes.appointments,
        builder: (context, state) => const AppointmentsScreen(),
      ),
      GoRoute(
        path: Routes.appointmentEdit,
        builder: (context, state) => AppointmentEditorScreen(
          args: switch (state.extra) {
            final AppointmentArgs args => args,
            // without it (e.g. an old link): a new appointment, place to choose
            _ => const AppointmentArgs(),
          },
        ),
      ),
      GoRoute(
        path: Routes.appointmentView,
        builder: (context, state) =>
            switch (int.tryParse(state.uri.queryParameters['id'] ?? '')) {
              final int id => AppointmentScreen(id: id),
              null => const AppointmentsScreen(),
            },
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => MainShell(shell: shell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: Routes.today,
                builder: (context, state) => const TodayTab(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: Routes.calendar,
                builder: (context, state) => const CalendarScreen(),
                routes: [
                  GoRoute(
                    // relative to /calendar; above the tabs (no tab bar), as in the deck
                    path: Routes.calendarEvent.substring(
                      Routes.calendar.length + 1,
                    ),
                    parentNavigatorKey: rootKey,
                    builder: (context, state) => switch (state.extra) {
                      final EventArgs args => EventScreen(args: args),
                      // without it (e.g. an old link): a new event today
                      _ => const EventScreen(),
                    },
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: Routes.scan,
                builder: (context, state) => const ScanTab(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: Routes.map,
                builder: (context, state) => const MapScreen(),
                routes: [
                  GoRoute(
                    // relative to /map; above the tabs, as in the deck
                    path: Routes.mapNearby.substring(Routes.map.length + 1),
                    parentNavigatorKey: rootKey,
                    builder: (context, state) => NearbyScreen(
                      args: switch (state.extra) {
                        final NearbyArgs args => args,
                        // "Find nearby" on a product: around the user
                        _ => NearbyArgs(
                          filters: {
                            PlaceFilter.values.asNameMap()[state
                                    .uri
                                    .queryParameters['type']] ??
                                PlaceFilter.pharmacies,
                          },
                          product: state.uri.queryParameters['product'],
                        ),
                      },
                    ),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: Routes.profile,
                builder: (context, state) => const ProfileScreen(),
                routes: [
                  above(
                    Routes.profileEdit,
                    (state) => withProfile(
                      state,
                      (profile) => EditProfileScreen(profile: profile),
                    ),
                  ),
                  above(
                    Routes.profileScanAgreement,
                    (state) => const ScanAgreementScreen(),
                  ),
                  above(
                    Routes.profileReminders,
                    (state) => const RemindersScreen(),
                  ),
                  above(
                    Routes.profileAllergies,
                    (state) => AllergiesScreen(onSaved: (c) => c.pop()),
                  ),
                  above(
                    Routes.profileQuiz,
                    (state) => const SkinQuizScreen(retake: true),
                  ),
                  above(
                    Routes.profileQuizResult,
                    (state) => SkinResultScreen(onDone: backToProfile),
                  ),
                  above(
                    Routes.profilePassword,
                    (state) => withProfile(
                      state,
                      (profile) => PasswordIntroScreen(profile: profile),
                    ),
                  ),
                  above(
                    Routes.profilePasswordNew,
                    (state) => switch (state.extra) {
                      final String email => ResetPasswordScreen(
                        email: email,
                        saveLabel: 'Save password',
                        onSaved: (context) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Password saved. Your other phones were logged out.',
                              ),
                            ),
                          );
                          backToProfile(context);
                        },
                      ),
                      _ => const ProfileScreen(),
                    },
                  ),
                  above(
                    Routes.profileDelete,
                    (state) => withProfile(
                      state,
                      (profile) => DeleteAccountScreen(profile: profile),
                    ),
                  ),
                ],
              ),
            ],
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
