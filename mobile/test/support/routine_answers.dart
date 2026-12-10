/// The backend's answers for the recommendations and the routine, in its exact JSON shapes
/// (app/schemas/recommendation.py and routine.py). Shared by the routine tests.
library;

Map<String, Object?> productJson(
  int id,
  String name, {
  String brand = 'CeraVe',
  bool topPick = false,
  List<String> keyIngredients = const [],
}) => {
  'id': id,
  'brand': brand,
  'name': name,
  'image_url': null,
  'directions': 'Apply to clean skin.',
  'where_to_buy': {
    'label': 'Available in pharmacies',
    'nearby_pharmacies_path': '/places/nearby?type=pharmacies',
  },
  'key_ingredients': keyIngredients,
  'top_pick': topPick,
};

Map<String, Object?> recommendedStepJson(
  String timeOfDay,
  int mappingId,
  String title, {
  String category = 'treat',
  List<String> days = const ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'],
  List<String> concerns = const [],
  required List<Map<String, Object?>> products,
}) => {
  'time_of_day': timeOfDay,
  'mapping_id': mappingId,
  'step_category': category,
  'title': title,
  'product_type': '$title product',
  'description': null,
  'days': days,
  'concerns': concerns,
  'products': [
    for (final (i, product) in products.indexed)
      {...product, 'top_pick': i == 0},
  ],
};

Map<String, Object?> concernJson(
  String name,
  String displayName,
  String severity, {
  List<String> sources = const ['quiz'],
}) => {
  'name': name,
  'display_name': displayName,
  'severity': severity,
  'sources': sources,
  'about': '$displayName is a visible concern.',
  'routine_focus': 'The routine calms $name.',
  'expect': 'Give it 6-8 weeks.',
  'advice': null,
};

/// Morning cleanse (1), evening cleanse (1), an acne treatment (5, evening) and a retinol night
/// step (9, Mon/Wed/Fri).
Map<String, Object?> recommendationsJson({
  List<Map<String, Object?>>? steps,
  List<Map<String, Object?>> skipped = const [],
  List<String> seeDermatologist = const [],
  String? changingSpotWarning,
}) => {
  'concerns': [
    concernJson('acne', 'Acne', 'mild', sources: ['photo']),
    concernJson('oiliness', 'Oiliness', 'mild', sources: ['photo', 'quiz']),
  ],
  'steps':
      steps ??
      [
        recommendedStepJson(
          'morning',
          1,
          'Cleanse',
          category: 'cleanse',
          products: [
            productJson(11, 'Foaming Cleanser'),
            productJson(12, 'Gentle Gel'),
          ],
        ),
        recommendedStepJson(
          'evening',
          1,
          'Cleanse',
          category: 'cleanse',
          products: [productJson(11, 'Foaming Cleanser')],
        ),
        recommendedStepJson(
          'evening',
          5,
          'Acne Treatment',
          concerns: ['acne'],
          products: [
            productJson(51, 'Effaclar Duo+M', brand: 'La Roche-Posay'),
            productJson(52, 'Blemish Control Gel'),
          ],
        ),
        recommendedStepJson(
          'evening',
          9,
          'Anti-Aging Treatment',
          days: ['mon', 'wed', 'fri'],
          concerns: ['wrinkles'],
          products: [productJson(91, 'Retinol Serum')],
        ),
      ],
  'skipped': skipped,
  'see_dermatologist': seeDermatologist,
  'changing_spot_warning': changingSpotWarning,
  'disclaimer': 'Not medical advice.',
};

Map<String, Object?> routineStepJson(
  int id,
  String timeOfDay,
  int? mappingId,
  String title, {
  Map<String, Object?>? product,
  String? ownProductName,
  List<Map<String, Object?>> ownIngredients = const [],
  List<String> days = const ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'],
  bool needsProduct = false,
  bool done = false,
  bool? scheduled,
  bool paused = false,
  String? pauseReason,
  String category = 'treat',
}) => {
  'id': id,
  'mapping_id': mappingId,
  'time_of_day': timeOfDay,
  'step_order': id,
  'step_category': category,
  'title': title,
  'description': null,
  'product_type': '$title product',
  'ingredient': null,
  'recommended_concentration': null,
  'days': days,
  'scheduled': scheduled ?? (!needsProduct && !paused),
  'product': product,
  'own_product_name': ownProductName,
  'own_product_ingredients': ownIngredients,
  'needs_product': needsProduct,
  'paused': paused,
  'pause_reason': paused ? (pauseReason ?? 'referral') : null,
  'done': done,
};

Map<String, Object?> routineDayJson({
  List<Map<String, Object?>> morning = const [],
  List<Map<String, Object?>> evening = const [],
  int routineId = 1,
}) {
  final scheduled = [
    ...morning,
    ...evening,
  ].where((s) => s['scheduled'] == true).toList();
  final done = scheduled.where((s) => s['done'] == true).length;
  return {
    'date': '2026-12-07',
    'is_today': true,
    'can_log': true,
    'routine_id': routineId,
    'morning': morning,
    'evening': evening,
    'scheduled_count': scheduled.length,
    'done_count': done,
    'complete': scheduled.isNotEmpty && done == scheduled.length,
  };
}

Map<String, Object?> routineSavedJson(
  Map<String, Object?> day, {
  List<Map<String, Object?>> warnings = const [],
  List<Map<String, Object?>> keptApart = const [],
}) => {'day': day, 'warnings': warnings, 'kept_apart': keptApart};

/// One entry of the save answer's `kept_apart` (a step the server moved to other days).
Map<String, Object?> keptApartJson({
  String stepTitle = 'Acne Treatment',
  String productName = 'CeraVe Blemish Control Gel',
  List<String> days = const ['tue', 'thu', 'sat', 'sun'],
  String message =
      'CeraVe Blemish Control Gel is on Tuesday, Thursday, Saturday and Sunday: never on the '
      'same evening as Night Glow Retinol Cream. Together they are too strong for your '
      'skin and can make it red, dry and sore.',
}) => {
  'time_of_day': 'evening',
  'step_title': stepTitle,
  'product_name': productName,
  'days': days,
  'apart_from': ['Night Glow Retinol Cream'],
  'reason': 'Together they are too strong for your skin and can make it red, dry and sore.',
  'message': message,
};

/// The backend's 404 when the user has no routine yet.
const noRoutineError = {
  'error': {
    'code': 'no_routine',
    'message':
        'No routine yet. Take the skin quiz or a scan, then save your routine.',
    'details': null,
  },
};
