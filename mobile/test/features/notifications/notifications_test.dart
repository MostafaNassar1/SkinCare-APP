import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/app.dart';
import 'package:skincare/core/auth/token_store.dart';
import 'package:skincare/core/providers.dart';
import 'package:skincare/core/push/push_messaging.dart';
import 'package:skincare/features/auth/data/google_account_picker.dart';
import 'package:skincare/features/notifications/controllers/notifications_controllers.dart';
import 'package:skincare/features/notifications/data/notifications_repository.dart';
import 'package:skincare/features/appointments/screens/appointments_screen.dart';
import 'package:skincare/features/notifications/screens/notifications_screen.dart';
import 'package:skincare/features/shell/today_tab.dart';
import 'package:skincare/features/start/start_screens.dart';
import 'package:skincare/features/today/screens/today_more_screens.dart';

import '../../support/fake_backend.dart';
import '../../support/fake_google.dart';
import '../../support/fake_push.dart';
import '../../support/appointments_answers.dart';
import '../../support/profile_answers.dart';
import '../../support/today_answers.dart';

/// Saturday 6 December 2026, 12:00 on the phone.
final now = DateTime(2026, 12, 6, 12);

Map<String, Object?> note(
  int id, {
  String type = 'reminder',
  String? title = '⏰ Reminder',
  String message = 'Time for your evening routine',
  bool read = false,
  DateTime? sent,
}) => {
  'id': id,
  'type': type,
  'title': title,
  'message': message,
  'is_read': read,
  'sent_at': (sent ?? now).toUtc().toIso8601String(),
};

Map<String, Object?> page(
  List<Map<String, Object?>> items, {
  int? unread,
  int? next,
}) => {
  'notifications': items,
  'unread_count': unread ?? items.where((n) => n['is_read'] == false).length,
  'next_before_id': next,
};

class App {
  App(this.backend, this.push);

  final FakeBackend backend;
  final FakePush push;

  int count(String route) => backend.count(route);
}

/// Signed in (saved login), on the Today tab. [inbox] answers GET /me/notifications (the bell asks
/// with limit=1, the inbox without; [older] answers ?before_id=).
Future<App> openToday(
  WidgetTester tester, {
  Map<String, Object?>? inbox,
  Map<String, Object?>? older,
  FakePush? push,
}) async {
  final backend = FakeBackend()
    ..on(
      'POST /auth/refresh',
      const FakeAnswer(200, {
        'access_token': 'a2',
        'refresh_token': 'r2',
        'token_type': 'bearer',
        'expires_in': 900,
      }),
    )
    ..on('POST /me/devices', const FakeAnswer(201, {}))
    ..on(
      'POST /me/notifications/read-all',
      const FakeAnswer(200, {'unread_count': 0}),
    );
  serveProfileTab(backend);
  // the screens a tapped notification opens (Phase 5 Step 7)
  backend
    ..on('GET /me/streak', FakeAnswer(200, streakJson()))
    ..on(
      'GET /me/achievements',
      FakeAnswer(200, [myAchievementJson(1, '3-Day Streak', criteriaValue: 3)]),
    )
    ..on('GET /me/skin-forecast', FakeAnswer(200, forecastJson()))
    ..on('GET /me/appointments/5', FakeAnswer(200, appointmentJson(id: 5)));
  final answer = inbox ?? page([]);
  backend.serve(
    'GET /me/notifications',
    (r) => FakeAnswer(
      200,
      r.query['before_id'] != null ? (older ?? page([])) : answer,
    ),
  );
  push ??= FakePush();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        tokenStoreProvider.overrideWithValue(MemoryTokenStore('r1')),
        httpAdapterProvider.overrideWithValue(backend),
        googleAccountPickerProvider.overrideWithValue(FakeGooglePicker()),
        pushMessagingProvider.overrideWithValue(push),
        clockProvider.overrideWithValue(() => now),
      ],
      child: const SkinCareApp(),
    ),
  );
  await tester.pumpAndSettle();
  return App(backend, push);
}

Future<void> openInbox(WidgetTester tester) async {
  await tester.tap(find.byTooltip(RegExp('^Notifications')));
  await tester.pumpAndSettle();
}

