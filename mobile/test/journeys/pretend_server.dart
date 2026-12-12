import 'package:skincare/core/auth/token_store.dart';
import 'package:skincare/core/format/date_text.dart';
import 'package:skincare/core/push/push_messaging.dart';

import '../support/appointments_answers.dart';
import '../support/calendar_answers.dart';
import '../support/fake_backend.dart';
import '../support/fake_push.dart';
import '../support/places_answers.dart';
import '../support/routine_answers.dart';
import '../support/safety_answers.dart';
import '../support/today_answers.dart';

part 'pretend_care.dart';

/// A small backend that REMEMBERS, for the whole-app journeys: accounts, codes, tokens, quiz
/// answers, allergies, phones and inbox messages. The other app tests give one scripted answer per
/// request; this one follows the real backend's rules (docs in CLAUDE.md, formats copied from the
/// tests that were checked against the real server), so a forgotten save, a reused refresh token
/// or a phone that was never registered shows up as a wrong screen later in the journey.
///
/// It is still a stand-in: the real server is exercised in the real runs (Step 9.2).
class PretendServer {
  PretendServer() {
    _routes();
  }

  final backend = FakeBackend();

  /// false = every request fails as if the phone had no internet.
  bool online = true;

  /// The skin quiz version the server asks for (raise it to make saved answers out of date).
  int quizVersion = 3;

  final Map<String, Account> accounts = {};
  final Map<String, Account> _access = {};
  final Map<String, Account> _refresh = {};
  final Map<String, Account> _usedRefresh = {}; // rotated token -> its account
  final Map<String, Account> devices = {}; // FCM address -> account
  final Map<String, String> _codes = {}; // email -> the last code sent
  int _counter = 0;

  /// The code the last email to [email] contained (the test plays the user reading it).
  String codeFor(String email) => _codes[email]!;

  Account account(String email) => accounts[email]!;

  /// 15 minutes later: every access token has expired (refresh tokens still work).
  void expireAccessTokens() => _access.clear();

  /// The account's refresh tokens stop working (e.g. a password reset on another phone).
  void endSessions(String email) {
    final who = account(email);
    _refresh.removeWhere((_, a) => a == who);
    _access.removeWhere((_, a) => a == who);
  }

  /// Creates an inbox message and pushes it to every phone of the account, like
  /// notification_service + push_service: an address Firebase no longer knows (the phone deleted
  /// it at logout) is answered "not registered" and the phone's row is removed.
  /// Returns how many phones got it.
  int notify(
    String email,
    List<Phone> phones, {
    String type = 'reminder',
    String title = '🌙 It\'s 9:05 PM',
    String message = 'Time for your evening routine: Cleanse → Moisturize.',
    int? appointmentId,
  }) {
    final who = account(email);
    final id = ++_counter;
    who.inbox.insert(0, {
      'id': id,
      'type': type,
      'title': title,
      'message': message,
      'is_read': false,
      'sent_at': DateTime.utc(2026, 12, 6, 19, 5).toIso8601String(),
      'appointment_id': appointmentId,
    });
    var delivered = 0;
    for (final address in [
      for (final e in devices.entries)
        if (e.value == who) e.key,
    ]) {
      final phone = phones.where((p) => p.push.address == address).firstOrNull;
      if (phone == null) {
        devices.remove(address); // UNREGISTERED
        continue;
      }
      delivered += 1;
      final message = PushMessage(
        type: type,
        notificationId: id,
        appointmentId: appointmentId,
      );
      phone.delivered.add(message);
      if (phone.appOpen) phone.push.receive(message);
    }
    return delivered;
  }

  // ---------------------------------------------------------------- the API

