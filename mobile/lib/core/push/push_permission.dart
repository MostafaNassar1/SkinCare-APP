import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'push_messaging.dart';
import 'push_registrar.dart';

enum PushPermission { unknown, allowed, off }

class PushPermissionState {
  const PushPermissionState({
    this.permission = PushPermission.unknown,
    this.cardDismissed = false,
    this.asking = false,
  });

  final PushPermission permission;

  /// "Not now" on the Today card: hidden until the app starts again.
  final bool cardDismissed;
  final bool asking;

  bool get allowed => permission == PushPermission.allowed;
  bool get off => permission == PushPermission.off;

  PushPermissionState copyWith({
    PushPermission? permission,
    bool? cardDismissed,
    bool? asking,
  }) => PushPermissionState(
    permission: permission ?? this.permission,
    cardDismissed: cardDismissed ?? this.cardDismissed,
    asking: asking ?? this.asking,
  );
}

/// Whether Android may show this app's notifications. Asked only when it is first needed (the
/// student's decision): turning a switch on in Reminders, or the card on Today. Never at start.
class PushPermissionController extends Notifier<PushPermissionState> {
  @override
  PushPermissionState build() {
    Future.microtask(refresh);
    return const PushPermissionState();
  }

  PushMessaging get _push => ref.read(pushMessagingProvider);

  /// Read Android's setting again (at start and when the user comes back to the app, e.g. from
  /// the settings page).
  Future<void> refresh() async {
    final allowed = await _push.isAllowed();
    if (!ref.mounted) return;
    state = state.copyWith(
      permission: allowed ? PushPermission.allowed : PushPermission.off,
    );
    if (allowed) unawaited(ref.read(pushRegistrarProvider).sync());
  }

  /// Android's question (when it can still be asked); true = allowed.
  Future<bool> ask() async {
    if (state.allowed) return true;
    if (state.asking) return false;
    state = state.copyWith(asking: true);
    final allowed = await _push.askPermission();
    if (!ref.mounted) return allowed;
    state = state.copyWith(
      asking: false,
      permission: allowed ? PushPermission.allowed : PushPermission.off,
    );
    if (allowed) await ref.read(pushRegistrarProvider).sync();
    return allowed;
  }

  Future<void> openSettings() => _push.openSettings();

  void dismissCard() => state = state.copyWith(cardDismissed: true);
}

final pushPermissionProvider =
    NotifierProvider<PushPermissionController, PushPermissionState>(
      PushPermissionController.new,
    );
