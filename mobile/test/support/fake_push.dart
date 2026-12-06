import 'dart:async';

import 'package:skincare/core/push/push_messaging.dart';

/// Firebase and Android's notifications, played by the test. By default notifications are allowed
/// and there is no address ([address] null), so screens without push code see no change and nothing
/// is registered; push tests set [address], [allowed] and [askAnswer].
class FakePush implements PushMessaging {
  bool allowed = true;

  /// What Android's question answers (null = keep [allowed] as it is).
  bool? askAnswer;
  String? address;
  PushMessage? launchTap;

  int asks = 0;
  int settingsOpened = 0;
  int forgets = 0;
  final List<String> calls = [];

  final _tapped = StreamController<PushMessage>.broadcast();
  final _received = StreamController<PushMessage>.broadcast();
  final _tokens = StreamController<String>.broadcast();

  void tap(PushMessage message) => _tapped.add(message);
  void receive(PushMessage message) => _received.add(message);

  /// Firebase gives the phone a new address.
  void newToken(String value) {
    address = value;
    _tokens.add(value);
  }

  @override
  Future<bool> isAllowed() async => allowed;

  @override
  Future<bool> askPermission() async {
    asks += 1;
    calls.add('ask');
    if (askAnswer != null) allowed = askAnswer!;
    return allowed;
  }

  @override
  Future<void> openSettings() async {
    settingsOpened += 1;
    calls.add('settings');
  }

  @override
  Future<String?> token() async => address;

  @override
  Stream<String> get tokenRefreshed => _tokens.stream;

  @override
  Future<void> forget() async {
    forgets += 1;
    calls.add('forget');
    address = null;
  }

  @override
  Stream<PushMessage> get tapped => _tapped.stream;

  @override
  Future<PushMessage?> takeLaunchTap() async {
    final tap = launchTap;
    launchTap = null;
    return tap;
  }

  @override
  Stream<PushMessage> get received => _received.stream;
}
