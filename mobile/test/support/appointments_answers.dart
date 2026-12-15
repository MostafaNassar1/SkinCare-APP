/// The server's appointment answers (GET/POST/PATCH /me/appointments...) as the tests use them.
library;

Map<String, Object?> appointmentPlaceJson({
  int id = 40,
  String name = 'Rosary Sisters Hospital',
  String category = 'hospital',
  String? address = 'Gemmayzeh, Beirut',
  String? phone = '+961 1 565 000',
  bool active = true,
}) => {
  'id': id,
  'name': name,
  'category': category,
  'address': address,
  'phone_number': phone,
  'latitude': 33.8938,
  'longitude': 35.5132,
  'is_active': active,
};

/// Default: Thursday 10 December 2026, 16:00 Beirut (14:00 UTC), with Dr. Khoury.
Map<String, Object?> appointmentJson({
  int id = 3,
  String status = 'scheduled',
  String at = '2026-12-10T14:00:00Z',
  String? doctor = 'Dr. Khoury',
  String? notes,
  Map<String, Object?>? place,
  bool noPlace = false,
}) => {
  'id': id,
  'status': status,
  'appointment_at': at,
  'doctor_name': doctor,
  'notes': notes,
  'created_at': '2026-12-01T09:00:00Z',
  'place': noPlace ? null : place ?? appointmentPlaceJson(),
};
