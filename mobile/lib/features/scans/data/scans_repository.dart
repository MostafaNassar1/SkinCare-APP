import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/providers.dart';
import '../../routine/data/routine_repository.dart';

/// The face scan (screens 42-52): the agreement before the first scan, the privacy notice, sending
/// a photo, the results, the list of scans and the progress over time. Every sentence comes from
/// the server; the app hard-codes no concern, level or message.

// ---------- the agreement and the privacy notice ----------

/// GET /me/scan-consent: the text of screen 42 and whether the user accepted THIS version.
class ScanConsent {
  const ScanConsent({
    required this.version,
    required this.title,
    required this.intro,
    required this.points,
    required this.agreement,
    required this.agreeLabel,
    required this.withdrawNote,
    required this.agreed,
    required this.agreedAt,
  });

  factory ScanConsent.fromJson(Json json) => ScanConsent(
    version: (json['version'] as num).toInt(),
    title: json['title'] as String,
    intro: json['intro'] as String,
    points: [for (final p in json['points'] as List) p as String],
    agreement: json['agreement'] as String,
    agreeLabel: json['agree_label'] as String,
    withdrawNote: json['withdraw_note'] as String,
    agreed: json['agreed'] as bool,
    agreedAt: switch (json['agreed_at']) {
      final String at => DateTime.parse(at).toLocal(),
      _ => null,
    },
  );

  /// Sent back when agreeing: the agreement names the text that was shown.
  final int version;
  final String title;
  final String intro;
  final List<String> points;

  /// The sentence the button confirms.
  final String agreement;
  final String agreeLabel;

  /// Said before withdrawing.
  final String withdrawNote;
  final bool agreed;
  final DateTime? agreedAt;
}

class PrivacySection {
  const PrivacySection({
    required this.id,
    required this.title,
    required this.points,
  });

  factory PrivacySection.fromJson(Json json) => PrivacySection(
    id: json['id'] as String,
    title: json['title'] as String,
    points: [for (final p in json['points'] as List) p as String],
  );

  final String id;
  final String title;
  final List<String> points;
}

/// GET /privacy-notice (public: also readable before signing up).
class PrivacyNotice {
  const PrivacyNotice({
    required this.version,
    required this.updatedOn,
    required this.sections,
  });

  factory PrivacyNotice.fromJson(Json json) => PrivacyNotice(
    version: (json['version'] as num).toInt(),
    updatedOn: DateTime.parse(json['updated_on'] as String),
    sections: [
      for (final s in json['sections'] as List)
        PrivacySection.fromJson(s as Json),
    ],
  );

  final int version;
  final DateTime updatedOn;
  final List<PrivacySection> sections;
}

// ---------- a scan ----------

/// The kept copy of the face. Its link stops working at [expiresAt] (10 minutes): read the scan
/// again for a new one.
class ScanPhoto {
  const ScanPhoto({
    required this.url,
    required this.expiresAt,
    required this.width,
    required this.height,
  });

  factory ScanPhoto.fromJson(Json json) => ScanPhoto(
    url: json['url'] as String?,
    expiresAt: DateTime.parse(json['expires_at'] as String),
    width: (json['width'] as num).toInt(),
    height: (json['height'] as num).toInt(),
  );

  /// null when the server has no photo storage set up.
  final String? url;
  final DateTime expiresAt;
  final int width;
  final int height;

  /// The link still works at [now] for at least [margin] (a picture takes a moment to load).
  bool usableAt(
    DateTime now, {
    Duration margin = const Duration(seconds: 30),
  }) => url != null && now.add(margin).isBefore(expiresAt);
}

/// A visible concern found in this photo.
class ScanConcern {
  const ScanConcern({
    required this.name,
    required this.displayName,
    required this.severity,
    required this.source,
  });

  factory ScanConcern.fromJson(Json json) => ScanConcern(
    name: json['name'] as String,
    displayName: json['display_name'] as String,
    severity: json['severity'] as String,
    source: json['source'] as String,
  );

  final String name;
  final String displayName;

  /// mild / moderate / severe (LevelTag shows any other word as it is).
  final String severity;
  final String source;
}

/// One dot to draw; positions are shares (0-1) of the photo's width and height.
class Spot {
  const Spot({
    required this.x,
    required this.y,
    required this.radius,
    required this.type,
  });

