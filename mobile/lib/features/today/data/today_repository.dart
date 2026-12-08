import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/providers.dart';
import '../../routine/data/routine_repository.dart';

/// What the Today tab shows besides the routine itself: the streak and badges (screen 28), the
/// daily skin forecast (29) and the general skin tips (30). Every text comes from the server.

/// Complete days in a row (a day counts when every step planned for it is done).
class Streak {
  const Streak({
    required this.current,
    required this.longest,
    required this.todayComplete,
  });

  factory Streak.fromJson(Json json) => Streak(
    current: (json['current_days'] as num).toInt(),
    longest: (json['longest_days'] as num).toInt(),
    todayComplete: json['today_complete'] as bool,
  );

  /// Up to today, or up to yesterday while today is not finished yet.
  final int current;
  final int longest;
  final bool todayComplete;
}

/// A badge with the user's progress towards it.
class MyAchievement {
  const MyAchievement({
    required this.achievement,
    required this.earned,
    required this.earnedAt,
    required this.progress,
  });

  factory MyAchievement.fromJson(Json json) => MyAchievement(
    achievement: Achievement.fromJson(json),
    earned: json['earned'] as bool,
    earnedAt: json['earned_at'] == null
        ? null
        : DateTime.parse(json['earned_at'] as String),
    progress: (json['progress'] as num).toInt(),
  );

  final Achievement achievement;
  final bool earned;
  final DateTime? earnedAt;

  /// Towards [Achievement.criteriaValue], e.g. 4 of 7 (equal to it once earned).
  final int progress;

  /// 0..1 for a progress bar (never above 1, never below 0).
  double get share => achievement.criteriaValue <= 0
      ? 0
      : (progress / achievement.criteriaValue).clamp(0, 1).toDouble();
}

/// Today's weather and what it means for the skin, as the server worked it out at 11:00.
class ForecastWeather {
  const ForecastWeather({
    required this.tempMax,
    required this.tempMin,
    required this.humidity,
    required this.uvIndex,
    required this.uvLevel,
    required this.windMax,
    required this.airQuality,
    required this.airLevel,
    required this.conditions,
    required this.headline,
    required this.tip,
    required this.sunscreen,
  });

  factory ForecastWeather.fromJson(Json json) => ForecastWeather(
    tempMax: (json['temp_max'] as num).toInt(),
    tempMin: (json['temp_min'] as num).toInt(),
    humidity: (json['humidity'] as num).toInt(),
    uvIndex: (json['uv_index'] as num).toInt(),
    uvLevel: json['uv_level'] as String,
    windMax: (json['wind_max'] as num).toInt(),
    airQuality: (json['air_quality'] as num?)?.toInt(),
    airLevel: json['air_level'] as String?,
    conditions: [for (final c in json['conditions'] as List) c as String],
    headline: json['headline'] as String,
    tip: json['tip'] as String,
    sunscreen: json['sunscreen'] as String?,
  );

  /// °C.
  final int tempMax;
  final int tempMin;

  /// %.
  final int humidity;
  final int uvIndex;

  /// WHO words: low / moderate / high / very high / extreme.
  final String uvLevel;

  /// km/h.
  final int windMax;

  /// European air quality index; null when that service did not answer.
  final int? airQuality;

  /// good / fair / moderate / poor / very poor / extremely poor.
  final String? airLevel;
  final List<String> conditions;

  /// e.g. "Humid and strong sun".
  final String headline;

  /// The advice for this user's skin.
  final String tip;

  /// The sunscreen line (UV 3 or more), when the tip is not already about the sun.
  final String? sunscreen;
}

/// Today's forecast message (the one the 11:00 push carried).
class ForecastNote {
  const ForecastNote({
    required this.id,
    required this.title,
    required this.message,
  });

  factory ForecastNote.fromJson(Json json) => ForecastNote(
    id: (json['id'] as num).toInt(),
    title: json['title'] as String?,
    message: json['message'] as String,
  );

  final int id;
  final String? title;
  final String message;
}

class SkinForecast {
  const SkinForecast({
    required this.date,
    required this.enabled,
    required this.hasLocation,
    required this.note,
    required this.weather,
    required this.attribution,
  });

  factory SkinForecast.fromJson(Json json) => SkinForecast(
    date: DateTime.parse(json['date'] as String),
    enabled: json['enabled'] as bool,
    hasLocation: json['has_location'] as bool,
    note: json['forecast'] == null
        ? null
        : ForecastNote.fromJson(json['forecast'] as Json),
    weather: json['weather'] == null
        ? null
        : ForecastWeather.fromJson(json['weather'] as Json),
    attribution: json['attribution'] as String,
  );

  /// The user's today.
  final DateTime date;

  /// The 11:00 forecast is switched on.
  final bool enabled;

  /// Without a saved location there is no local weather.
  final bool hasLocation;

  /// Null until today's forecast was made (11:00).
  final ForecastNote? note;

  /// The numbers; null before 11:00 and for forecasts made before they were kept (text only).
  final ForecastWeather? weather;

  /// "Weather data by Open-Meteo.com": shown wherever their data is.
  final String attribution;
}

/// A general skin tip (never about the user's own skin).
class SkinTip {
  const SkinTip({
    required this.id,
    required this.title,
    required this.accent,
    required this.text,
  });

  factory SkinTip.fromJson(Json json) => SkinTip(
    id: json['id'] as String,
    title: json['title'] as String,
    accent: json['accent'] as String?,
    text: json['text'] as String,
  );

  final String id;
  final String title;

  /// The line in italics under the title, e.g. "every morning".
  final String? accent;
  final String text;
}

class TodayRepository {
  TodayRepository(this._api);

  final ApiClient _api;

  Future<Streak> streak() async =>
      _parse('/me/streak', await _api.getMap('/me/streak'), Streak.fromJson);

  /// Every active badge with the user's progress, in the server's order.
  Future<List<MyAchievement>> achievements() async => _parseList(
    '/me/achievements',
    await _api.getList('/me/achievements'),
    MyAchievement.fromJson,
  );

  Future<SkinForecast> forecast() async => _parse(
    '/me/skin-forecast',
    await _api.getMap('/me/skin-forecast'),
    SkinForecast.fromJson,
  );

  Future<List<SkinTip>> tips() async => _parseList(
    '/skin-tips',
    await _api.getList('/skin-tips'),
    SkinTip.fromJson,
  );

  /// A 200 answer that is not what the server promises: one clear error, never a crash.
  static T _parse<T>(String path, Json? json, T Function(Json) read) {
    try {
      return read(json!);
    } on TypeError {
      throw _unexpected(path);
    }
  }

  static List<T> _parseList<T>(
    String path,
    List<dynamic> list,
    T Function(Json) read,
  ) {
    try {
      return [for (final item in list) read(item as Json)];
    } on TypeError {
      throw _unexpected(path);
    }
  }

  static ApiException _unexpected(String path) => ApiException(
    code: ApiException.unexpectedResponse,
    message: 'Something went wrong. Please try again.',
    details: {'path': path},
  );
}

final todayRepositoryProvider = Provider<TodayRepository>(
  (ref) => TodayRepository(ref.watch(apiClientProvider)),
);