  void _routes() {
    _public('POST /auth/register', _register);
    _public('POST /auth/verify-email', _verify);
    _public('POST /auth/resend-verification', _resend);
    _public('POST /auth/login', _login);
    _public('POST /auth/google', _google);
    _public('POST /auth/refresh', _refreshTokens);
    _public('POST /auth/logout', _logout);
    _public('POST /auth/forgot-password', _forgot);
    _public('POST /auth/reset-password', _reset);
    _public('GET /skin-quiz', (_) => FakeAnswer(200, _quiz()));
    _public('GET /ingredients', (_) => const FakeAnswer(200, _ingredients));

    _private('GET /me/profile', (r, a) => FakeAnswer(200, _profile(a)));
    _private('PATCH /me/profile', _patchProfile);
    _private('POST /me/skin-quiz', _saveQuiz);
    _private('GET /me/allergies', (r, a) => FakeAnswer(200, _allergies(a)));
    _private('PUT /me/allergies', _putAllergies);
    _private('GET /me/reminders', (r, a) => FakeAnswer(200, a.reminders));
    _private('PATCH /me/reminders', (r, a) {
      a.reminders.addAll(_body(r));
      return FakeAnswer(200, a.reminders);
    });
    _private('GET /me/location', (r, a) => FakeAnswer(200, a.location));
    _private('PUT /me/location', (r, a) {
      final b = _body(r);
      double round(Object? v) => ((v! as num) * 100).round() / 100;
      a.location = {
        'latitude': '${round(b['latitude'])}',
        'longitude': '${round(b['longitude'])}',
        'updated_at': '2026-12-06T10:00:00Z',
      };
      return FakeAnswer(200, a.location);
    });
    _private('POST /me/devices', (r, a) {
      devices[_body(r)['fcm_token'] as String] = a; // moves to the last account
      return const FakeAnswer(201, {'platform': 'android'});
    });
    _private('GET /me/notifications', _notifications);
    _private('POST /me/notifications/read-all', (r, a) {
      for (final n in a.inbox) {
        n['is_read'] = true;
      }
      return const FakeAnswer(200, {'unread_count': 0});
    });
    _private('DELETE /me', _deleteMe);
    _careRoutes();
    // POST /me/notifications/{id}/read: the id is in the path
    for (var id = 1; id <= 50; id++) {
      _private('POST /me/notifications/$id/read', (r, a) {
        for (final n in a.inbox.where((n) => n['id'] == id)) {
          n['is_read'] = true;
        }
        return FakeAnswer(200, {'unread_count': _unread(a)});
      });
    }
  }

  void _public(String route, FakeAnswer Function(SeenRequest) handle) => backend
      .serve(route, (r) => online ? handle(r) : const FakeAnswer.unreachable());

  void _private(
    String route,
    FakeAnswer Function(SeenRequest, Account) handle,
  ) => _public(route, (r) {
    final header = r.headers['Authorization'] ?? r.headers['authorization'];
    final who = header is String && header.startsWith('Bearer ')
        ? _access[header.substring(7)]
        : null;
    if (who == null) {
      return FakeAnswer(401, errorBody('unauthorized', 'Not authenticated'));
    }
    return handle(r, who);
  });

  Map<String, dynamic> _body(SeenRequest r) =>
      (r.body as Map? ?? {}).cast<String, dynamic>();

  FakeAnswer _codeSent(String email) {
    final code = '${100000 + ++_counter * 7919 % 900000}';
    _codes[email] = code;
    return FakeAnswer(201, {
      'email': email,
      'message': 'We sent a 6-digit code to $email.',
      'code_expires_in': 600,
      'resend_available_in': 60,
    });
  }

  FakeAnswer _tokens(Account who, {bool? isNewUser}) {
    final access = 'access-${++_counter}';
    final refresh = 'refresh-${++_counter}';
    _access[access] = who;
    _refresh[refresh] = who;
    return FakeAnswer(200, {
      'access_token': access,
      'refresh_token': refresh,
      'token_type': 'bearer',
      'expires_in': 900,
      'user': {
        'id': who.id,
        'full_name': who.name,
        'email': who.email,
        'email_verified': who.verified,
        'auth_provider': who.provider,
        'created_at': '2026-12-06T10:00:00Z',
      },
      'is_new_user': ?isNewUser,
    });
  }

