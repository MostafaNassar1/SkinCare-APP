import '../router/routes.dart';

/// Where a tapped notification opens (Phase 5 Step 7), the same for a push in Android's tray and
/// a row of the inbox (screen 13).
class NotificationTarget {
  const NotificationTarget(this.path, {this.tab = false});

  final String path;

  /// A tab (Today): the app goes there instead of opening a page above the tabs.
  final bool tab;

  /// The inbox itself: a tapped row only marks it read.
  bool get isInbox => path == Routes.notifications;

  @override
  bool operator ==(Object other) =>
      other is NotificationTarget && other.path == path && other.tab == tab;

  @override
  int get hashCode => Object.hash(path, tab);

  @override
  String toString() => 'NotificationTarget($path, tab: $tab)';
}

/// The server's notification kinds (backend models/choices.py NOTIFICATION_TYPES):
/// - reminder (routine, morning / evening) → Today, where the steps are ticked;
/// - weather_alert (daily skin forecast) → today's forecast (29): an older forecast also opens
///   today's (old forecasts are not kept on screen, the student's decision 2026-12-12);
/// - achievement (new badge) → Streak and badges (28);
/// - appointment_update → that appointment (the student's decision 2026-12-12); a reminder saved
///   before the server named its appointment → My appointments (33);
/// - event_reminder (a personal event, 2 hours before) → the Calendar tab, which opens on today,
///   the day of the event (no screen reads one event by its id);
/// - anything else (a kind added later) → the inbox, as before.
NotificationTarget notificationTarget(String type, {int? appointmentId}) =>
    switch (type) {
      'reminder' => const NotificationTarget(Routes.today, tab: true),
      'weather_alert' => const NotificationTarget(Routes.forecast),
      'achievement' => const NotificationTarget(Routes.streak),
      'appointment_update' when appointmentId != null => NotificationTarget(
        Uri(
          path: Routes.appointmentView,
          queryParameters: {'id': '$appointmentId'},
        ).toString(),
      ),
      'appointment_update' => const NotificationTarget(Routes.appointments),
      'event_reminder' => const NotificationTarget(Routes.calendar, tab: true),
      _ => const NotificationTarget(Routes.notifications),
    };
