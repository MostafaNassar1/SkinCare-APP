import 'data/routine_repository.dart';

/// What the routine screens receive when they are opened (go_router `extra`). In their own file
/// so other features can open them (screen 40 opens "choose another product" and the review)
/// without importing the routine screens.

/// Screen 20 for one step.
class ChooseStepArgs {
  const ChooseStepArgs(this.key, this.wizard);

  final StepKey key;

  /// 0-based position in the first-time walk; null = opened from the review (one step only).
  final int? wizard;
}

/// Screen 22, the review.
class ReviewArgs {
  const ReviewArgs({this.leaveOut});

  /// Screen 40's "Remove": this step starts left out; the user sees the routine and saves.
  final StepKey? leaveOut;
}
