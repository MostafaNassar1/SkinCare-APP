import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/providers.dart';
import '../data/notifications_repository.dart';

/// Counts the moments something new may be on the server: a push that arrived while the app was
/// open, or the return to the app. The bell and an open inbox listen to it and read the server
/// again (app.dart adds one each time).
class PushArrivals extends Notifier<int> {
  @override
  int build() => 0;

  void arrived() => state++;
}

final pushArrivalsProvider = NotifierProvider<PushArrivals, int>(
  PushArrivals.new,
);

/// The number on the bell; null until known (or when it could not be read: no number shown).
class UnreadCountController extends Notifier<int?> {
  @override
  int? build() {
    ref.listen(pushArrivalsProvider, (_, _) => refresh());
    Future.microtask(refresh);
    return null;
  }

  Future<void> refresh() async {
    // never asked without a login: the answer would be a 401
    if (!ref.read(sessionProvider).isSignedIn) return;
    try {
      final count = await ref
          .read(notificationsRepositoryProvider)
          .unreadCount();
      if (ref.mounted) state = count;
    } on ApiException {
      // keep the last number: the bell is not worth a message
    }
  }

  void set(int count) => state = count;

  /// A tapped push: the user saw it in Android's list, so it is marked read. Quiet: a failure only
  /// leaves it unread in the inbox.
  Future<void> markPushRead(int notificationId) async {
    try {
      final unread = await ref
          .read(notificationsRepositoryProvider)
          .markRead(notificationId);
      if (ref.mounted) state = unread;
    } on ApiException {
      // shown as unread in the inbox
    }
  }
}

final unreadCountProvider = NotifierProvider<UnreadCountController, int?>(
  UnreadCountController.new,
);

class InboxState {
  const InboxState({
    this.items = const [],
    this.loading = true,
    this.loadingMore = false,
    this.error,
    this.nextBeforeId,
  });

  final List<AppNotification> items;
  final bool loading;
  final bool loadingMore;

  /// The first page could not be read (the screen shows it with "Try again").
  final ApiException? error;
  final int? nextBeforeId;

  bool get hasMore => nextBeforeId != null;
  bool get hasUnread => items.any((n) => !n.isRead);

  InboxState copyWith({
    List<AppNotification>? items,
    bool? loading,
    bool? loadingMore,
    ApiException? error,
    bool clearError = false,
    int? nextBeforeId,
    bool clearNext = false,
  }) => InboxState(
    items: items ?? this.items,
    loading: loading ?? this.loading,
    loadingMore: loadingMore ?? this.loadingMore,
    error: clearError ? null : (error ?? this.error),
    nextBeforeId: clearNext ? null : (nextBeforeId ?? this.nextBeforeId),
  );
}

/// Screen 13: forecasts, badges, reminders and appointments, newest first, older pages on scroll.
class InboxController extends Notifier<InboxState> {
  @override
  InboxState build() {
    ref.listen(pushArrivalsProvider, (_, _) => refresh());
    Future.microtask(load);
    return const InboxState();
  }

  NotificationsRepository get _repository =>
      ref.read(notificationsRepositoryProvider);

  Future<void> load() async {
    state = state.copyWith(loading: true, clearError: true);
    await _readFirstPage(showErrors: true);
  }

  /// Pull to refresh, or a push arrived: the first page again; a failure keeps what is shown.
  Future<void> refresh() => _readFirstPage(showErrors: state.items.isEmpty);

  Future<void> _readFirstPage({required bool showErrors}) async {
    try {
      final page = await _repository.page();
      if (!ref.mounted) return;
      state = InboxState(
        items: page.items,
        loading: false,
        nextBeforeId: page.nextBeforeId,
      );
      ref.read(unreadCountProvider.notifier).set(page.unreadCount);
    } on ApiException catch (failure) {
      if (!ref.mounted) return;
      state = state.copyWith(
        loading: false,
        error: showErrors ? failure : null,
      );
    }
  }

  Future<void> loadMore() async {
    final before = state.nextBeforeId;
    if (before == null || state.loadingMore || state.loading) return;
    state = state.copyWith(loadingMore: true);
    try {
      final page = await _repository.page(beforeId: before);
      if (!ref.mounted) return;
      final known = {for (final n in state.items) n.id};
      state = state.copyWith(
        items: [
          ...state.items,
          ...page.items.where((n) => !known.contains(n.id)),
        ],
        loadingMore: false,
        nextBeforeId: page.nextBeforeId,
        clearNext: page.nextBeforeId == null,
      );
    } on ApiException {
      // scrolling to the end again tries again
      if (ref.mounted) state = state.copyWith(loadingMore: false);
    }
  }

  /// Tapping a message marks it read (at once on screen; the server is told quietly).
  Future<void> open(AppNotification notification) async {
    if (notification.isRead) return;
    _markShown((n) => n.id == notification.id);
    try {
      final unread = await _repository.markRead(notification.id);
      if (ref.mounted) ref.read(unreadCountProvider.notifier).set(unread);
    } on ApiException {
      // still unread on the server: it shows again at the next refresh
    }
  }

  Future<void> markAllRead() async {
    if (!state.hasUnread) return;
    _markShown((_) => true);
    try {
      final unread = await _repository.markAllRead();
      if (ref.mounted) ref.read(unreadCountProvider.notifier).set(unread);
    } on ApiException {
      if (ref.mounted) await refresh();
    }
  }

  void _markShown(bool Function(AppNotification) which) {
    state = state.copyWith(
      items: [for (final n in state.items) which(n) ? n.read() : n],
    );
  }
}

final inboxControllerProvider =
    NotifierProvider.autoDispose<InboxController, InboxState>(
      InboxController.new,
    );

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];
const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// "11:00" today, "Yesterday", "Mon" within the week, "3 Dec" this year, "3 Dec 2025" before.
String sentLabel(DateTime sent, DateTime now) {
  String two(int n) => n.toString().padLeft(2, '0');
  final day = DateTime(sent.year, sent.month, sent.day);
  final today = DateTime(now.year, now.month, now.day);
  final daysAgo = today.difference(day).inHours ~/ 24;
  if (daysAgo <= 0) return '${two(sent.hour)}:${two(sent.minute)}';
  if (daysAgo == 1) return 'Yesterday';
  if (daysAgo < 7) return _weekdays[sent.weekday - 1];
  final date = '${sent.day} ${_months[sent.month - 1]}';
  return sent.year == now.year ? date : '$date ${sent.year}';
}

/// The server's title without its leading emoji ("⏰ Reminder" → "Reminder"): the inbox already
/// shows an icon for the type (deck v2, screen 13). The words stay the server's.
String inboxTitle(AppNotification notification) {
  final title = notification.title ?? '';
  final start = title.runes.toList().indexWhere(_isLetterOrDigit);
  if (start <= 0) return title.trim();
  return String.fromCharCodes(title.runes.skip(start)).trim();
}

bool _isLetterOrDigit(int rune) {
  final c = String.fromCharCode(rune);
  return c.toLowerCase() != c.toUpperCase() || (rune >= 0x30 && rune <= 0x39);
}
