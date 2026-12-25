import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/core/auth/profile_gate.dart';
import 'package:skincare/core/auth/session_manager.dart';
import 'package:skincare/core/push/push_channels.dart';
import 'package:skincare/core/push/notification_route.dart';
import 'package:skincare/core/push/push_messaging.dart';
import 'package:skincare/core/push/push_permission.dart';
import 'package:skincare/core/push/push_registrar.dart';
import 'package:skincare/core/push/push_taps.dart';
import 'package:skincare/core/router/app_router.dart';
import 'package:skincare/core/router/routes.dart';

import '../features/auth/auth_test_support.dart';
import '../features/onboarding/onboarding_test.dart' show settle;
import '../support/fake_backend.dart';
import '../support/profile_answers.dart';

const address = 'fcm-address-1-xxxxxxxxxxxxxxxxxxxxxxxx';
const login = TokenPair(accessToken: 'a', refreshToken: 'r', expiresIn: 900);

/// A harness whose phone has a push address, with the device registration answered.
AuthHarness pushHarness({bool allowed = true}) {
  final h = AuthHarness();
  h.push
    ..allowed = allowed
    ..address = address;
  h.backend
    ..on('POST /me/devices', const FakeAnswer(201, {'platform': 'android'}))
    ..on('GET /me/profile', FakeAnswer(200, profileJson()));
  return h;
}

List<Object?> registered(AuthHarness h) => [
  for (final r in h.backend.seen)
    if ('${r.method} ${r.path}' == 'POST /me/devices') r.body,
];

