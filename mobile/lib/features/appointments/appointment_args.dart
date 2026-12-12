import 'data/appointments_repository.dart';

export 'data/appointments_repository.dart' show Appointment, AppointmentPlace;

/// What screen 34 opens with: [appointment] to change, or a new one at [place] (a clinic's
/// "I booked an appointment"; null = "+ Add", the place is chosen on the screen). Here and not in
/// the screens, so the map opens screen 34 without importing it.
class AppointmentArgs {
  const AppointmentArgs({this.appointment, this.place});

  final Appointment? appointment;
  final AppointmentPlace? place;
}