  factory Spot.fromJson(Json json) => Spot(
    x: (json['x'] as num).toDouble(),
    y: (json['y'] as num).toDouble(),
    radius: (json['radius'] as num).toDouble(),
    type: json['type'] as String?,
  );

  final double x;
  final double y;

  /// A share of the photo's WIDTH.
  final double radius;

  /// whitehead / pustule; null = no sure type.
  final String? type;
}

class DetectedSpots {
  const DetectedSpots({
    required this.count,
    required this.message,
    required this.spots,
  });

  factory DetectedSpots.fromJson(Json json) => DetectedSpots(
    count: (json['count'] as num).toInt(),
    message: json['message'] as String,
    spots: [for (final s in json['spots'] as List) Spot.fromJson(s as Json)],
  );

  final int count;

  /// e.g. "3 visible spots detected." (never "all pimples").
  final String message;
  final List<Spot> spots;
}

class Wrinkles {
  const Wrinkles({required this.percent, required this.lines});

  factory Wrinkles.fromJson(Json json) => Wrinkles(
    percent: (json['percent'] as num).toDouble(),
    lines: [
      for (final line in json['lines'] as List)
        [
          for (final point in line as List)
            (
              x: ((point as List)[0] as num).toDouble(),
              y: (point[1] as num).toDouble(),
            ),
        ],
    ],
  );

  /// For the trends only, never to judge one photo.
  final double percent;

  /// Outlines to draw (shares 0-1); empty without a wrinkle concern.
  final List<List<({double x, double y})>> lines;
}

/// A scan in the list (GET /me/scans).
class ScanSummary {
  const ScanSummary({
    required this.id,
    required this.scannedAt,
    required this.photo,
    required this.concerns,
    required this.lowDetail,
    required this.spotCount,
  });

  factory ScanSummary.fromJson(Json json) => ScanSummary(
    id: (json['id'] as num).toInt(),
    scannedAt: DateTime.parse(json['scanned_at'] as String).toLocal(),
    photo: ScanPhoto.fromJson(json['photo'] as Json),
    concerns: [
      for (final c in json['concerns'] as List) ScanConcern.fromJson(c as Json),
    ],
    lowDetail: json['low_detail'] as bool,
    spotCount: (json['spot_count'] as num).toInt(),
  );

  final int id;
  final DateTime scannedAt;
  final ScanPhoto photo;

  /// Empty = no visible concern found in this photo (never "healthy skin").
  final List<ScanConcern> concerns;

  /// The face was small in the photo: fewer details were seen.
  final bool lowDetail;

  /// Visible spots drawn on the photo.
  final int spotCount;
}

/// One scan with everything to draw (GET /me/scans/{id}).
class Scan extends ScanSummary {
  const Scan({
    required super.id,
    required super.scannedAt,
    required super.photo,
    required super.concerns,
    required super.lowDetail,
    required super.spotCount,
    required this.detectedSpots,
    required this.wrinkles,
    required this.note,
    required this.seeDermatologist,
    required this.dermatologistMessage,
    required this.modelVersion,
    required this.disclaimer,
  });

  factory Scan.fromJson(Json json) {
    final summary = ScanSummary.fromJson(json);
    return Scan(
      id: summary.id,
      scannedAt: summary.scannedAt,
      photo: summary.photo,
      concerns: summary.concerns,
      lowDetail: summary.lowDetail,
      spotCount: summary.spotCount,
      detectedSpots: DetectedSpots.fromJson(json['detected_spots'] as Json),
      wrinkles: Wrinkles.fromJson(json['wrinkles'] as Json),
      note: json['note'] as String?,
      seeDermatologist: json['see_dermatologist'] as bool,
      dermatologistMessage: json['dermatologist_message'] as String?,
      modelVersion: json['model_version'] as String,
      disclaimer: json['disclaimer'] as String,
    );
  }

  final DetectedSpots detectedSpots;
  final Wrinkles wrinkles;

  /// e.g. the face was far away; null = nothing to say.
  final String? note;

  /// A concern of this photo is severe: show the dermatologist alert.
  final bool seeDermatologist;

  /// The server's advice when [seeDermatologist] (shown as the red alert).
  final String? dermatologistMessage;
  final String modelVersion;
  final String disclaimer;