  FakeAnswer _register(SeenRequest r) {
    final b = _body(r);
    final email = (b['email'] as String).toLowerCase();
    if (accounts[email]?.verified ?? false) {
      return FakeAnswer(
        409,
        errorBody('email_taken', 'An account with this email already exists.'),
      );
    }
    // re-registering an unverified email replaces that account
    accounts[email] = Account(
      id: ++_counter,
      email: email,
      name: b['full_name'] as String,
      password: b['password'] as String,
    );
    return _codeSent(email);
  }

  FakeAnswer _verify(SeenRequest r) {
    final b = _body(r);
    final who = accounts[(b['email'] as String).toLowerCase()];
    if (who == null || who.password != b['password']) {
      return FakeAnswer(401, errorBody('invalid_credentials', 'Incorrect.'));
    }
    if (who.verified) {
      return FakeAnswer(
        409,
        errorBody('already_verified', 'Already verified.'),
      );
    }
    if (_codes[who.email] != b['code']) {
      return FakeAnswer(
        400,
        errorBody('invalid_code', 'Incorrect code.', {'attempts_left': 4}),
      );
    }
    who.verified = true;
    return _tokens(who);
  }

  FakeAnswer _resend(SeenRequest r) {
    final email = (_body(r)['email'] as String).toLowerCase();
    return _codeSent(email);
  }

  FakeAnswer _login(SeenRequest r) {
    final b = _body(r);
    final who = accounts[(b['email'] as String).toLowerCase()];
    if (who == null || who.password == null || who.password != b['password']) {
      return FakeAnswer(
        401,
        errorBody('invalid_credentials', 'Incorrect email or password.'),
      );
    }
    if (!who.verified) {
      return FakeAnswer(
        403,
        errorBody('email_not_verified', 'Please verify your email first.'),
      );
    }
    return _tokens(who);
  }

  /// The test's Google "ID token" is `google|email|name` (FakeGooglePicker.next).
  FakeAnswer _google(SeenRequest r) {
    final parts = (_body(r)['id_token'] as String).split('|');
    if (parts.length != 3 || parts.first != 'google') {
      return FakeAnswer(
        401,
        errorBody('invalid_google_token', 'Google sign-in failed.'),
      );
    }
    final email = parts[1];
    final known = accounts[email];
    if (known != null && known.verified) {
      known.google = true; // linked
      return _tokens(known, isNewUser: false);
    }
    final who = accounts[email] = Account(
      id: ++_counter,
      email: email,
      name: parts[2],
      verified: true,
      provider: 'google',
      google: true,
    );
    return _tokens(who, isNewUser: true);
  }

  FakeAnswer _refreshTokens(SeenRequest r) {
    final token = _body(r)['refresh_token'] as String;
    final who = _refresh.remove(token);
    if (who == null) {
      // a rotated token used again: theft assumed, every session of that account ends
      final owner = _usedRefresh[token];
      if (owner != null) endSessions(owner.email);
      return FakeAnswer(
        401,
        errorBody('invalid_refresh_token', 'Your session has ended.'),
      );
    }
    _usedRefresh[token] = who;
    return _tokens(who);
  }

  FakeAnswer _logout(SeenRequest r) {
    _refresh.remove(_body(r)['refresh_token']);
    return const FakeAnswer(204);
  }

  FakeAnswer _forgot(SeenRequest r) {
    final email = (_body(r)['email'] as String).toLowerCase();
    if (accounts.containsKey(email)) _codeSent(email);
    return const FakeAnswer(202, {
      'message': 'If an account exists for this email, we sent a code.',
    });
  }

  FakeAnswer _reset(SeenRequest r) {
    final b = _body(r);
    final who = accounts[(b['email'] as String).toLowerCase()];
    if (who == null || _codes[who.email] != b['code']) {
      return FakeAnswer(400, errorBody('invalid_code', 'Incorrect code.'));
    }
    endSessions(who.email); // every phone logged out
    who.password = b['new_password'] as String;
    return _tokens(who);
  }

