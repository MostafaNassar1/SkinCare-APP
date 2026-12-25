import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/device/device_location.dart';
import '../../../core/format/date_text.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/providers.dart';

/// The Profile tab's data: the profile, the allergy names, the reminder settings, the saved
/// location, and deleting the account (backend: app/routes/profile_routes.py). Every text the
/// user reads about their skin (e.g. "Combination") comes from the server.

/// A date without a time (date of birth), sent as "YYYY-MM-DD".
String isoDate(DateTime day) =>
    '${day.year.toString().padLeft(4, '0')}-'
    '${day.month.toString().padLeft(2, '0')}-'
    '${day.day.toString().padLeft(2, '0')}';

class Profile {
  const Profile({
    required this.id,
    required this.fullName,
    required this.email,
    required this.authProvider,
    required this.hasPassword,
    required this.phoneNumber,
    required this.dateOfBirth,
    required this.gender,
    required this.timezone,
    required this.skinType,
    required this.skinTypeLabel,
    required this.skinQuizUpToDate,
    required this.pregnant,
    required this.skinNotes,
  });

  factory Profile.fromJson(Json json) {
    final skin = json['skin'] as Json;
    final birth = json['date_of_birth'] as String?;
    return Profile(
      id: (json['id'] as num).toInt(),
      fullName: json['full_name'] as String,
      email: json['email'] as String,
      authProvider: json['auth_provider'] as String,
      hasPassword: json['has_password'] as bool,
      phoneNumber: json['phone_number'] as String?,
      dateOfBirth: birth == null ? null : DateTime.parse(birth),
      gender: json['gender'] as String?,
      timezone: json['timezone'] as String,
      skinType: skin['skin_type'] as String?,
      skinTypeLabel: skin['skin_type_label'] as String?,
      skinQuizUpToDate: skin['skin_quiz_up_to_date'] as bool,
      pregnant: skin['is_pregnant_or_breastfeeding'] as bool,
      skinNotes: skin['skin_notes'] as String?,
    );
  }

  final int id;
  final String fullName;
  final String email;

  /// How the account was created: "email" or "google".
  final String authProvider;

  /// false = Google-only: "Add a password" instead of "Change password"; deleting the account is
  /// confirmed with Google instead of a password.
  final bool hasPassword;
  final String? phoneNumber;
  final DateTime? dateOfBirth;

  /// male / female / other / prefer_not_to_say, or null.
  final String? gender;

  /// IANA name, kept in step with the phone (ProfileGate).
  final String timezone;

  /// The quiz's code (e.g. "combination") and the word the app shows ("Combination"); null before
  /// the quiz.
  final String? skinType;
  final String? skinTypeLabel;
  final bool skinQuizUpToDate;
  final bool pregnant;
  final String? skinNotes;

  String get initial =>
      fullName.trim().isEmpty ? '?' : fullName.trim()[0].toUpperCase();
}

/// A time of day without a date ("08:00").
class ClockTime {
  const ClockTime(this.hour, this.minute);

  /// "HH:MM" (the server may add seconds).
  factory ClockTime.parse(String text) {
    final parts = text.split(':');
    return ClockTime(int.parse(parts[0]), int.parse(parts[1]));
  }

  final int hour;
  final int minute;

  /// "21:00": what the server receives.
  String get text =>
      '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';

  /// "9:00 PM": what the user reads, the same clock as the AM / PM time sheet (the student's
  /// choice for the reminders too, real phone 2026-12-25).
  String get label => hourMinuteText(hour, minute);

  @override
  bool operator ==(Object other) =>
      other is ClockTime && other.hour == hour && other.minute == minute;

  @override
  int get hashCode => Object.hash(hour, minute);

  @override
  String toString() => text;
}

/// The three switches and the two reminder times (in the user's time zone).
class Reminders {
  const Reminders({
    required this.routine,
    required this.dailyForecast,
    required this.appointments,
    required this.morning,
    required this.evening,
  });

  factory Reminders.fromJson(Json json) => Reminders(
    routine: json['enabled'] as bool,
    dailyForecast: json['daily_forecast'] as bool,
    appointments: json['appointment_reminders'] as bool,
    morning: ClockTime.parse(json['morning_time'] as String),
    evening: ClockTime.parse(json['evening_time'] as String),
  );

