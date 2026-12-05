import 'fake_backend.dart';

/// The Profile tab's answers in the server's format (ProfileOut, RemindersOut...), shared by
/// the profile tests and the whole-app tests.

/// GET /me/profile as the server sends it (ProfileOut).
Map<String, Object?> profileJson({
  String name = 'Aya Haddad',
  String? phone = '+961 70 123 456',
  String? birth = '2003-03-14',
  String? gender = 'female',
  String timezone = 'Asia/Beirut',
  bool hasPassword = true,
  String provider = 'email',
  bool pregnant = false,
  String? notes,
  bool quizUpToDate = true,
}) => {
  'id': 7,
  'full_name': name,
  'email': 'aya@example.com',
  'email_verified': true,
  'auth_provider': provider,
  'has_password': hasPassword,
  'phone_number': phone,
  'date_of_birth': birth,
  'gender': gender,
  'timezone': timezone,
  'profile_picture_url': null,
  'created_at': '2026-12-01T10:00:00Z',
  'skin': {
    'skin_type': 'combination',
    'skin_type_label': 'Combination',
    'fitzpatrick_scale': 3,
    'skin_quiz_completed_at': '2026-12-04T10:00:00Z',
    'skin_quiz_up_to_date': quizUpToDate,
    'is_pregnant_or_breastfeeding': pregnant,
    'skin_notes': notes,
  },
};

Map<String, Object?> remindersJson({
  bool routine = true,
  bool forecast = true,
  bool appointments = true,
  String morning = '08:00',
  String evening = '21:00',
}) => {
  'enabled': routine,
  'daily_forecast': forecast,
  'appointment_reminders': appointments,
  'morning_time': morning,
  'evening_time': evening,
};

const allergiesJson = {
  'ingredients': [
    {'id': 2, 'name': 'Fragrance', 'kind': 'allergen'},
    {'id': 5, 'name': 'Essential Oils', 'kind': 'allergen'},
  ],
  'other_allergies_notes': null,
};

const noLocation = {'latitude': null, 'longitude': null, 'updated_at': null};
const savedLocation = {
  'latitude': '33.89',
  'longitude': '35.50',
  'updated_at': '2026-12-05T09:00:00Z',
};

/// Everything the Profile tab reads, so a test can open it.
void serveProfileTab(FakeBackend backend, {Map<String, Object?>? profile}) {
  backend
    ..on('GET /me/profile', FakeAnswer(200, profile ?? profileJson()))
    ..on('GET /me/allergies', const FakeAnswer(200, allergiesJson))
    ..on('GET /me/reminders', FakeAnswer(200, remindersJson()))
    ..on('GET /me/location', const FakeAnswer(200, noLocation));
}
