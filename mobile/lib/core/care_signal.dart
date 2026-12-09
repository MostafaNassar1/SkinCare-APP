import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Grows by one each time something may have changed today's routine or its safety alerts on the
/// server: a routine saved, a referral answered, the skin quiz sent, a pregnancy or allergy answer
/// saved. Each of these can pause or resume steps (backend referral_service and
/// routine_safety_service), so Today and its alerts read everything again.
///
/// In core because several features change these answers (onboarding, profile, routine, safety)
/// and one feature never imports another's screens.
class CareChangedSignal extends Notifier<int> {
  @override
  int build() => 0;

  void changed() => state++;
}

final careChangedSignalProvider = NotifierProvider<CareChangedSignal, int>(
  CareChangedSignal.new,
);
