import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/auth/session_manager.dart';
import 'core/providers.dart';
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

  /// Back in the app (maybe from Android's settings page): permission, address and bell again.
  void _onResume() {
    unawaited(ref.read(pushPermissionProvider.notifier).refresh());
    unawaited(ref.read(pushRegistrarProvider).sync());
    unawaited(ref.read(unreadCountProvider.notifier).refresh());
  }

  /// A tapped push: seen, so read; the inbox opens on top of where the user was. (Phase 5 opens
  /// the matching screen: routine, forecast, badge or appointment.)
  void _openPush(PushMessage message) {
    final id = message.notificationId;
    if (id != null) {
      unawaited(ref.read(unreadCountProvider.notifier).markPushRead(id));
    }
    ref.read(routerProvider).push(Routes.notifications);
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
