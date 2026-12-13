part of 'pretend_server.dart';

// Daily care for the whole-app journeys (Phase 5 Step 8.1): recommendations, the saved routine,
// ticks and the streak, the safety pause, the calendar and the appointment tracker. Same idea as
// the account part: it REMEMBERS and follows the real backend's rules (CLAUDE.md, Phase 3 Step 2,
// Phase 2 Steps 9-11), in the JSON shapes of test/support/*_answers.dart, which were checked against
// the real server. "Today" is the test machine's real date, as on the phone.

const _weekdays = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];

String _dayKey(DateTime day) => DateFormatKey.of(day);

/// The night treatment's days: today and two days later and four days later, so the journeys
/// never depend on the weekday they run on (bug PR #10).
List<String> retinolDays() {
  final today = DateTime.now().weekday - 1;
  final picked = {today, (today + 2) % 7, (today + 4) % 7};
  return [
    for (var i = 0; i < 7; i++)
      if (picked.contains(i)) _weekdays[i],
  ];
}

/// One product of the small catalogue: [retinol] = contains Retinol (ingredient 1).
class CatalogueProduct {
  const CatalogueProduct(
    this.id,
    this.brand,
    this.name, {
    this.retinol = false,
  });
  final int id;
  final String brand;
  final String name;
  final bool retinol;

  Map<String, Object?> json() => productJson(id, name, brand: brand);
}

class _Recommended {
  const _Recommended(
    this.timeOfDay,
    this.mappingId,
    this.title,
    this.category,
    this.products, {
    this.nightTreatment = false,
  });
  final String timeOfDay;
  final int mappingId;
  final String title;
  final String category;
  final List<CatalogueProduct> products;
  final bool nightTreatment;

  List<String> get days => nightTreatment ? retinolDays() : _weekdays;
}

const _foaming = CatalogueProduct(11, 'CeraVe', 'Foaming Cleanser');
const _gentle = CatalogueProduct(12, 'Cetaphil', 'Gentle Gel');
const _sunscreen = CatalogueProduct(31, 'La Roche-Posay', 'UV Fluid SPF 50');
const _retinolSerum = CatalogueProduct(
  91,
  'La Roche-Posay',
  'Retinol B3 Serum',
  retinol: true,
);

const _catalogue = [
  _Recommended('morning', 1, 'Cleanse', 'cleanse', [_foaming, _gentle]),
  _Recommended('morning', 3, 'Sunscreen', 'protect', [_sunscreen]),
  _Recommended('evening', 1, 'Cleanse', 'cleanse', [_foaming]),
  _Recommended('evening', 9, 'Anti-Aging Treatment', 'treat', [
    _retinolSerum,
  ], nightTreatment: true),
];

/// A step of the saved routine.
class SavedStep {
  SavedStep({
    required this.id,
    required this.timeOfDay,
    required this.mappingId,
    required this.title,
    required this.category,
    required this.product,
    required this.days,
    required this.hasProduct,
  });

  final int id;
  final String timeOfDay;
  final int mappingId;
  final String title;
  final String category;
  final CatalogueProduct product;
  final List<String> days;
  bool hasProduct;

  String get productName => '${product.brand} ${product.name}';
}

/// What an account keeps of its daily care.
class CareState {
  List<SavedStep>? routine; // null = never saved
  final Set<int> doneToday = {}; // step ids ticked today
  int totalLogs = 0;
  final List<Map<String, Object?>> appointments = [];

  /// Today's ticks on [routine]'s scheduled steps.
  bool completeToday(bool Function(SavedStep) scheduled) {
    final steps = (routine ?? []).where(scheduled).toList();
    return steps.isNotEmpty && steps.every((s) => doneToday.contains(s.id));
  }
}