  Map<String, Object?> _profile(Account a) => {
    'id': a.id,
    'full_name': a.name,
    'email': a.email,
    'email_verified': a.verified,
    'auth_provider': a.provider,
    'has_password': a.password != null,
    'phone_number': a.phone,
    'date_of_birth': null,
    'gender': null,
    'timezone': a.timezone,
    'profile_picture_url': null,
    'created_at': '2026-12-06T10:00:00Z',
    'skin': {
      'skin_type': a.quizVersion == null ? null : 'oily',
      'skin_type_label': a.quizVersion == null ? null : 'Oily',
      'fitzpatrick_scale': a.quizVersion == null ? null : 3,
      'skin_quiz_completed_at': a.quizVersion == null
          ? null
          : '2026-12-06T10:00:00Z',
      'skin_quiz_up_to_date': a.quizVersion == quizVersion,
      'is_pregnant_or_breastfeeding': a.pregnant,
      'skin_notes': null,
    },
  };

  FakeAnswer _patchProfile(SeenRequest r, Account a) {
    final b = _body(r);
    if (b.containsKey('full_name')) a.name = b['full_name'] as String;
    if (b.containsKey('phone_number')) a.phone = b['phone_number'] as String?;
    if (b.containsKey('timezone')) a.timezone = b['timezone'] as String;
    if (b.containsKey('is_pregnant_or_breastfeeding')) {
      a.pregnant = b['is_pregnant_or_breastfeeding'] as bool;
    }
    return FakeAnswer(200, _profile(a));
  }

  Map<String, Object?> _quiz() => {
    'version': quizVersion,
    'questions': [
      {
        'id': 'after_washing',
        'text': 'How does your skin feel an hour after washing?',
        'options': [
          {'id': 'tight', 'label': 'Tight'},
          {'id': 'all_shiny', 'label': 'Shiny all over'},
        ],
      },
      {
        'id': 'sun',
        'text': 'What happens in the sun?',
        'options': [
          {'id': 'type_1', 'label': 'Always burns'},
          {'id': 'type_3', 'label': 'Sometimes burns'},
        ],
      },
    ],
  };

  FakeAnswer _saveQuiz(SeenRequest r, Account a) {
    final answers = (_body(r)['answers'] as Map).cast<String, Object?>();
    final ids = {
      for (final q in _quiz()['questions']! as List) (q as Map)['id'],
    };
    if (!answers.keys.toSet().containsAll(ids)) {
      return FakeAnswer(422, errorBody('validation_error', 'Some fields...'));
    }
    a
      ..quizVersion = quizVersion
      ..quizAnswers = answers;
    final oily = answers['after_washing'] == 'all_shiny';
    return FakeAnswer(200, {
      'skin_type': oily ? 'oily' : 'dry',
      'fitzpatrick_scale': 3,
      'is_pregnant_or_breastfeeding': a.pregnant,
      'redness': null,
      'dark_spots': null,
      'severe_acne': false,
      'changing_spot': false,
      'completed_at': '2026-12-06T10:00:00Z',
      'oil_score': oily ? 5 : 0,
      'dry_score': oily ? 0 : 4,
      'summary': {
        'skin_type_label': oily ? 'Oily' : 'Dry',
        'skin_type_description': 'From your answers.',
        'skin_tone_label': 'Type 3',
        'skin_tone_description': 'Type 3 of 6 on the Fitzpatrick scale.',
        'concerns': [
          {
            'name': oily ? 'oiliness' : 'dryness',
            'display_name': oily ? 'Oiliness' : 'Dryness',
            'severity': 'mild',
          },
        ],
        'dermatologist_message': null,
        'changing_spot_warning': null,
      },
    });
  }

