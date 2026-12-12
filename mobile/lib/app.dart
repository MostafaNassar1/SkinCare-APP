import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/auth/session_manager.dart';
import 'core/providers.dart';
import 'core/push/notification_route.dart';
import 'core/push/push_messaging.dart';
import 'core/push/push_permission.dart';
import 'core/push/push_registrar.dart';
import 'core/push/push_taps.dart';
import 'core/router/app_router.dart';
import 'core/router/routes.dart';
import 'core/theme/app_theme.dart';
import 'features/notifications/controllers/notifications_controllers.dart';

/// The root widget: the theme, the router that decides the first screen, and the push
/// notifications (phone registered with the server, taps opened, return to the app noticed).
class SkinCareApp extends ConsumerStatefulWidget {
  const SkinCareApp({super.key});

  @override
  ConsumerState<SkinCareApp> createState() => _SkinCareAppState();
}

class _SkinCareAppState extends ConsumerState<SkinCareApp> {
  late final SessionManager _session = ref.read(sessionProvider);
  late final PushTapHandler _taps;
  late final AppLifecycleListener _lifecycle;
  StreamSubscription<PushMessage>? _received;
  SessionStatus? _lastStatus;

  @override
  void initState() {
    super.initState();
    // read the saved login once; the splash screen shows until it is known
    _session.restore();
    final push = ref.read(pushMessagingProvider);
    ref.read(pushRegistrarProvider).start();
    _taps = PushTapHandler(
      _session,
      ref.read(profileGateProvider),
      push,
      open: _openPush,
    );
    unawaited(_taps.start());
    _received = push.received.listen(
      (_) => ref.read(pushArrivalsProvider.notifier).arrived(),
    );
    _session.addListener(_onSession);
    _lifecycle = AppLifecycleListener(onResume: _onResume);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _session.removeListener(_onSession);
    unawaited(_received?.cancel());
    _taps.dispose();
    super.dispose();
  }

  /// Another account may sign in next: the bell must not show the last one's number.
  void _onSession() {
    final status = _session.status;
    if (status == _lastStatus) return;
    _lastStatus = status;
    if (status == SessionStatus.signedOut) ref.invalidate(unreadCountProvider);
  }

  /// Back in the app (maybe from Android's settings page): permission and address again; the bell
  /// and an open inbox read the server again, as for a push (pushes that came while the app was in
  /// the background are only in the tray; found in the real run of Step 8.4).
  void _onResume() {
    unawaited(ref.read(pushPermissionProvider.notifier).refresh());
    unawaited(ref.read(pushRegistrarProvider).sync());
    ref.read(pushArrivalsProvider.notifier).arrived();
  }

  /// A tapped push: seen, so read; its screen opens (Phase 5 Step 7, [notificationTarget]): Today
  /// for a routine reminder, the forecast, the badges, the appointment; the inbox for a kind the
  /// app does not know.
  void _openPush(PushMessage message) {
    final id = message.notificationId;
    if (id != null) {
      unawaited(ref.read(unreadCountProvider.notifier).markPushRead(id));
    }
    _openOnTabs(
      notificationTarget(message.type, appointmentId: message.appointmentId),
    );
  }

  /// Opens [target]: a page above the tabs, or the tab itself (Today). A tap that STARTED the app arrives while the splash screen is
  /// still shown (the router moves to Today just after); opened there, Back would return to the
  /// splash and stay (a pop is never redirected; found in the real run of Step 8.4). So it waits
  /// until the router has left the pages a ready user never stays on.
  void _openOnTabs(NotificationTarget target) {
    final router = ref.read(routerProvider);
    final gate = ref.read(profileGateProvider);
    bool settled() =>
        appRedirect(
          router.routerDelegate.currentConfiguration.uri.path,
          _session.status,
          gate.state,
        ) ==
        null;
    void open() => target.tab
        ? router.go(target.path)
        : unawaited(router.push(target.path));
    if (settled()) {
      open();
      return;
    }
    void moved() {
      if (!settled()) return;
      router.routerDelegate.removeListener(moved);
      open();
    }

    router.routerDelegate.addListener(moved);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'SkinCare',
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      routerConfig: ref.watch(routerProvider),
    );
  }
}