extension _Care on PretendServer {
  void _careRoutes() {
    _private('GET /me/recommendations', (r, a) => FakeAnswer(200, _recs(a)));
    _private('GET /me/routine', _routine);
    _private('PUT /me/routine', _saveRoutine);
    _private('GET /me/streak', (r, a) => FakeAnswer(200, _streak(a)));
    _private('GET /me/achievements', (r, a) => FakeAnswer(200, _badges(a)));
    _private(
      'GET /me/skin-forecast',
      (r, a) => FakeAnswer(
        200,
        forecastJson(made: false, hasLocation: a.location['latitude'] != null),
      ),
    );
    _public('GET /skin-tips', (_) => const FakeAnswer(200, skinTipsJson));
    _private('GET /me/referral', (r, a) => FakeAnswer(200, noReferralJson()));
    _private('GET /me/routine/paused', (r, a) {
      final unsafe = [
        for (final s in a.care.routine ?? <SavedStep>[])
          if (_unsafe(a, s))
            unsafeStepJson(
              id: s.id,
              mappingId: s.mappingId,
              title: s.title,
              productName: s.productName,
              // during a pregnancy no retinol-free product exists for this step
              canChooseAnother: false,
            ),
      ];
      return FakeAnswer(200, pausedForSafetyJson(unsafe));
    });
    _private('GET /me/calendar', _calendar);
    _public(
      'GET /places/search',
      (r) => FakeAnswer(200, {
        'attribution': osm,
        'places': [
          if ('${r.query['q']}'.toLowerCase().contains('ros'))
            {
              ...markerJson(
                id: 40,
                name: 'Rosary Sisters Hospital',
                category: 'hospital',
              ),
              'distance_km': null,
            },
        ],
      }),
    );
    _private('GET /me/appointments', (r, a) {
      final now = DateTime.now();
      final upcoming = r.query['when'] != 'past';
      final rows = [
        for (final x in a.care.appointments)
          if (upcoming ==
              (x['status'] == 'scheduled' &&
                  !(x['at']! as DateTime).isBefore(now)))
            x,
      ]..sort((p, q) => (p['at']! as DateTime).compareTo(q['at']! as DateTime));
      return FakeAnswer(200, [
        for (final x in upcoming ? rows : rows.reversed) _appointment(x),
      ]);
    });
    _private('POST /me/appointments', (r, a) {
      final b = _body(r);
      if (b['place_id'] != 40) {
        return FakeAnswer(404, errorBody('place_not_found', 'Not found.'));
      }
      final at = DateTime.parse(b['appointment_at']! as String);
      final refused = _badTime(at);
      if (refused != null) return refused;
      final x = <String, Object?>{
        'id': ++_counter,
        'status': 'scheduled',
        'at': at,
        'doctor': b['doctor_name'],
        'notes': b['notes'],
      };
      a.care.appointments.add(x);
      return FakeAnswer(201, _appointment(x));
    });
    for (var id = 1; id <= 80; id++) {
      _stepRoutes(id);
      _appointmentRoutes(id);
    }
  }

  // ------------------------------------------------------------ recommendations

  List<_Recommended> _offered(Account a) => [
    for (final step in _catalogue)
      if (!(a.pregnant && step.products.every((p) => p.retinol))) step,
  ];

  Map<String, Object?> _recs(Account a) => recommendationsJson(
    steps: [
      for (final s in _offered(a))
        recommendedStepJson(
          s.timeOfDay,
          s.mappingId,
          s.title,
          category: s.category,
          days: s.days,
          products: [
            for (final p in s.products)
              if (!(a.pregnant && p.retinol)) p.json(),
          ],
        ),
    ],
    skipped: [
      if (a.pregnant)
        {
          'time_of_day': 'evening',
          'title': 'Anti-Aging Treatment',
          'concerns': <String>[],
          'reason': 'pregnancy',
          'message':
              'Retinoids are not advised during pregnancy or breastfeeding.',
        },
    ],
  )..['concerns'] = [concernJson('oiliness', 'Oiliness', 'mild')];

  // ------------------------------------------------------------ the routine

  /// Paused for safety: a pregnancy declared after the routine was saved (Phase 3 Step 5.6),
  /// un-paused at once when the answer is corrected, solved for good by saving the routine.
  bool _unsafe(Account a, SavedStep s) => a.pregnant && s.product.retinol;

  bool _scheduled(Account a, SavedStep s) =>
      s.hasProduct &&
      !_unsafe(a, s) &&
      s.days.contains(_weekdays[DateTime.now().weekday - 1]);

  Map<String, Object?> _stepJson(Account a, SavedStep s) => {
    ...routineStepJson(
      s.id,
      s.timeOfDay,
      s.mappingId,
      s.title,
      category: s.category,
      product: s.product.json(),
      days: s.days,
      needsProduct: !s.hasProduct,
      done: a.care.doneToday.contains(s.id),
      scheduled: _scheduled(a, s),
      paused: _unsafe(a, s),
      pauseReason: 'safety',
    ),
  };

  Map<String, Object?> _day(Account a) {
    final steps = a.care.routine!;
    final day = routineDayJson(
      morning: [
        for (final s in steps)
          if (s.timeOfDay == 'morning') _stepJson(a, s),
      ],
      evening: [
        for (final s in steps)
          if (s.timeOfDay == 'evening') _stepJson(a, s),
      ],
    );
    return {...day, 'date': _dayKey(DateTime.now())};
  }

  FakeAnswer _routine(SeenRequest r, Account a) => a.care.routine == null
      ? const FakeAnswer(404, noRoutineError)
      : FakeAnswer(200, _day(a));

