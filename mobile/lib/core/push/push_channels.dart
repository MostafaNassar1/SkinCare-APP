/// Android notification categories ("channels"). The user can mute each kind in Android's settings
/// (Settings > Apps > SkinCare > Notifications). The ids MUST match the server's
/// `backend/app/services/push_service.py` CHANNELS; a push naming none uses [general] (also set as
/// Firebase's default in AndroidManifest.xml).
class PushChannel {
  const PushChannel(
    this.id,
    this.name,
    this.description, {
    this.urgent = false,
  });

  final String id;
  final String name;
  final String description;

  /// Pops up on the screen (high importance); the others only appear in the notification list.
  final bool urgent;
}

const pushChannels = [
  PushChannel(
    'reminders',
    'Routine reminders',
    'Morning and evening reminders of the steps not done yet',
    urgent: true,
  ),
  PushChannel(
    'appointments',
    'Appointments and events',
    'Before an appointment (24 hours and 2 hours) or a calendar event (2 hours)',
    urgent: true,
  ),
  PushChannel(
    'forecast',
    'Daily skin forecast',
    'Today\'s weather and what it means for your skin, at 11:00',
  ),
  PushChannel('achievements', 'Badges', 'A new badge earned'),
  PushChannel('general', 'Other', 'Other messages from SkinCare'),
];

/// The category of a notification type (same table as the server).
String channelFor(String type) => switch (type) {
  'reminder' => 'reminders',
  'appointment_update' || 'event_reminder' => 'appointments',
  'weather_alert' => 'forecast',
  'achievement' => 'achievements',
  _ => 'general',
};