void main() {
  group('the phone\'s address on the server', () {
    test('sent once after sign-in when notifications are allowed', () async {
      final h = pushHarness();
      h.read(pushRegistrarProvider).start();

      await h.session.signIn(login);
      await settle();
      await h.read(pushRegistrarProvider).sync(); // e.g. back in the app

      expect(registered(h), [
        {'fcm_token': address, 'platform': 'android'},
      ]);
    });

    test(
      'not sent while notifications are off, sent once they are allowed',
      () async {
        final h = pushHarness(allowed: false)..push.askAnswer = true;
        h.read(pushRegistrarProvider).start();
        await h.session.signIn(login);
        await settle();
        expect(registered(h), isEmpty);

        expect(await h.read(pushPermissionProvider.notifier).ask(), isTrue);

        expect(registered(h), hasLength(1));
        expect(h.read(pushPermissionProvider).allowed, isTrue);
      },
    );

    test('a new address from Firebase is sent too', () async {
      final h = pushHarness();
      h.read(pushRegistrarProvider).start();
      await h.session.signIn(login);
      await settle();

      h.push.newToken('fcm-address-2-xxxxxxxxxxxxxxxxxxxxxxxx');
      await settle();

      expect(
        [for (final b in registered(h)) (b! as Map)['fcm_token']],
        [address, 'fcm-address-2-xxxxxxxxxxxxxxxxxxxxxxxx'],
      );
    });

    test('a failed sending is tried again at the next sync', () async {
      final h = pushHarness();
      var online = false;
      h.backend.serve(
        'POST /me/devices',
        (_) =>
            online ? const FakeAnswer(201, {}) : const FakeAnswer.unreachable(),
      );
      h.read(pushRegistrarProvider).start();
      await h.session.signIn(login);
      await settle();
      expect(registered(h), hasLength(1)); // tried, offline

      online = true;
      await h.read(pushRegistrarProvider).sync(); // e.g. back in the app
      await h.read(pushRegistrarProvider).sync();

      expect(registered(h), hasLength(2)); // sent again once, then known
    });

    test('signing out deletes the address from Firebase; the next login sends a new one', () async {
      final h = pushHarness();
      h.read(pushRegistrarProvider).start();
      await h.session.signIn(login);
      await settle();

      await h.session.signOutLocally();
      await settle();
      expect(h.push.forgets, 1);
      expect(
        h.push.address,
        isNull,
      ); // the server's next push gets "not registered"

      h.push.address =
          'fcm-address-3-xxxxxxxxxxxxxxxxxxxxxxxx'; // Firebase makes a new one
      await h.session.signIn(login);
      await settle();
      expect(registered(h).last, {
        'fcm_token': 'fcm-address-3-xxxxxxxxxxxxxxxxxxxxxxxx',
        'platform': 'android',
      });
    });

    test('an app started signed out deletes the address too (an offline logout is finished)', () async {
      final h = pushHarness();
      h.read(pushRegistrarProvider).start();

      await h.session.restore(); // nothing saved
      await settle();

      expect(h.session.status, SessionStatus.signedOut);
      expect(h.push.forgets, 1);
      expect(registered(h), isEmpty);
    });
  });

  group('permission', () {
    test('read from Android at start; "off" until allowed', () async {
      final h = pushHarness(allowed: false);
      h.read(pushPermissionProvider);
      await settle();
      expect(h.read(pushPermissionProvider).off, isTrue);
    });

    test('refused: still off, the settings page is the way', () async {
      final h = pushHarness(allowed: false)..push.askAnswer = false;
      final permission = h.read(pushPermissionProvider.notifier);

      expect(await permission.ask(), isFalse);
      await permission.openSettings();

      expect(h.read(pushPermissionProvider).off, isTrue);
      expect(h.push.calls, ['ask', 'settings']);
    });

    test('already allowed: Android is not asked again', () async {
      final h = pushHarness();
      h.read(pushPermissionProvider);
      await settle();

      expect(await h.read(pushPermissionProvider.notifier).ask(), isTrue);
      expect(h.push.asks, 0);
    });

    test('"Not now" hides the card', () {
      final h = pushHarness(allowed: false);
      h.read(pushPermissionProvider.notifier).dismissCard();
      expect(h.read(pushPermissionProvider).cardDismissed, isTrue);
    });
  });

  group('a tapped notification', () {
    PushTapHandler handler(AuthHarness h, List<PushMessage> opened) =>
        PushTapHandler(
          h.session,
          h.read(profileGateProvider),
          h.push,
          open: opened.add,
        );

    const badge = PushMessage(type: 'achievement', notificationId: 12);

    test('opens at once when the app is ready', () async {
      final h = pushHarness();
      await h.session.signIn(login);
      await settle(() => h.read(profileGateProvider).state == GateState.ready);
      final opened = <PushMessage>[];
      await handler(h, opened).start();

      h.push.tap(badge);
      await settle();

      expect(opened, [badge]);
    });

    test(
      'that started the app waits for the saved login and the profile',
      () async {
        final h = pushHarness()..push.launchTap = badge;
        await h.store.saveRefreshToken('r1');
        h.backend.on('POST /auth/refresh', FakeAnswer(200, tokens()));
        final opened = <PushMessage>[];
        await handler(h, opened).start();
        expect(opened, isEmpty); // the login is not read yet

        await h.session.restore();
        await settle(() => opened.isNotEmpty);

        expect(opened, [badge]);
      },
    );

    test(
      'is dropped when nobody is signed in (it was the last account\'s)',
      () async {
        final h = pushHarness()..push.launchTap = badge;
        final opened = <PushMessage>[];
        await handler(h, opened).start();

        await h.session.restore(); // signed out
        await h.session.signIn(login);
        await settle();

        expect(opened, isEmpty);
      },
    );
  });

  test('the push data is read, unknown or missing values never crash', () {
    expect(
      PushMessage.fromData({'type': 'reminder', 'notification_id': '7'}),
      const PushMessage(type: 'reminder', notificationId: 7),
    );
    expect(
      PushMessage.fromData({'notification_id': 'x'}),
      const PushMessage(type: ''),
    );
    expect(
      PushMessage.fromData({
        'type': 'appointment_update',
        'notification_id': '9',
        'appointment_id': '5',
      }),
      const PushMessage(
        type: 'appointment_update',
        notificationId: 9,
        appointmentId: 5,
      ),
    );
    expect(
      PushMessage.fromData({
        'type': 'appointment_update',
        'appointment_id': 'five',
      }).appointmentId,
      isNull,
    );
  });

  test('each kind of notification opens its own screen', () {
    expect(
      notificationTarget('reminder'),
      const NotificationTarget(Routes.today, tab: true),
    );
    expect(
      notificationTarget('weather_alert'),
      const NotificationTarget(Routes.forecast),
    );
    expect(
      notificationTarget('achievement'),
      const NotificationTarget(Routes.streak),
    );
    expect(
      notificationTarget('appointment_update', appointmentId: 5),
      const NotificationTarget('/appointments/view?id=5'),
    );
    // an older reminder without its appointment: the list
    expect(
      notificationTarget('appointment_update'),
      const NotificationTarget(Routes.appointments),
    );
    // a personal event 2 hours before: the Calendar tab (it opens on today, the event's day)
    expect(
      notificationTarget('event_reminder'),
      const NotificationTarget(Routes.calendar, tab: true),
    );
    // a kind this version does not know stays in the inbox
    expect(notificationTarget('news').isInbox, isTrue);
    expect(notificationTarget('').isInbox, isTrue);
    expect(notificationTarget('reminder').isInbox, isFalse);
  });

  test('categories match the server\'s (backend push_service.CHANNELS)', () {
    expect(
      {
        for (final type in [
          'reminder',
          'weather_alert',
          'achievement',
          'appointment_update',
          'event_reminder',
          'new_kind',
        ])
          type: channelFor(type),
      },
      {
        'reminder': 'reminders',
        'weather_alert': 'forecast',
        'achievement': 'achievements',
        'appointment_update': 'appointments',
        'event_reminder': 'appointments',
        'new_kind': 'general',
      },
    );
    expect(pushChannels.map((c) => c.id).toSet(), {
      'reminders',
      'appointments',
      'forecast',
      'achievements',
      'general',
    });
  });
}
