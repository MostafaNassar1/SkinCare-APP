/// The backend's answers for the face scan (screens 42-52), as the real server sends them.
library;

import 'fake_backend.dart';
import 'today_answers.dart';

const consentPoints = [
  'Your photo is sent to the SkinCare server and stored privately with Cloudinary, our photo '
      'storage. Only you can see it, in the app.',
  'You can withdraw this agreement in your profile. You won\'t be able to scan, and the scans '
      'you already took stay until you delete them.',
];

Map<String, Object?> consentJson({
  int version = 1,
  bool agreed = false,
  String? agreedAt,
}) => {
  'version': version,
  'title': 'Before your first scan',
  'intro': 'The scan looks at a photo of your face and points out visible skin concerns.',
  'points': consentPoints,
  'agreement': 'I agree that my face photos and scan results are stored and used as described above.',
  'agree_label': 'I agree',
  'withdraw_note':
      'You won\'t be able to take new scans. The scans you already took stay in My scans until '
      'you delete them.',
  'agreed': agreed,
  'agreed_at': agreed ? (agreedAt ?? '2026-12-14T09:00:00Z') : null,
};

Map<String, Object?> privacyNoticeJson() => {
  'version': 1,
  'updated_on': '2026-12-14',
  'sections': [
    {
      'id': 'who',
      'title': 'Who we are',
      'points': ['SkinCare is a final year project at IUL University.'],
    },
    {
      'id': 'others',
      'title': 'Services that handle your data',
      'points': ['Cloudinary stores the face photos privately.'],
    },
  ],
};

Map<String, Object?> photoJson({
  String? url = 'https://res.cloudinary.com/test/face.jpg',
  String expiresAt = '2026-12-04T10:10:00Z',
}) => {'url': url, 'expires_at': expiresAt, 'width': 1400, 'height': 2040};

Map<String, Object?> scanConcernJson(
  String name,
  String displayName, [
  String severity = 'mild',
]) => {
  'name': name,
  'display_name': displayName,
  'severity': severity,
  'source': 'photo',
};

Map<String, Object?> scanSummaryJson({
  int id = 7,
  String scannedAt = '2026-12-04T10:00:00Z',
  List<Map<String, Object?>>? concerns,
  bool lowDetail = false,
  Map<String, Object?>? photo,
  int spotCount = 3,
}) => {
  'id': id,
  'scanned_at': scannedAt,
  // no link by default: widget tests never load network pictures (the link logic is tested with
  // photoJson() in scans_test.dart)
  'photo': photo ?? photoJson(url: null),
  'concerns': concerns ?? [scanConcernJson('acne', 'Acne')],
  'low_detail': lowDetail,
  'spot_count': spotCount,
};

Map<String, Object?> scanJson({
  int id = 7,
  List<Map<String, Object?>>? concerns,
  Map<String, Object?>? photo,
  bool seeDermatologist = false,
  String? note,
}) => {
  ...scanSummaryJson(id: id, concerns: concerns, photo: photo),
  'detected_spots': {
    'count': 3,
    'message': '3 visible spots detected.',
    'spots': [
      {'x': 0.4, 'y': 0.5, 'radius': 0.01, 'type': 'whitehead'},
      {'x': 0.5, 'y': 0.55, 'radius': 0.012, 'type': null},
      {'x': 0.6, 'y': 0.5, 'radius': 0.01, 'type': 'pustule'},
    ],
  },
  'wrinkles': {
    'percent': 0.4,
    'lines': [
      [
        [0.3, 0.3],
        [0.35, 0.31],
      ],
    ],
  },
  'note': note,
  'see_dermatologist': seeDermatologist,
  'dermatologist_message': seeDermatologist ? severeAdvice : null,
  'model_version': 'pimples-c+wrinkles-v2',
  'disclaimer': 'This is not a medical diagnosis.',
};

const severeAdvice =
    'This looks like more than a skincare routine should handle on its own. Please see a '
    'dermatologist; the map shows clinics near you.';

Map<String, Object?> newScanJson({
  int id = 7,
  List<Map<String, Object?>> achievements = const [],
  bool referralNeedsChoice = false,
  bool seeDermatologist = false,
  List<Map<String, Object?>>? concerns,
}) => {
  ...scanJson(id: id, seeDermatologist: seeDermatologist, concerns: concerns),
  'new_achievements': achievements,
  'referral_needs_choice': referralNeedsChoice,
};

Map<String, Object?> firstScanBadge() => newAchievementJson(
  5,
  'First Scan',
  criteriaType: 'scans_completed',
  criteriaValue: 1,
  earnedText: 'You took your first skin scan.',
);

Map<String, Object?> scanPageJson(List<int> ids, {int? next}) => {
  'scans': [for (final id in ids) scanSummaryJson(id: id)],
  'next_before_id': next,
};

Map<String, Object?> trendJson([String result = 'not_enough']) => {
  'result': result,
  'message': 'Take a few more scans on different days to see a trend.',
  'days': 1,
  'days_needed': 3,
};

Map<String, Object?> progressJson() => {
  'points': [
    {
      'scan_id': 7,
      'scanned_at': '2026-12-04T10:00:00Z',
      'spots': 3,
      'wrinkle_percent': 0.4,
      'comparable': true,
    },
  ],
  'spots': trendJson(),
  'wrinkles': trendJson('same'),
  'note': 'Photos taken in different light can differ a little.',
};

const photoRefusedMessage =
    'The photo is too dark. Face a window or a lamp and try again.';

FakeAnswer photoRefused([List<String> codes = const ['photo_too_dark']]) =>
    FakeAnswer(
      422,
      errorBody('photo_refused', photoRefusedMessage, {
        'problems': [
          for (final code in codes)
            {
              'code': code,
              'message': code == 'photo_too_dark'
                  ? photoRefusedMessage
                  : 'Problem $code.',
            },
        ],
      }),
    );

final consentRequired = FakeAnswer(
  403,
  errorBody(
    'scan_consent_required',
    'Please read and accept how your photos are used before your first scan.',
    {'version': 1},
  ),
);

final scanUnavailable = FakeAnswer(
  503,
  errorBody(
    'scan_unavailable',
    'Scans are not available right now. Try again later.',
  ),
);

final scanNotFound = FakeAnswer(
  404,
  errorBody('scan_not_found', 'This scan does not exist.'),
);
