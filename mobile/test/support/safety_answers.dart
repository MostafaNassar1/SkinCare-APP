/// The backend's answers for the safety alerts (screens 39-41), as the real server sends them
/// (backend referral_controller and routine_controller.get_paused_for_safety).
library;

const askMessage =
    'We recommend pausing the treatment steps below until a dermatologist has seen your skin. '
    'Your cleanser, moisturizer and sunscreen go on. If you continue, the products may irritate '
    'the skin.';
const pausedMessage =
    'The treatment steps below are paused. You can continue them at any time.';
const continuedMessage =
    'You chose to continue your treatment steps. You can still pause them.';
const acneReason = 'Acne: the latest results suggest seeing a dermatologist.';
const safetyMessage =
    'These steps are paused because their product is not safe for you. Choose another product, '
    'or remove the step.';
const retinolProblem =
    'Contains Retinol, which is not advised during pregnancy or breastfeeding.';

Map<String, Object?> pausedStepJson(int id, String title) => {
  'id': id,
  'time_of_day': 'evening',
  'title': title,
};

/// The referral. Default: a severe acne just found, not answered yet (the server's question).
Map<String, Object?> referralJson({
  List<String> reasons = const ['acne'],
  String? choice,
  bool? needsChoice,
  List<Map<String, Object?>>? paused,
  String? message,
}) {
  final steps = paused ?? [pausedStepJson(7, 'Acne Treatment')];
  final asks = needsChoice ?? (choice == null && steps.isNotEmpty);
  return {
    'reasons': [
      for (final code in reasons)
        {'code': code, 'message': code == 'acne' ? acneReason : 'Reason $code'},
    ],
    'choice': choice,
    'needs_choice': asks,
    'recommended': 'pause',
    'paused_steps': steps,
    'message':
        message ??
        (asks
            ? askMessage
            : choice == 'pause'
            ? pausedMessage
            : choice == 'continue'
            ? continuedMessage
            : null),
  };
}

/// No referral at all.
Map<String, Object?> noReferralJson() =>
    referralJson(reasons: const [], paused: const [], needsChoice: false);

Map<String, Object?> unsafeStepJson({
  int id = 2,
  int? mappingId = 9,
  String title = 'Retinol',
  String? productName = 'La Roche-Posay Retinol B3 Serum',
  String? imageUrl,
  String reason = 'pregnancy',
  bool canChooseAnother = true,
}) => {
  'id': id,
  'mapping_id': mappingId,
  'time_of_day': 'evening',
  'title': title,
  'product_name': productName,
  'image_url': imageUrl,
  'problems': [
    {
      'reason': reason,
      'ingredient': 'Retinol',
      'message': reason == 'pregnancy'
          ? retinolProblem
          : 'Contains Retinol, which your declared allergies rule out.',
    },
  ],
  'can_choose_another': canChooseAnother,
  'note': canChooseAnother ? null : noOtherProductNote,
};

const noOtherProductNote =
    'None of our products for this step is safe for you now, so remove it.';

Map<String, Object?> pausedForSafetyJson([
  List<Map<String, Object?>> steps = const [],
]) => {'steps': steps, 'message': steps.isEmpty ? null : safetyMessage};