void main() {
  group('words of the inbox', () {
    test('when it was sent', () {
      String at(DateTime sent) => sentLabel(sent, now);

      expect(at(DateTime(2026, 12, 6, 11)), '11:00');
      expect(at(DateTime(2026, 12, 6, 0, 5)), '00:05');
      expect(at(DateTime(2026, 12, 5, 23, 59)), 'Yesterday');
      expect(at(DateTime(2026, 12, 1, 9)), 'Tue'); // within the week: the day
      expect(at(DateTime(2026, 11, 29, 9)), '29 Nov');
      expect(at(DateTime(2025, 12, 31, 9)), '31 Dec 2025');
    });

    test('the server\'s title without its emoji (the icon shows the kind)', () {
      String title(String? t) =>
          inboxTitle(AppNotification.fromJson(note(1, title: t)));

      expect(title('⏰ Reminder'), 'Reminder');
      expect(title('🌤️ Today\'s skin forecast'), 'Today\'s skin forecast');
      expect(title('📅 Appointment tomorrow'), 'Appointment tomorrow');
      expect(title('New badge'), 'New badge');
      expect(title('3-Day Streak'), '3-Day Streak');
      expect(title(null), '');
    });

    test('an appointment reminder keeps its appointment; others have none', () {
      final reminder = AppNotification.fromJson({
        ...note(9, type: 'appointment_update'),
        'appointment_id': 5,
      });
      expect(reminder.appointmentId, 5);
      expect(reminder.read().appointmentId, 5);
      expect(AppNotification.fromJson(note(1)).appointmentId, isNull);
      expect(
        AppNotification.fromJson({...note(2), 'appointment_id': '5'})
            .appointmentId,
        isNull,
      );
    });

    test('a wrong answer is refused, not shown half', () {
      expect(
        () => AppNotification.fromJson({'id': 'x', 'message': 'm'}),
        throwsA(isA<Object>()),
      );
    });

    test('each kind has its icon; an unknown kind a neutral bell', () {
      expect(notificationLook('weather_alert').$1, Icons.wb_sunny_outlined);
      expect(notificationLook('achievement').$1, Icons.emoji_events_outlined);
      expect(
        notificationLook('something_new').$1,
        Icons.notifications_none_rounded,
      );
    });
  });

  group('13 notifications', () {
    final three = page([
      note(
        3,
        type: 'weather_alert',
        title: '🌤️ Today\'s skin forecast',
        message:
            'Humidity 82%: your combination skin may feel greasier by midday.',
        sent: DateTime(2026, 12, 6, 11),
      ),
      note(
        2,
        type: 'achievement',
        title: '🏆 New badge',
        message: 'You earned “3-Day Streak”!',
        sent: DateTime(2026, 12, 5, 21),
      ),
      note(1, read: true, sent: DateTime(2026, 12, 1, 21)),
    ]);

    testWidgets('the bell shows the unread number and opens the inbox', (
      tester,
    ) async {
      await openToday(tester, inbox: three);

      expect(find.byTooltip('Notifications, 2 unread'), findsOneWidget);
      await openInbox(tester);

      expect(find.byType(NotificationsScreen), findsOneWidget);
      expect(find.text('Today\'s skin forecast'), findsOneWidget);
      expect(find.text('11:00'), findsOneWidget);
      expect(find.text('New badge'), findsOneWidget);
      expect(find.text('Yesterday'), findsOneWidget);
      expect(find.text('Reminder'), findsOneWidget);
      expect(find.text('Tue'), findsOneWidget);
      expect(find.textContaining('⏰'), findsNothing);
      expect(find.text('Mark all read'), findsOneWidget);
    });

    testWidgets('a tapped row: read, and its screen opens; Back = the inbox', (
      tester,
    ) async {
      final app = await openToday(tester, inbox: three);
      app.backend.on(
        'POST /me/notifications/2/read',
        const FakeAnswer(200, {'unread_count': 1}),
      );
      await openInbox(tester);

      await tester.tap(find.text('New badge'));
      await tester.pumpAndSettle();

      expect(app.count('POST /me/notifications/2/read'), 1);
      expect(find.byType(StreakBadgesScreen), findsOneWidget);

      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.byType(NotificationsScreen), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('^Unread')), findsOneWidget);

      // a routine reminder (already read: nothing sent) goes to the Today tab
      await tester.tap(find.text('Reminder'));
      await tester.pumpAndSettle();
      expect(
        app.backend.seen.where((r) => r.path.endsWith('/read')),
        hasLength(1),
      );
      expect(find.byType(NotificationsScreen), findsNothing);
      expect(find.byType(TodayTab), findsOneWidget);
    });

    testWidgets('an appointment reminder row opens that appointment', (
      tester,
    ) async {
      final app = await openToday(
        tester,
        inbox: page([
          {
            ...note(
              9,
              type: 'appointment_update',
              title: 'Appointment tomorrow',
            ),
            'appointment_id': 5,
          },
        ]),
      );
      app.backend.on(
        'POST /me/notifications/9/read',
        const FakeAnswer(200, {'unread_count': 0}),
      );
      await openInbox(tester);
      await tester.tap(find.text('Appointment tomorrow'));
      await tester.pumpAndSettle();
      expect(find.byType(AppointmentScreen), findsOneWidget);
      expect(app.count('GET /me/appointments/5'), 1);

      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.byType(NotificationsScreen), findsOneWidget);
    });

    testWidgets('a kind the app does not know stays in the inbox', (
      tester,
    ) async {
      final app = await openToday(
        tester,
        inbox: page([note(8, type: 'news', title: 'News')]),
      );
      app.backend.on(
        'POST /me/notifications/8/read',
        const FakeAnswer(200, {'unread_count': 0}),
      );
      await openInbox(tester);
      await tester.tap(find.text('News'));
      await tester.pumpAndSettle();
      expect(app.count('POST /me/notifications/8/read'), 1);
      // not a second inbox opened over the first
      expect(
        find.byType(NotificationsScreen, skipOffstage: false),
        findsOneWidget,
      );
    });

    testWidgets('"Mark all read"', (tester) async {
      final app = await openToday(tester, inbox: three);
      await openInbox(tester);

      await tester.tap(find.text('Mark all read'));
      await tester.pumpAndSettle();

      expect(app.count('POST /me/notifications/read-all'), 1);
      expect(find.text('Mark all read'), findsNothing);
      expect(find.bySemanticsLabel(RegExp('^Unread')), findsNothing);
    });

    testWidgets('nothing yet: says what will appear here', (tester) async {
      await openToday(tester);
      expect(find.byTooltip('Notifications'), findsOneWidget); // no number
      await openInbox(tester);

      expect(find.text('No notifications yet'), findsOneWidget);
      expect(find.text('Mark all read'), findsNothing);
    });

    testWidgets('no connection: said, and "Try again" reads it', (
      tester,
    ) async {
      final app = await openToday(tester);
      var online = false;
      app.backend.serve(
        'GET /me/notifications',
        (_) => online ? FakeAnswer(200, three) : const FakeAnswer.unreachable(),
      );
      await openInbox(tester);
      expect(find.text('No connection'), findsOneWidget);

      online = true;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();

      expect(find.text('New badge'), findsOneWidget);
    });

    testWidgets('older messages load when scrolling to the end', (
      tester,
    ) async {
      final many = page([
        for (var id = 40; id > 20; id--)
          note(id, message: 'message $id', read: true),
      ], next: 21);
      final app = await openToday(
        tester,
        inbox: many,
        older: page([note(20, message: 'message 20', read: true)]),
      );
      await openInbox(tester);

      await tester.scrollUntilVisible(
        find.text('message 20'),
        400,
        scrollable: find.byType(Scrollable).first,
      );

      final older = app.backend.seen.where(
        (r) => r.path == '/me/notifications' && r.query['before_id'] == 21,
      );
      expect(older, hasLength(1));
    });

    testWidgets(
      'a forecast push tapped while the app is open: read, the forecast opens',
      (tester) async {
        final app = await openToday(tester, inbox: three);
        app.backend.on(
          'POST /me/notifications/3/read',
          const FakeAnswer(200, {'unread_count': 1}),
        );

        app.push.tap(
          const PushMessage(type: 'weather_alert', notificationId: 3),
        );
        await tester.pumpAndSettle();

        expect(find.byType(ForecastScreen), findsOneWidget);
        expect(app.count('POST /me/notifications/3/read'), 1);
      },
    );

    testWidgets('an appointment reminder opens that appointment', (
      tester,
    ) async {
      final app = await openToday(tester, inbox: three);
      app.backend.on(
        'POST /me/notifications/9/read',
        const FakeAnswer(200, {'unread_count': 2}),
      );

      app.push.tap(
        const PushMessage(
          type: 'appointment_update',
          notificationId: 9,
          appointmentId: 5,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(AppointmentScreen), findsOneWidget);
      expect(app.count('GET /me/appointments/5'), 1);
      expect(find.text('Rosary Sisters Hospital'), findsOneWidget);
      expect(app.count('POST /me/notifications/9/read'), 1);
    });

    // found in the real run of Step 8.4: Back returned to the splash screen and stayed there
    testWidgets(
      'a push that started the app: its screen opens above Today, Back goes to Today',
      (tester) async {
        final push = FakePush()
          ..launchTap = const PushMessage(
            type: 'achievement',
            notificationId: 3,
          );
        final app = await openToday(tester, inbox: three, push: push);
        expect(find.byType(StreakBadgesScreen), findsOneWidget);
        expect(app.count('POST /me/notifications/3/read'), 1);

        await tester.tap(find.byTooltip('Back'));
        await tester.pumpAndSettle();

        expect(find.byType(SplashScreen), findsNothing);
        expect(find.byType(TodayTab), findsOneWidget);
      },
    );

    // found in the real run of Step 8.4: pushes that came in the background were missing
    testWidgets(
      'back in the app: an open inbox and the bell read the server again',
      (tester) async {
        var items = [note(1, read: true)];
        final app = await openToday(tester);
        app.backend.serve(
          'GET /me/notifications',
          (_) => FakeAnswer(200, page(items)),
        );
        await openInbox(tester);
        expect(find.text('Time for your evening routine'), findsOneWidget);

        items = [note(2, message: 'Time for your morning routine'), ...items];
        for (final state in [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
        }
        await tester.pumpAndSettle();

        expect(find.text('Time for your morning routine'), findsOneWidget);
        await tester.tap(find.byTooltip('Back'));
        await tester.pumpAndSettle();
        expect(find.byTooltip('Notifications, 1 unread'), findsOneWidget);
      },
    );

    // found in the real run of Step 8.4: a screen reader called the bell "1"
    testWidgets('the bell is named by its tooltip, not by the bare number', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await openToday(tester, inbox: page([note(1)]));

      expect(find.bySemanticsLabel('1'), findsNothing);
      expect(find.byTooltip('Notifications, 1 unread'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('a push arriving while the app is open updates the bell', (
      tester,
    ) async {
      var unread = 0;
      final app = await openToday(tester);
      app.backend.serve(
        'GET /me/notifications',
        (_) => FakeAnswer(200, page([], unread: unread)),
      );

      unread = 1;
      app.push.receive(const PushMessage(type: 'reminder', notificationId: 9));
      await tester.pumpAndSettle();

      expect(find.byTooltip('Notifications, 1 unread'), findsOneWidget);
    });
  });

  group('asking for notifications', () {
    testWidgets(
      'the Today card: "Turn on" asks Android, then the phone is registered',
      (tester) async {
        final push = FakePush()
          ..allowed = false
          ..askAnswer = true
          ..address = 'fcm-address-1-xxxxxxxxxxxxxxxxxxxxxxxx';
        final app = await openToday(tester, push: push);
        expect(find.text('Turn on notifications'), findsOneWidget);
        expect(push.asks, 0); // never asked by surprise

        await tester.tap(find.text('Turn on'));
        await tester.pumpAndSettle();

        expect(push.asks, 1);
        expect(find.text('Turn on notifications'), findsNothing);
        expect(app.count('POST /me/devices'), 1);
      },
    );

    testWidgets('refused: a note with the way to the settings', (tester) async {
      final push = FakePush()
        ..allowed = false
        ..askAnswer = false;
      await openToday(tester, push: push);

      await tester.tap(find.text('Turn on'));
      await tester.pumpAndSettle();
      expect(
        find.text('Notifications are off for SkinCare on this phone.'),
        findsOneWidget,
      );

      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      expect(push.settingsOpened, 1);
    });

    testWidgets('the refused note closes by itself', (tester) async {
      final push = FakePush()
        ..allowed = false
        ..askAnswer = false;
      await openToday(tester, push: push);
      await tester.tap(find.text('Turn on'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();
      expect(
        find.text('Notifications are off for SkinCare on this phone.'),
        findsNothing,
      );
    });

    testWidgets('"Not now" hides the card', (tester) async {
      await openToday(tester, push: FakePush()..allowed = false);

      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();

      expect(find.text('Turn on notifications'), findsNothing);
    });

    testWidgets('allowed already: no card', (tester) async {
      await openToday(tester);
      expect(find.text('Turn on notifications'), findsNothing);
    });

    testWidgets(
      'Reminders: turning a reminder on asks; a card when they are off',
      (tester) async {
        final push = FakePush()
          ..allowed = false
          ..askAnswer = false;
        final app = await openToday(tester, push: push);
        app.backend.on(
          'PATCH /me/reminders',
          FakeAnswer(200, remindersJson(appointments: false)),
        );
        await tester.tap(find.bySemanticsLabel('Profile'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Reminders and forecast'));
        await tester.pumpAndSettle();

        expect(find.text('Notifications are off'), findsOneWidget);
        expect(push.asks, 0);

        app.backend.on('PATCH /me/reminders', FakeAnswer(200, remindersJson()));
        await tester.scrollUntilVisible(
          find.text('Appointment reminders'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(
          find.text('Appointment reminders'),
        ); // on → off: no question
        await tester.pumpAndSettle();
        expect(app.backend.seen.where((r) => r.method == 'PATCH').last.body, {
          'appointment_reminders': false,
        });

        await tester.tap(find.text('Appointment reminders')); // off → on: asks
        await tester.pumpAndSettle();
        expect(push.asks, 1);
      },
    );
  });
}
