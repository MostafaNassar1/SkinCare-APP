import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/providers.dart';

/// One message of the inbox (GET /me/notifications), in the server's words.
class AppNotification {
  const AppNotification({
    required this.id,
    required this.type,
    required this.title,
    required this.message,
    required this.isRead,
    required this.sentAt,
    this.appointmentId,
  });

  factory AppNotification.fromJson(Map<String, dynamic> json) {
    final sentAt = DateTime.tryParse(json['sent_at'] as String? ?? '');
    final id = json['id'];
    if (id is! int || sentAt == null || json['message'] is! String) {
      throw unexpectedAnswer;
    }
    return AppNotification(
      id: id,
      type: json['type'] as String? ?? '',
      title: json['title'] as String?,
      message: json['message'] as String,
      isRead: json['is_read'] == true,
      sentAt: sentAt.toLocal(),
      appointmentId: switch (json['appointment_id']) {
        final int id => id,
        _ => null,
      },
    );
  }

  final int id;
  final String type;
  final String? title;
  final String message;
  final bool isRead;
  final DateTime sentAt;

  /// An appointment reminder: the appointment a tap opens (Phase 5 Step 7).
  final int? appointmentId;

  AppNotification read() => AppNotification(
    id: id,
    type: type,
    title: title,
    message: message,
    isRead: true,
    sentAt: sentAt,
    appointmentId: appointmentId,
  );
}

class NotificationsPage {
  const NotificationsPage({
    required this.items,
    required this.unreadCount,
    required this.nextBeforeId,
  });

  final List<AppNotification> items;
  final int unreadCount;

  /// null = no older messages.
  final int? nextBeforeId;
}

const unexpectedAnswer = ApiException(
  code: ApiException.unexpectedResponse,
  message: 'Something went wrong. Please try again.',
);

class NotificationsRepository {
  const NotificationsRepository(this._api);

  final ApiClient _api;

  static const pageSize = 20;

  /// Newest first; [beforeId] loads the next older page.
  Future<NotificationsPage> page({int? beforeId}) async {
    final json = await _api.getMap(
      '/me/notifications',
      query: {'limit': pageSize, 'before_id': beforeId},
    );
    final items = json['notifications'];
    final unread = json['unread_count'];
    if (items is! List || unread is! int) throw unexpectedAnswer;
    return NotificationsPage(
      items: [
        for (final item in items)
          AppNotification.fromJson((item as Map).cast<String, dynamic>()),
      ],
      unreadCount: unread,
      nextBeforeId: json['next_before_id'] as int?,
    );
  }

  /// The number on the bell (one message asked, only the count is used).
  Future<int> unreadCount() async {
    final json = await _api.getMap('/me/notifications', query: {'limit': 1});
    final unread = json['unread_count'];
    if (unread is! int) throw unexpectedAnswer;
    return unread;
  }

  /// Returns the new unread count.
  Future<int> markRead(int id) async =>
      _unread(await _api.post('/me/notifications/$id/read'));

  Future<int> markAllRead() async =>
      _unread(await _api.post('/me/notifications/read-all'));

  int _unread(Map<String, dynamic>? json) {
    final unread = json?['unread_count'];
    if (unread is! int) throw unexpectedAnswer;
    return unread;
  }
}

final notificationsRepositoryProvider = Provider<NotificationsRepository>(
  (ref) => NotificationsRepository(ref.watch(apiClientProvider)),
);
