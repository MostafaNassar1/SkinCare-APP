import 'dart:async';
import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

import '../theme/app_colors.dart';
import 'push_channels.dart';

/// A notification the user tapped (or one that arrived while the app was open), with the data
/// the server put in it: the inbox id and the type.
class PushMessage {
  const PushMessage({
    required this.type,
    this.notificationId,
    this.appointmentId,
  });

  factory PushMessage.fromData(Map<String, dynamic> data) => PushMessage(
    type: data['type']?.toString() ?? '',
    notificationId: int.tryParse(data['notification_id']?.toString() ?? ''),
    appointmentId: int.tryParse(data['appointment_id']?.toString() ?? ''),
  );

  final String type;
  final int? notificationId;

  /// An appointment reminder: the appointment a tap opens (Phase 5 Step 7).
  final int? appointmentId;

  @override
  bool operator ==(Object other) =>
      other is PushMessage &&
      other.type == type &&
      other.notificationId == notificationId &&
      other.appointmentId == appointmentId;

  @override
  int get hashCode => Object.hash(type, notificationId, appointmentId);
}

/// What the app needs from Firebase Cloud Messaging and Android's notifications. Tests use
/// test/support/fake_push.dart; nothing here is called in tests.
abstract class PushMessaging {
  /// Android lets this app show notifications (Android 13+ asks the user; older phones: yes).
  Future<bool> isAllowed();

  /// Shows Android's question when it can still be asked; true = allowed now. After two "Don't
  /// allow", Android no longer asks: only the app's settings page can change it ([openSettings]).
  Future<bool> askPermission();

  Future<void> openSettings();

  /// This phone's address for pushes (null = Firebase unavailable, e.g. no Google services).
  Future<String?> token();

  /// Firebase replaced the address (rare): the server must learn the new one.
  Stream<String> get tokenRefreshed;

  /// Delete this phone's address: the server's next push to it is answered "not registered" and
  /// the server removes the phone (backend notification_service). Used whenever nobody is signed
  /// in on this phone.
  Future<void> forget();

  /// The user tapped a notification while the app was running or in the background.
  Stream<PushMessage> get tapped;

  /// The tap that started the app, once (null when the app was started normally).
  Future<PushMessage?> takeLaunchTap();

  /// A push that arrived while the app was on screen (Android does not show those by itself, so
  /// it is shown here too).
  Stream<PushMessage> get received;
}

final pushMessagingProvider = Provider<PushMessaging>(
  (ref) => FirebasePushMessaging.instance,
);

/// Uses FCM REGISTRATION TOKENS (getToken / onTokenRefresh / deleteToken). firebase_messaging 17
/// marks them deprecated in favour of register() / unregister(), which give a Firebase Installation
/// ID instead; the backend sends with the FCM v1 `token` field, checked against Google's real
/// answers on 2026-12-06. The old calls still work; moving to installation IDs (app AND server
/// together) is future work.
class FirebasePushMessaging implements PushMessaging {
  FirebasePushMessaging._();

  static final instance = FirebasePushMessaging._();

  final _local = FlutterLocalNotificationsPlugin();
  final _tapped = StreamController<PushMessage>.broadcast();
  final _received = StreamController<PushMessage>.broadcast();
  bool _ready = false;
  bool _launchTapTaken = false;

  /// Called once in main() before the app starts. Never throws: without Firebase (no Google
  /// services, no google-services.json) the app works, only without pushes.
  Future<void> start() async {
    try {
      await Firebase.initializeApp();
      await _local.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@drawable/ic_notification'),
        ),
        onDidReceiveNotificationResponse: (response) =>
            _tapped.add(_fromPayload(response.payload)),
      );
      final android = _local
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      for (final channel in pushChannels) {
        await android?.createNotificationChannel(
          AndroidNotificationChannel(
            channel.id,
            channel.name,
            description: channel.description,
            importance: channel.urgent
                ? Importance.high
                : Importance.defaultImportance,
          ),
        );
      }
      FirebaseMessaging.onMessage.listen(_showWhileOpen);
      FirebaseMessaging.onMessageOpenedApp.listen(
        (message) => _tapped.add(PushMessage.fromData(message.data)),
      );
      _ready = true;
    } on Exception catch (error) {
      debugPrint('Push notifications are unavailable: $error');
    }
  }

  Future<void> _showWhileOpen(RemoteMessage message) async {
    final push = PushMessage.fromData(message.data);
    _received.add(push);
    final notification = message.notification;
    if (notification == null) return;
    final channelId = channelFor(push.type);
    final channel = pushChannels.firstWhere((c) => c.id == channelId);
    await _local.show(
      id: push.notificationId ?? message.hashCode,
      title: notification.title,
      body: notification.body,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          channel.id,
          channel.name,
          channelDescription: channel.description,
          importance: channel.urgent
              ? Importance.high
              : Importance.defaultImportance,
          priority: channel.urgent ? Priority.high : Priority.defaultPriority,
          icon: '@drawable/ic_notification',
          color: AppColors.teal,
          styleInformation: BigTextStyleInformation(notification.body ?? ''),
        ),
      ),
      payload: jsonEncode(message.data),
    );
  }

  PushMessage _fromPayload(String? payload) {
    try {
      return PushMessage.fromData(
        (jsonDecode(payload ?? '{}') as Map).cast<String, dynamic>(),
      );
    } on Object {
      return const PushMessage(type: '');
    }
  }

  @override
  Future<bool> isAllowed() async {
    if (!_ready) return false;
    try {
      final settings = await FirebaseMessaging.instance
          .getNotificationSettings();
      return settings.authorizationStatus == AuthorizationStatus.authorized;
    } on Exception {
      return false;
    }
  }

  @override
  Future<bool> askPermission() async {
    if (!_ready) return false;
    try {
      final settings = await FirebaseMessaging.instance.requestPermission();
      return settings.authorizationStatus == AuthorizationStatus.authorized;
    } on Exception {
      return false;
    }
  }

  // the app's own settings page (Notifications is one tap away); geolocator already offers it
  @override
  Future<void> openSettings() => Geolocator.openAppSettings();

  @override
  Future<String?> token() async {
    if (!_ready) return null;
    try {
      // ignore: deprecated_member_use (registration tokens on purpose, see the class comment)
      return await FirebaseMessaging.instance.getToken();
    } on Exception {
      return null; // offline: tried again at the next start or return to the app
    }
  }

  @override
  Stream<String> get tokenRefreshed => _ready
      // ignore: deprecated_member_use (see the class comment)
      ? FirebaseMessaging.instance.onTokenRefresh
      : const Stream.empty();

  @override
  Future<void> forget() async {
    if (!_ready) return;
    try {
      // ignore: deprecated_member_use (see the class comment)
      await FirebaseMessaging.instance.deleteToken();
    } on Exception {
      // offline: tried again the next time the app starts signed out
    }
  }

  @override
  Stream<PushMessage> get tapped => _tapped.stream;

  @override
  Future<PushMessage?> takeLaunchTap() async {
    if (!_ready || _launchTapTaken) return null;
    _launchTapTaken = true;
    try {
      final message = await FirebaseMessaging.instance.getInitialMessage();
      if (message != null) return PushMessage.fromData(message.data);
      final launch = await _local.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp ?? false) {
        return _fromPayload(launch!.notificationResponse?.payload);
      }
    } on Exception {
      // started normally
    }
    return null;
  }

  @override
  Stream<PushMessage> get received => _received.stream;
}