  FakeAnswer _saveRoutine(SeenRequest r, Account a) {
    final sent = (_body(r)['steps']! as List).cast<Map<String, Object?>>();
    if (sent.isEmpty) {
      return FakeAnswer(422, errorBody('empty_routine', 'Choose a step.'));
    }
    final offered = _offered(a);
    final old = a.care.routine ?? [];
    final saved = <SavedStep>[];
    final keptTicks = <int>{};
    for (final step in sent) {
      final rec = offered
          .where(
            (s) =>
                s.timeOfDay == step['time_of_day'] &&
                s.mappingId == step['mapping_id'],
          )
          .firstOrNull;
      if (rec == null) {
        return FakeAnswer(422, errorBody('unknown_step', 'Unknown step.'));
      }
      final product = rec.products
          .where((p) => p.id == step['product_id'])
          .firstOrNull;
      if (product == null || (a.pregnant && product.retinol)) {
        return FakeAnswer(
          422,
          errorBody('product_not_suitable', 'Not suitable.'),
        );
      }
      final id = ++_counter;
      final before = old
          .where(
            (s) => s.timeOfDay == rec.timeOfDay && s.mappingId == rec.mappingId,
          )
          .firstOrNull;
      // today's ticks move to the new version
      if (before != null && a.care.doneToday.contains(before.id)) {
        keptTicks.add(id);
      }
      saved.add(
        SavedStep(
          id: id,
          timeOfDay: rec.timeOfDay,
          mappingId: rec.mappingId,
          title: rec.title,
          category: rec.category,
          product: product,
          days: (step['days'] as List?)?.cast<String>() ?? rec.days,
          hasProduct: step['has_product'] != false,
        ),
      );
    }
    a.care
      ..routine = saved
      ..doneToday.clear()
      ..doneToday.addAll(keptTicks);
    return FakeAnswer(200, routineSavedJson(_day(a)));
  }

  void _stepRoutes(int id) {
    SavedStep? find(Account a) =>
        (a.care.routine ?? []).where((s) => s.id == id).firstOrNull;
    FakeAnswer? refuse(Account a, SavedStep? s) {
      if (s == null) {
        return FakeAnswer(404, errorBody('step_not_found', 'Not found.'));
      }
      if (_unsafe(a, s)) {
        return FakeAnswer(409, errorBody('step_paused', 'Paused.'));
      }
      if (!s.hasProduct) {
        return FakeAnswer(409, errorBody('product_not_ready', 'Not yet.'));
      }
      if (!_scheduled(a, s)) {
        return FakeAnswer(
          409,
          errorBody('step_not_scheduled_today', 'Not today.'),
        );
      }
      return null;
    }

    _private('POST /me/routine/steps/$id/log', (r, a) {
      final s = find(a);
      final refused = refuse(a, s);
      if (refused != null) return refused;
      if (a.care.doneToday.add(id)) a.care.totalLogs += 1;
      return FakeAnswer(200, stepLoggedJson(_day(a)));
    });
    _private('DELETE /me/routine/steps/$id/log', (r, a) {
      final s = find(a);
      final refused = refuse(a, s);
      if (refused != null) return refused;
      if (a.care.doneToday.remove(id)) a.care.totalLogs -= 1;
      return FakeAnswer(200, stepLoggedJson(_day(a)));
    });
    _private('POST /me/routine/steps/$id/product-ready', (r, a) {
      final s = find(a);
      if (s == null) {
        return FakeAnswer(404, errorBody('step_not_found', 'Not found.'));
      }
      s.hasProduct = true;
      return FakeAnswer(200, _day(a));
    });
  }

  /// No history before today in these journeys: the streak is today alone.
  Map<String, Object?> _streak(Account a) {
    final complete = a.care.completeToday((s) => _scheduled(a, s));
    return streakJson(
      current: complete ? 1 : 0,
      longest: complete ? 1 : 0,
      todayComplete: complete,
    );
  }

  List<Map<String, Object?>> _badges(Account a) {
    final current = _streak(a)['current_days']! as int;
    return [
      myAchievementJson(1, '3-Day Streak', criteriaValue: 3, progress: current),
      {
        ...myAchievementJson(
          2,
          'Consistent Care',
          criteriaValue: 20,
          progress: a.care.totalLogs,
        ),
        'criteria_type': 'routine_adherence',
      },
    ];
  }

  // ------------------------------------------------------------ calendar

