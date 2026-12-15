import '../auth/profile_gate.dart';
import '../auth/session_manager.dart';

/// Every path of the app in one place.
abstract final class Routes {
  static const splash = '/splash';
  static const welcome = '/welcome';
  static const onboarding = '/onboarding';

  /// After the quiz is sent (Step 6): "Your skin profile", the allergies, then the forecast and
  /// reminders explained.
  static const onboardingResult = '/onboarding/result';
  static const onboardingAllergies = '/onboarding/allergies';
  static const onboardingReady = '/onboarding/ready';

  /// Sign up, log in, codes and password reset live under /auth (Step 4).
  static const auth = '/auth';
  static const register = '/auth/register';
  static const login = '/auth/login';
  static const verifyEmail = '/auth/verify-email';
  static const forgotPassword = '/auth/forgot-password';
  static const resetPassword = '/auth/reset-password';

  static const today = '/today';
  static const calendar = '/calendar';
  static const scan = '/scan';
  static const map = '/map';
  static const profile = '/profile';

  /// Opened from the Profile tab, full screen above the tabs (Step 7).
  static const profileEdit = '/profile/edit';
  static const profileReminders = '/profile/reminders';
  static const profileAllergies = '/profile/allergies';
  static const profileQuiz = '/profile/quiz';
  static const profileQuizResult = '/profile/quiz/result';
  static const profilePassword = '/profile/password';
  static const profilePasswordNew = '/profile/password/new';
  static const profileDelete = '/profile/delete';

  /// The scan agreement (withdraw it) and the privacy notice, from the Profile (Phase 6 Step 2).
  static const profileScanAgreement = '/profile/scan-agreement';

  /// Recommendations and the routine (Phase 5 Step 1), full screen above the tabs: "Your skin
  /// today" (19) → choose a product per step (20, own product 21 as a sheet) → review and save
  /// (22, clash 23 as a dialog) → "Your routine is ready" (24). Editing opens the review directly.
  static const routine = '/routine';
  static const routineChoose = '/routine/choose';
  static const routineReview = '/routine/review';
  static const routineReady = '/routine/ready';

  /// Opened from Today (Phase 5 Step 2), full screen above the tabs: Streak and badges (28),
  /// today's skin forecast (29), skin tips (30).
  static const streak = '/streak';
  static const forecast = '/forecast';
  static const tips = '/tips';

  /// "Paused for your safety" (screen 40, Phase 5 Step 3), full screen above the tabs; opened
  /// from its card on Today. The referral (39) is a sheet over Today, the changing spot (41) a
  /// card on "Your skin today".
  static const safetyPaused = '/safety/paused';

  /// A new or changed personal event (screen 32, Phase 5 Step 4), full screen above the tabs;
  /// opened from the Calendar tab (31) with an EventArgs in `extra`.
  static const calendarEvent = '/calendar/event';

  /// Places nearby as a list (screen 37, Phase 5 Step 5), full screen above the tabs: from the
  /// map's "Show as list" (a NearbyArgs in `extra`) or a product's "Find nearby" (`?type=pharmacies`,
  /// around the user's location).
  static const mapNearby = '/map/nearby';

  /// The appointment tracker (Phase 5 Step 6), full screen above the tabs: My appointments (33,
  /// or 38 when nothing is recorded) from the Calendar tab; add / change (34, an AppointmentArgs in
  /// `extra`) from the list or a clinic's "I booked an appointment"; one appointment
  /// (`?id=`) from the calendar.
  static const appointments = '/appointments';
  static const appointmentEdit = '/appointments/edit';
  static const appointmentView = '/appointments/view';

  /// The face scan (Phase 6 Step 2), full screen above the tabs: a new scan from the Scan tab
  /// (agreement 42 the first time, tips 43, camera 44, check 45, analysing 46, refused 47).
  static const scanNew = '/scan/new';

  /// One scan (`?id=`): the result (48, with a ScanResultArgs in `extra` right after a scan) and
  /// "About this scan" (49); the progress (51). The list (50) / no scans (52) is the Scan tab.
  static const scanView = '/scans/view';
  static const scanAbout = '/scans/about';
  static const scanProgress = '/scans/progress';

  /// The privacy notice (from the scan agreement, later the profile).
  static const privacy = '/privacy';

  /// The inbox (Step 8), full screen above the tabs; opened by the bell and by a tapped push.
  static const notifications = '/notifications';

  /// Debug builds only.
  static const devGallery = '/dev/gallery';
  static const devConnection = '/dev/connection';

  static const tabs = [today, calendar, scan, map, profile];
}

/// Where the app must be, given the login and the skin profile; null = stay where it is.
///
/// - reading the saved login (and, once signed in, the skin profile): the splash screen;
/// - signed out: the welcome screen, or a sign-up / login screen under /auth;
/// - signed in without an up-to-date skin quiz: the quiz (onboarding);
/// - signed in and ready: the tabs (Today first), never the welcome or login screens again.
/// Debug pages (/dev) are reachable in every state.
String? appRedirect(String location, SessionStatus session, GateState gate) {
  if (location.startsWith('/dev/')) return null;
  if (session == SessionStatus.unknown) {
    return location == Routes.splash ? null : Routes.splash;
  }

  if (session == SessionStatus.signedOut) {
    final public =
        location == Routes.welcome ||
        location == Routes.auth ||
        location.startsWith('${Routes.auth}/');
    return public ? null : Routes.welcome;
  }

  // signed in
  switch (gate) {
    case GateState.idle:
    case GateState.loading:
      return location == Routes.splash ? null : Routes.splash;
    case GateState.needsQuiz:
      return _isOnboarding(location) ? null : Routes.onboarding;
    case GateState.ready:
      final outside =
          location == Routes.splash ||
          location == Routes.welcome ||
          _isOnboarding(location) ||
          location == Routes.auth ||
          location.startsWith('${Routes.auth}/');
      return outside ? Routes.today : null;
  }
}

bool _isOnboarding(String location) =>
    location == Routes.onboarding ||
    location.startsWith('${Routes.onboarding}/');
