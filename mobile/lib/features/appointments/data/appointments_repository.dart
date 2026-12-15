import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/format/date_text.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/providers.dart';

/// The appointment tracker (screens 33, 34, 38 of deck v2): REAL appointments the user booked by
/// phone, recorded so the server can remind them 24 hours and 2 hours before. There is no booking
/// in the app (no partner clinics: CLAUDE.md, Step 10).
///
/// Times: these endpoints send an aware time in any offset (e.g. UTC), so the app shows it in the
/// phone's local time, and sends a time picked on the phone with the phone's offset for that date
/// ([withOffset]). The profile's zone follows the phone's, so the server's reminders agree.

/// The clinic, doctor or hospital of an appointment.
class AppointmentPlace {
  const AppointmentPlace({
    required this.id,
    required this.name,
    required this.category,
    required this.latitude,
    required this.longitude,
    this.address,
    this.phoneNumber,
    this.isActive = true,
  });

  factory AppointmentPlace.fromJson(Json json) => AppointmentPlace(
    id: (json['id'] as num).toInt(),
    name: json['name'] as String,
    category: json['category'] as String,
    address: _text(json['address']),
    phoneNumber: _text(json['phone_number']),
    latitude: (json['latitude'] as num).toDouble(),
    longitude: (json['longitude'] as num).toDouble(),
    isActive: json['is_active'] as bool? ?? true,
  );

  final int id;
  final String name;

  /// clinic, doctor or hospital (the server refuses pharmacies).
  final String category;
  final String? address;

  /// For "Call to reschedule" (OpenStreetMap's text: may hold several numbers).
  final String? phoneNumber;
  final double latitude;
  final double longitude;

  /// False when the place has since disappeared from the map data.
  final bool isActive;
}

class Appointment {
  const Appointment({
    required this.id,
    required this.status,
    required this.at,
    this.place,
    this.doctorName,
    this.notes,
  });

  factory Appointment.fromJson(Json json) => Appointment(
    id: (json['id'] as num).toInt(),
    status: json['status'] as String,
    at: DateTime.parse(json['appointment_at'] as String).toLocal(),
    doctorName: _text(json['doctor_name']),
    notes: _text(json['notes']),
    place: switch (json['place']) {
      final Json place => AppointmentPlace.fromJson(place),
      _ => null,
    },
  );

  final int id;

  /// scheduled, completed or cancelled (an unknown status is shown as closed, never changed).
  final String status;

  /// In the phone's local time.
  final DateTime at;
  final String? doctorName;
  final String? notes;

  /// The clinic, doctor or hospital from the map; null when none was chosen (optional: the
  /// user's own doctor is often not on the map).
  final AppointmentPlace? place;

  /// What the appointment is called: the place, else the doctor, else just "Appointment".
  String get title => place?.name ?? doctorName ?? 'Appointment';

  bool get isScheduled => status == 'scheduled';
  bool get isCompleted => status == 'completed';
  bool get isCancelled => status == 'cancelled';

  /// Still scheduled but its time passed: "Did you go?" (the server lets it be marked done only
  /// now, 409 appointment_not_yet before).
  bool waitingForAnswer(DateTime now) => isScheduled && !at.isAfter(now);
}

/// What the user chose on screen 34.
class AppointmentDraft {
  const AppointmentDraft({
    required this.at,
    this.placeId,
    this.doctorName,
    this.notes,
  });

  /// Null = no place on the map (optional).
  final int? placeId;

  /// A wall-clock time on the phone.
  final DateTime at;
  final String? doctorName;
  final String? notes;
}

/// Upcoming = still scheduled and in the future (soonest first); past = passed, done or
/// cancelled (most recent first): the server's own split.
enum AppointmentList { upcoming, past }

class AppointmentsRepository {
  const AppointmentsRepository(this._api);

  final ApiClient _api;

  static const _path = '/me/appointments';

  Future<List<Appointment>> list(AppointmentList which) async {
    final answer = await _api.getList(_path, query: {'when': which.name});
    try {
      return [for (final item in answer) Appointment.fromJson(item! as Json)];
    } on TypeError {
      throw _unexpected(_path);
    } on FormatException {
      throw _unexpected(_path);
    }
  }

  Future<Appointment> get(int id) async =>
      _parse('$_path/$id', await _api.getMap('$_path/$id'));

  Future<Appointment> create(AppointmentDraft draft) async => _parse(
    _path,
    await _api.post(
      _path,
      body: {
        'place_id': draft.placeId,
        'appointment_at': withOffset(draft.at),
        'doctor_name': _clean(draft.doctorName),
        'notes': _clean(draft.notes),
      },
    ),
  );

  /// Sends ONLY what changed from [before] (empty doctor or notes = null clears them). The place
  /// cannot change (the server's change has no place: delete and record again). Nothing changed =
  /// no request, [before] is returned.
  Future<Appointment> update(Appointment before, AppointmentDraft draft) async {
    final body = <String, Object?>{
      if (!_sameMinute(draft.at, before.at))
        'appointment_at': withOffset(draft.at),
      if (_clean(draft.doctorName) != before.doctorName)
        'doctor_name': _clean(draft.doctorName),
      if (_clean(draft.notes) != before.notes) 'notes': _clean(draft.notes),
    };
    if (body.isEmpty) return before;
    final path = '$_path/${before.id}';
    return _parse(path, await _api.patch(path, body: body));
  }

  /// "I went": only once its time passed (409 appointment_not_yet before).
  Future<Appointment> complete(int id) async {
    final path = '$_path/$id/complete';
    return _parse(path, await _api.post(path));
  }

  /// "Cancel appointment" (or "I didn't go").
  Future<Appointment> cancel(int id) async {
    final path = '$_path/$id/cancel';
    return _parse(path, await _api.post(path));
  }

  /// A wrong entry: gone for good (its reminders too).
  Future<void> delete(int id) async {
    await _api.delete('$_path/$id');
  }

  static bool _sameMinute(DateTime a, DateTime b) =>
      a.year == b.year &&
      a.month == b.month &&
      a.day == b.day &&
      a.hour == b.hour &&
      a.minute == b.minute;

  static String? _clean(String? text) {
    final trimmed = text?.trim() ?? '';
    return trimmed.isEmpty ? null : trimmed;
  }

  static Appointment _parse(String path, Json? json) {
    try {
      return Appointment.fromJson(json!);
    } on TypeError {
      throw _unexpected(path);
    } on FormatException {
      throw _unexpected(path);
    }
  }

  static ApiException _unexpected(String path) => ApiException(
    code: ApiException.unexpectedResponse,
    message: 'Something went wrong. Please try again.',
    details: {'path': path},
  );
}

String? _text(Object? value) {
  final text = (value as String?)?.trim() ?? '';
  return text.isEmpty ? null : text;
}

final appointmentsRepositoryProvider = Provider<AppointmentsRepository>(
  (ref) => AppointmentsRepository(ref.watch(apiClientProvider)),
);
