import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Grows by one each time an appointment was added, changed, marked done, cancelled or deleted, so
/// the Calendar (which shows appointments, screen 31) reads its month again. In core because the
/// appointments and the calendar are separate features.
class AppointmentsChangedSignal extends Notifier<int> {
  @override
  int build() => 0;

  void changed() => state++;
}

final appointmentsChangedSignalProvider =
    NotifierProvider<AppointmentsChangedSignal, int>(
      AppointmentsChangedSignal.new,
    );