  /// Routine reminders (only the steps not done yet).
  final bool routine;

  /// The 11:00 skin forecast.
  final bool dailyForecast;

  /// 24 h and 2 h before a recorded appointment.
  final bool appointments;
  final ClockTime morning;
  final ClockTime evening;

  Reminders copyWith({
    bool? routine,
    bool? dailyForecast,
    bool? appointments,
    ClockTime? morning,
    ClockTime? evening,
  }) => Reminders(
    routine: routine ?? this.routine,
    dailyForecast: dailyForecast ?? this.dailyForecast,
    appointments: appointments ?? this.appointments,
    morning: morning ?? this.morning,
    evening: evening ?? this.evening,
  );
}

/// The saved location is never shown as a place (that would need another online service): only
/// whether one is saved, and when.
class SavedLocation {
  const SavedLocation({required this.saved, required this.updatedAt});

  factory SavedLocation.fromJson(Json json) {
    final updated = json['updated_at'] as String?;
    return SavedLocation(
      saved: json['latitude'] != null && json['longitude'] != null,
      updatedAt: updated == null ? null : DateTime.parse(updated),
    );
  }

  final bool saved;
  final DateTime? updatedAt;
}

class ProfileRepository {
  ProfileRepository(this._api);

  final ApiClient _api;

  Future<Profile> profile() async =>
      _parse('/me/profile', await _api.getMap('/me/profile'), Profile.fromJson);

  /// Sends ONLY the changed fields (null clears an optional one) and returns the saved profile.
  Future<Profile> updateProfile(Map<String, Object?> changes) async => _parse(
    '/me/profile',
    await _api.patch('/me/profile', body: changes),
    Profile.fromJson,
  );

  /// The names of the declared allergies (the row summary, e.g. "Fragrance, Essential Oils").
  Future<List<String>> allergyNames() async => _parse(
    '/me/allergies',
    await _api.getMap('/me/allergies'),
    (json) => [
      for (final ingredient in json['ingredients'] as List)
        (ingredient as Json)['name'] as String,
    ],
  );

  Future<Reminders> reminders() async => _parse(
    '/me/reminders',
    await _api.getMap('/me/reminders'),
    Reminders.fromJson,
  );

  /// Only the given settings change, e.g. {"daily_forecast": false} or {"morning_time": "07:30"}.
  Future<Reminders> updateReminders(Map<String, Object?> changes) async =>
      _parse(
        '/me/reminders',
        await _api.patch('/me/reminders', body: changes),
        Reminders.fromJson,
      );

  Future<SavedLocation> location() async => _parse(
    '/me/location',
    await _api.getMap('/me/location'),
    SavedLocation.fromJson,
  );

  /// The server rounds it to 2 decimals (about 1 km) before saving.
  Future<SavedLocation> saveLocation(double latitude, double longitude) async =>
      _parse(
        '/me/location',
        await _api.put(
          '/me/location',
          // rounded on the phone too (the server rounds again): the precise position, now that
          // the app may have it for the map, never leaves the phone
          body: {
            'latitude': roundedForServer(latitude),
            'longitude': roundedForServer(longitude),
          },
        ),
        SavedLocation.fromJson,
      );

  /// Deletes the account and everything in it, for good. Proof: the password, or (Google-only
  /// accounts) a fresh Google ID token. A wrong proof: 403 `reauthentication_failed`.
  Future<void> deleteAccount({String? password, String? googleIdToken}) =>
      _api.delete(
        '/me',
        body: {'password': ?password, 'google_id_token': ?googleIdToken},
      );

  /// A 200 answer that is not what the server promises: one clear error, never a crash.
  static T _parse<T>(String path, Json? json, T Function(Json) read) {
    try {
      return read(json!);
    } on Object catch (error) {
      if (error is! TypeError && error is! FormatException) rethrow;
      throw ApiException(
        code: ApiException.unexpectedResponse,
        message: 'Something went wrong. Please try again.',
        details: {'path': path},
      );
    }
  }
}

final profileRepositoryProvider = Provider<ProfileRepository>(
  (ref) => ProfileRepository(ref.watch(apiClientProvider)),
);