  /// The same scan with a fresh photo link.
  Scan withPhoto(ScanPhoto photo) => Scan(
    id: id,
    scannedAt: scannedAt,
    photo: photo,
    concerns: concerns,
    lowDetail: lowDetail,
    spotCount: spotCount,
    detectedSpots: detectedSpots,
    wrinkles: wrinkles,
    note: note,
    seeDermatologist: seeDermatologist,
    dermatologistMessage: dermatologistMessage,
    modelVersion: modelVersion,
    disclaimer: disclaimer,
  );
}

/// The answer to a scan just taken: the scan, the badges it earned and whether the referral
/// question must be asked (GET /me/referral).
class NewScan {
  const NewScan({
    required this.scan,
    required this.newAchievements,
    required this.referralNeedsChoice,
  });

  factory NewScan.fromJson(Json json) => NewScan(
    scan: Scan.fromJson(json),
    newAchievements: [
      for (final a in json['new_achievements'] as List)
        Achievement.fromJson(a as Json),
    ],
    referralNeedsChoice: json['referral_needs_choice'] as bool,
  );

  final Scan scan;
  final List<Achievement> newAchievements;
  final bool referralNeedsChoice;
}

/// One problem of a refused photo, e.g. ("photo_too_dark", "The photo is too dark...").
class PhotoProblem {
  const PhotoProblem({required this.code, required this.message});

  final String code;
  final String message;

  /// The problems of a 422 `photo_refused` (empty for any other failure).
  static List<PhotoProblem> of(ApiException failure) {
    if (failure.code != 'photo_refused') return const [];
    final problems = failure.detail('problems');
    if (problems is! List) {
      return [PhotoProblem(code: 'photo_refused', message: failure.message)];
    }
    return [
      for (final p in problems)
        if (p is Map && p['code'] is String && p['message'] is String)
          PhotoProblem(
            code: p['code'] as String,
            message: p['message'] as String,
          ),
    ];
  }
}

/// A page of the list, newest first.
class ScanPage {
  const ScanPage({required this.scans, required this.nextBeforeId});

  factory ScanPage.fromJson(Json json) => ScanPage(
    scans: [
      for (final s in json['scans'] as List) ScanSummary.fromJson(s as Json),
    ],
    nextBeforeId: (json['next_before_id'] as num?)?.toInt(),
  );

  final List<ScanSummary> scans;

  /// Asked as `before_id` for the older ones; null = no more.
  final int? nextBeforeId;
}

// ---------- progress ----------

class ProgressPoint {
  const ProgressPoint({
    required this.scanId,
    required this.scannedAt,
    required this.spots,
    required this.wrinklePercent,
    required this.comparable,
  });

  factory ProgressPoint.fromJson(Json json) => ProgressPoint(
    scanId: (json['scan_id'] as num).toInt(),
    scannedAt: DateTime.parse(json['scanned_at'] as String).toLocal(),
    spots: (json['spots'] as num).toInt(),
    wrinklePercent: (json['wrinkle_percent'] as num).toDouble(),
    comparable: json['comparable'] as bool,
  );

  final int scanId;
  final DateTime scannedAt;
  final int spots;
  final double wrinklePercent;

  /// False: drawn lighter (low detail or another model version), not part of the trend.
  final bool comparable;
}

class Trend {
  const Trend({
    required this.result,
    required this.message,
    required this.days,
    required this.daysNeeded,
  });

  factory Trend.fromJson(Json json) => Trend(
    result: json['result'] as String,
    message: json['message'] as String,
    days: (json['days'] as num).toInt(),
    daysNeeded: (json['days_needed'] as num).toInt(),
  );

  /// fewer / more / same / not_enough.
  final String result;
  final String message;
  final int days;
  final int daysNeeded;
}

/// GET /me/scans/progress. Never judge one scan against another: show the trends' messages.
class ScanProgress {
  const ScanProgress({
    required this.points,
    required this.spots,
    required this.wrinkles,
    required this.note,
  });

  factory ScanProgress.fromJson(Json json) => ScanProgress(
    points: [
      for (final p in json['points'] as List) ProgressPoint.fromJson(p as Json),
    ],
    spots: Trend.fromJson(json['spots'] as Json),
    wrinkles: Trend.fromJson(json['wrinkles'] as Json),
    note: json['note'] as String,
  );