  FakeAnswer _calendar(SeenRequest r, Account a) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final parts = '${r.query['month']}'.split('-');
    final year = int.parse(parts[0]);
    final month = int.parse(parts[1]);
    final routine = a.care.routine;
    final days = <int, (String?, int, int)>{};
    for (var d = 1; d <= DateTime(year, month + 1, 0).day; d++) {
      final day = DateTime(year, month, d);
      if (routine == null || day.isBefore(today)) continue; // saved today
      final weekday = _weekdays[day.weekday - 1];
      final planned = routine
          .where((s) => s.hasProduct && !_unsafe(a, s))
          .where((s) => s.days.contains(weekday))
          .toList();
      if (day == today) {
        final scheduled = routine.where((s) => _scheduled(a, s)).toList();
        final done = scheduled
            .where((s) => a.care.doneToday.contains(s.id))
            .length;
        days[d] = (
          scheduled.isEmpty
              ? 'rest'
              : done == scheduled.length
              ? 'complete'
              : 'today',
          scheduled.length,
          done,
        );
      } else {
        days[d] = (planned.isEmpty ? 'rest' : 'planned', planned.length, 0);
      }
    }
    return FakeAnswer(
      200,
      calendarMonthJson(
        year: year,
        month: month,
        today: _dayKey(today),
        routine: days,
        events: [
          for (final x in a.care.appointments)
            if ((x['at']! as DateTime).toLocal().year == year &&
                (x['at']! as DateTime).toLocal().month == month)
              appointmentEventJson(
                id: x['id']! as int,
                title: x['doctor'] != null
                    ? 'Appointment with ${x['doctor']}'
                    : 'Appointment at Rosary Sisters Hospital',
                startsAt: withOffset((x['at']! as DateTime).toLocal()),
                status: x['status']! as String,
              ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------ appointments

  Map<String, Object?> _appointment(Map<String, Object?> x) => appointmentJson(
    id: x['id']! as int,
    status: x['status']! as String,
    at: (x['at']! as DateTime).toUtc().toIso8601String(),
    doctor: x['doctor'] as String?,
    notes: x['notes'] as String?,
  );

  FakeAnswer? _badTime(DateTime at) {
    final now = DateTime.now();
    if (at.isBefore(now.subtract(const Duration(days: 365))) ||
        at.isAfter(now.add(const Duration(days: 365)))) {
      return FakeAnswer(
        422,
        errorBody('invalid_appointment_time', 'Within a year, please.'),
      );
    }
    return null;
  }

  void _appointmentRoutes(int id) {
    final path = '/me/appointments/$id';
    Map<String, Object?>? find(Account a) =>
        a.care.appointments.where((x) => x['id'] == id).firstOrNull;
    FakeAnswer missing() =>
        FakeAnswer(404, errorBody('appointment_not_found', 'Not found.'));

    _private('GET $path', (r, a) {
      final x = find(a);
      return x == null ? missing() : FakeAnswer(200, _appointment(x));
    });
    _private('PATCH $path', (r, a) {
      final x = find(a);
      if (x == null) return missing();
      final b = _body(r);
      if (b.containsKey('appointment_at')) {
        final at = DateTime.parse(b['appointment_at']! as String);
        final refused = _badTime(at);
        if (refused != null) return refused;
        x['at'] = at;
      }
      if (b.containsKey('doctor_name')) x['doctor'] = b['doctor_name'];
      if (b.containsKey('notes')) x['notes'] = b['notes'];
      return FakeAnswer(200, _appointment(x));
    });
    _private('DELETE $path', (r, a) {
      final x = find(a);
      if (x == null) return missing();
      a.care.appointments.remove(x);
      return const FakeAnswer(204);
    });
    _private('POST $path/cancel', (r, a) {
      final x = find(a);
      if (x == null) return missing();
      if (x['status'] != 'scheduled') {
        return FakeAnswer(409, errorBody('appointment_closed', 'Closed.'));
      }
      x['status'] = 'cancelled';
      return FakeAnswer(200, _appointment(x));
    });
    _private('POST $path/complete', (r, a) {
      final x = find(a);
      if (x == null) return missing();
      if (x['status'] != 'scheduled') {
        return FakeAnswer(409, errorBody('appointment_closed', 'Closed.'));
      }
      if ((x['at']! as DateTime).isAfter(DateTime.now())) {
        return FakeAnswer(409, errorBody('appointment_not_yet', 'Not yet.'));
      }
      x['status'] = 'completed';
      return FakeAnswer(200, _appointment(x));
    });
  }
}

/// 2026-12-12, as the server writes dates.
abstract final class DateFormatKey {
  static String of(DateTime day) =>
      '${day.year}-${day.month.toString().padLeft(2, '0')}-'
      '${day.day.toString().padLeft(2, '0')}';
}
