/// The backend's answers for the Today tab (screens 25-30), as the real server sends them.
library;

import 'routine_answers.dart';

Map<String, Object?> achievementJson(
  int id,
  String title, {
  String criteriaType = 'streak_days',
  int criteriaValue = 3,
}) => {
  'id': id,
  'title': title,
  'description': 'Log your routine $criteriaValue days in a row.',
  'icon_url': null,
  'criteria_type': criteriaType,
  'criteria_value': criteriaValue,
};

/// A badge as sent right after it was earned (a tick's or a scan's answer).
Map<String, Object?> newAchievementJson(
  int id,
  String title, {
  String criteriaType = 'streak_days',
  int criteriaValue = 3,
  String? earnedText,
}) => {
  ...achievementJson(
    id,
    title,
    criteriaType: criteriaType,
    criteriaValue: criteriaValue,
  ),
  'earned_text': earnedText,
};

Map<String, Object?> myAchievementJson(
  int id,
  String title, {
  int criteriaValue = 7,
  int progress = 0,
  String? earnedAt,
}) => {
  ...achievementJson(id, title, criteriaValue: criteriaValue),
  'earned': earnedAt != null,
  'earned_at': earnedAt,
  'progress': progress,
};

/// The answer to a tick / untick.
Map<String, Object?> stepLoggedJson(
  Map<String, Object?> day, {
  List<Map<String, Object?>> newAchievements = const [],
}) => {'day': day, 'new_achievements': newAchievements};

Map<String, Object?> streakJson({
  int current = 2,
  int longest = 5,
  bool todayComplete = false,
}) => {
  'current_days': current,
  'longest_days': longest,
  'today_complete': todayComplete,
};

Map<String, Object?> weatherJson({String? sunscreen = 'Wear sunscreen.'}) => {
  'temp_max': 31,
  'temp_min': 22,
  'humidity': 82,
  'uv_index': 8,
  'uv_level': 'very high',
  'wind_max': 14,
  'air_quality': null,
  'air_level': null,
  'conditions': ['hot', 'humid', 'high_uv'],
  'headline': 'Hot, humid and strong sun',
  'tip': 'Blot at midday.',
  'sunscreen': sunscreen,
};

Map<String, Object?> forecastJson({
  bool made = true,
  Map<String, Object?>? weather,
  bool withWeather = true,
  bool hasLocation = true,
}) => {
  'date': '2026-12-07',
  'enabled': true,
  'has_location': hasLocation,
  'forecast': made
      ? {
          'id': 40,
          'type': 'weather_alert',
          'title': "Today's skin forecast",
          'message': 'Humidity 82%: blot at midday.',
          'is_read': false,
          'sent_at': '2026-12-07T09:00:00Z',
        }
      : null,
  'weather': made && withWeather ? (weather ?? weatherJson()) : null,
  'attribution': 'Weather data by Open-Meteo.com',
};

const skinTipsJson = [
  {
    'id': 'sunscreen',
    'title': 'Sunscreen',
    'accent': 'every morning',
    'text': 'Even on cloudy days.',
  },
  {'id': 'gentle', 'title': 'Gentle', 'accent': null, 'text': 'Pat dry.'},
];

/// Today with a cleanser (morning), a retinol night that is PAUSED for a referral, a serum
/// waiting for its product, a moisturizer not scheduled today and an evening cleanser.
Map<String, Object?> todayJson({
  bool cleanseDone = false,
  bool eveningDone = false,
}) => routineDayJson(
  morning: [
    routineStepJson(
      1,
      'morning',
      1,
      'Cleanse',
      product: productJson(11, 'Gentle Gel'),
      done: cleanseDone,
    ),
  ],
  evening: [
    routineStepJson(2, 'evening', 9, 'Retinol', paused: true),
    routineStepJson(3, 'evening', 5, 'Serum', needsProduct: true),
    routineStepJson(4, 'evening', 7, 'Moisturize', scheduled: false),
    routineStepJson(5, 'evening', 1, 'Cleanse', done: eveningDone),
  ],
);