  static const _ingredients = [
    {
      'id': 1,
      'name': 'Retinol',
      'description': null,
      'avoid_during_pregnancy': true,
      'kind': 'active',
    },
    {
      'id': 2,
      'name': 'Fragrance',
      'description': null,
      'avoid_during_pregnancy': false,
      'kind': 'allergen',
    },
    {
      'id': 5,
      'name': 'Essential Oils',
      'description': null,
      'avoid_during_pregnancy': false,
      'kind': 'allergen',
    },
  ];

  Map<String, Object?> _allergies(Account a) => {
    'ingredients': [
      for (final i in _ingredients)
        if (a.allergyIds.contains(i['id']))
          {'id': i['id'], 'name': i['name'], 'kind': i['kind']},
    ],
    'other_allergies_notes': a.allergyNotes,
  };

  FakeAnswer _putAllergies(SeenRequest r, Account a) {
    final b = _body(r);
    a
      ..allergyIds = {for (final id in b['ingredient_ids'] as List) id as int}
      ..allergyNotes = b['other_allergies_notes'] as String?;
    return FakeAnswer(200, _allergies(a));
  }

  int _unread(Account a) => a.inbox.where((n) => n['is_read'] == false).length;

  FakeAnswer _notifications(SeenRequest r, Account a) {
    final limit = int.tryParse('${r.query['limit'] ?? 20}') ?? 20;
    final before = r.query['before_id'] as int?;
    final rows = [
      for (final n in a.inbox)
        if (before == null || (n['id']! as int) < before) n,
    ];
    final page = rows.take(limit).toList();
    return FakeAnswer(200, {
      'notifications': [for (final n in page) Map.of(n)],
      'unread_count': _unread(a),
      'next_before_id': rows.length > limit ? page.last['id'] : null,
    });
  }

  FakeAnswer _deleteMe(SeenRequest r, Account a) {
    final b = _body(r);
    final proven = a.password != null
        ? b['password'] == a.password
        : (b['google_id_token'] as String?)?.contains('|${a.email}|') ?? false;
    if (!proven) {
      return FakeAnswer(
        403,
        errorBody('reauthentication_failed', 'Incorrect password.'),
      );
    }
    endSessions(a.email);
    devices.removeWhere((_, who) => who == a);
    accounts.remove(a.email);
    return const FakeAnswer(204);
  }
}

class Account {
  Account({
    required this.id,
    required this.email,
    required this.name,
    this.password,
    this.verified = false,
    this.provider = 'email',
    this.google = false,
  });

  final int id;
  final String email;
  String name;
  String? password;
  bool verified;
  final String provider;
  bool google;
  String? phone;
  String timezone = 'UTC';
  bool pregnant = false;
  int? quizVersion;
  Map<String, Object?>? quizAnswers;
  Set<int> allergyIds = {};
  String? allergyNotes;
  Map<String, Object?> location = {
    'latitude': null,
    'longitude': null,
    'updated_at': null,
  };
  final Map<String, Object?> reminders = {
    'enabled': true,
    'daily_forecast': true,
    'appointment_reminders': true,
    'morning_time': '08:00',
    'evening_time': '21:00',
  };
  final List<Map<String, Object?>> inbox = [];
  final care = CareState();
}

/// One phone: its secure storage and its Firebase side survive app restarts.
class Phone {
  Phone(this.name) {
    push.address = '$name-address-1';
  }

  final String name;
  late final JourneyPush push = JourneyPush(name);

  /// The phone's secure storage (the saved login).
  final store = MemoryTokenStore();

  /// Every push Firebase handed to this phone (open or not).
  final List<PushMessage> delivered = [];

  /// The app is on screen (pushes then reach it directly; otherwise only the tray has them).
  bool appOpen = false;
}

/// FakePush as real Firebase behaves: after the address is deleted (sign-out), asking for it again
/// makes a NEW one (seen on the emulator in Step 8.4: a new device row after logging in again).
class JourneyPush extends FakePush {
  JourneyPush(this.name);

  final String name;
  int _made = 1;

  @override
  Future<String?> token() async => address ??= '$name-address-${++_made}';
}