  /// Oldest first.
  final List<ProgressPoint> points;
  final Trend spots;
  final Trend wrinkles;
  final String note;
}

// ---------- the calls ----------

/// What a photo's first bytes say it is; the server checks the photo itself anyway.
String photoContentType(Uint8List photo) {
  bool starts(List<int> magic) =>
      photo.length >= magic.length &&
      [for (var i = 0; i < magic.length; i++) photo[i] == magic[i]]
          .every((same) => same);
  if (starts(const [0xFF, 0xD8, 0xFF])) return 'image/jpeg';
  if (starts(const [0x89, 0x50, 0x4E, 0x47])) return 'image/png';
  // anything else is refused by the server with a clear "Please send a JPEG or PNG photo."
  return 'application/octet-stream';
}

class ScansRepository {
  const ScansRepository(this._api);

  final ApiClient _api;

  /// A scan sends the camera's original (a few MB, through the tunnel on a phone network) and the
  /// server needs ~4-6 s per photo, longer when two arrive together: wider limits than the
  /// app's usual 30 s.
  static const sendLimit = Duration(minutes: 2);
  static const answerLimit = Duration(seconds: 90);

  Future<ScanConsent> consent() async => _parse(
    '/me/scan-consent',
    await _api.getMap('/me/scan-consent'),
    ScanConsent.fromJson,
  );

  /// Agrees to the [version] that was shown. 409 `consent_outdated` = the text changed: read it
  /// again and show the new one.
  Future<ScanConsent> agree(int version) async => _parse(
    '/me/scan-consent',
    await _api.post('/me/scan-consent', body: {'version': version}),
    ScanConsent.fromJson,
  );

  /// No new scans; the scans already taken stay until deleted.
  Future<void> withdraw() async => _api.delete('/me/scan-consent');

  Future<PrivacyNotice> privacyNotice() async => _parse(
    '/privacy-notice',
    await _api.getMap('/privacy-notice'),
    PrivacyNotice.fromJson,
  );

  /// Sends the photo as it is (the request body IS the file). Failures to expect: 403
  /// `scan_consent_required`, 422 `photo_refused` ([PhotoProblem.of]), 503 `scan_unavailable`.
  ///
  /// [onSent] is told the share of the photo already sent (0-1), for the "Sending" line.
  Future<NewScan> scan(
    Uint8List photo, {
    void Function(double share)? onSent,
  }) async {
    final answer = await _api.send(
      'POST',
      '/me/scans',
      body: photo,
      onSendProgress: onSent == null
          ? null
          : (sent, total) => onSent(total > 0 ? (sent / total).clamp(0, 1) : 0),
      options: Options(
        contentType: photoContentType(photo),
        sendTimeout: sendLimit,
        receiveTimeout: answerLimit,
      ),
    );
    return _parse(
      '/me/scans',
      answer is Json ? answer : null,
      NewScan.fromJson,
    );
  }

  Future<ScanPage> list({int? beforeId, int? limit}) async => _parse(
    '/me/scans',
    await _api.getMap(
      '/me/scans',
      query: {'before_id': beforeId, 'limit': limit},
    ),
    ScanPage.fromJson,
  );

  /// 404 `scan_not_found` when it was deleted (e.g. on another phone).
  Future<Scan> get(int id) async => _parse(
    '/me/scans/$id',
    await _api.getMap('/me/scans/$id'),
    Scan.fromJson,
  );

  Future<void> delete(int id) async => _api.delete('/me/scans/$id');

  Future<ScanProgress> progress({int days = 90}) async => _parse(
    '/me/scans/progress',
    await _api.getMap('/me/scans/progress', query: {'days': days}),
    ScanProgress.fromJson,
  );

  /// A 200 answer that is not what the server promises: one clear error, never a crash.
  static T _parse<T>(String path, Json? json, T Function(Json) read) {
    try {
      return read(json!);
    } on TypeError {
      throw ApiException(
        code: ApiException.unexpectedResponse,
        message: 'Something went wrong. Please try again.',
        details: {'path': path},
      );
    }
  }
}

final scansRepositoryProvider = Provider<ScansRepository>(
  (ref) => ScansRepository(ref.watch(apiClientProvider)),
);
