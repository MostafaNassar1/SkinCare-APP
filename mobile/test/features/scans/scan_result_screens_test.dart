import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/features/routine/screens/routine_screens.dart';
import 'package:skincare/features/scans/screens/progress_screen.dart';
import 'package:skincare/features/scans/screens/scan_result_screens.dart';
import 'package:skincare/features/scans/screens/scan_tab.dart';

import '../../support/fake_backend.dart';
import '../../support/scan_answers.dart';
import '../routine/routine_screens_test.dart' show openToday, tap;
import 'scan_screens_test.dart' show openScan, takeAndSend;

/// The app on the Scan tab with these scans in the list.
Future<FakeBackend> openList(
  WidgetTester tester, {
  Map<String, Object?>? page,
  void Function(FakeBackend backend)? before,
}) async {
  final backend = await openToday(
    tester,
    before: (backend) {
      backend
        ..on('GET /me/scans', FakeAnswer(200, page ?? scanPageJson([9, 8])))
        ..on('GET /me/scans/9', FakeAnswer(200, scanJson(id: 9)))
        ..on('GET /me/scans/progress', FakeAnswer(200, progressJson()));
      before?.call(backend);
    },
  );
  await tester.tap(find.bySemanticsLabel('Scan'));
  await tester.pumpAndSettle();
  return backend;
}

Map<String, Object?> twoPointsProgress() => {
  ...progressJson(),
  'points': [
    {
      'scan_id': 6,
      'scanned_at': '2026-11-20T10:00:00Z',
      'spots': 8,
      'wrinkle_percent': 0.5,
      'comparable': false,
    },
    {
      'scan_id': 7,
      'scanned_at': '2026-12-04T10:00:00Z',
      'spots': 3,
      'wrinkle_percent': 0.4,
      'comparable': true,
    },
  ],
  'spots': {
    'result': 'fewer',
    'message': 'Fewer visible spots than at the start of this period.',
    'days': 3,
    'days_needed': 3,
  },
};

void main() {
  group('50 My scans and 52 No scans yet', () {
    testWidgets('no scans: the olive branch and "Take a scan"', (tester) async {
      await openList(tester, page: scanPageJson([]));

      expect(find.byType(NoScansYet), findsOneWidget);
      expect(find.text('Take a scan'), findsOneWidget);
      expect(
        find.text('Progress'),
        findsNothing,
        reason: 'nothing to compare yet',
      );
    });

    testWidgets('newest first: date, concerns, spots; a row opens its result', (
      tester,
    ) async {
      final backend = await openList(tester);

      expect(find.byType(ScanRow), findsNWidgets(2));
      expect(
        find.bySemanticsLabel(
          RegExp(r'^Friday 4 December\. Acne\. 3 spots\.$'),
        ),
        findsNWidgets(2),
      );
      expect(find.text('New scan'), findsOneWidget);

      await tester.tap(find.byType(ScanRow).first);
      await tester.pumpAndSettle();

      expect(find.byType(ScanResultScreen), findsOneWidget);
      expect(backend.count('GET /me/scans/9'), 1);
      expect(find.text('3 visible spots detected.'), findsOneWidget);
    });

    testWidgets('a row without concerns says so', (tester) async {
      await openList(
        tester,
        page: {
          'scans': [scanSummaryJson(id: 9, concerns: [], spotCount: 1)],
          'next_before_id': null,
        },
      );

      expect(find.text('No visible concern'), findsOneWidget);
      expect(find.text('1 spot'), findsOneWidget);
    });
  });

  group('48 the result', () {
    testWidgets(
      'after a scan: the badge, then the result; marks can be hidden',
      (tester) async {
        await openScan(
          tester,
          agreed: true,
          before: (backend) => backend.on(
            'POST /me/scans',
            FakeAnswer(201, newScanJson(achievements: [firstScanBadge()])),
          ),
        );
        await takeAndSend(tester);

        expect(find.text('New badge'), findsOneWidget);
        expect(find.text('You took your first skin scan.'), findsOneWidget);
        await tap(tester, 'Great!');

        expect(find.text('3 visible spots detected.'), findsOneWidget);
        expect(find.text('Acne'), findsOneWidget);
        expect(find.text('We recommend seeing a dermatologist'), findsNothing);

        expect(find.text('Marks on'), findsOneWidget);
        expect(
          find
              .byType(CustomPaint)
              .evaluate()
              .where((e) => (e.widget as CustomPaint).painter is MarksPainter),
          hasLength(1),
        );
        await tester.tap(find.text('Marks on'));
        await tester.pumpAndSettle();
        expect(find.text('Marks off'), findsOneWidget);
        expect(
          find
              .byType(CustomPaint)
              .evaluate()
              .where((e) => (e.widget as CustomPaint).painter is MarksPainter),
          isEmpty,
        );
      },
    );

    testWidgets(
      'a severe concern: the server\'s advice and the clinic button',
      (tester) async {
        await openScan(
          tester,
          agreed: true,
          before: (backend) => backend.on(
            'POST /me/scans',
            FakeAnswer(
              201,
              newScanJson(
                seeDermatologist: true,
                concerns: [scanConcernJson('acne', 'Acne', 'severe')],
              ),
            ),
          ),
        );
        await takeAndSend(tester);

        expect(
          find.text('We recommend seeing a dermatologist'),
          findsOneWidget,
        );
        expect(find.text(severeAdvice), findsOneWidget);
        expect(find.text('Find a clinic near me'), findsOneWidget);
      },
    );

    testWidgets('"See my updated routine" opens Your skin today', (
      tester,
    ) async {
      await openList(tester);
      await tester.tap(find.byType(ScanRow).first);
      await tester.pumpAndSettle();

      await tap(tester, 'See my updated routine');

      expect(find.byType(SkinTodayScreen), findsOneWidget);
    });

    testWidgets('deleted on another phone: said plainly', (tester) async {
      await openList(
        tester,
        before: (backend) =>
            backend.answers['GET /me/scans/9'] = [scanNotFound],
      );
      await tester.tap(find.byType(ScanRow).first);
      await tester.pumpAndSettle();

      expect(find.text('This scan was deleted'), findsOneWidget);
    });
  });

  group('49 about this scan', () {
    testWidgets('what was looked at, the marks, the disclaimer; delete', (
      tester,
    ) async {
      final backend = await openList(
        tester,
        before: (backend) =>
            backend.on('DELETE /me/scans/9', const FakeAnswer(204)),
      );
      await tester.tap(find.byType(ScanRow).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tap(tester, 'About this scan');

      expect(find.text('Visible spots'), findsOneWidget);
      expect(find.text('Shown on the photo'), findsOneWidget);
      expect(find.text('Spot that looks like a whitehead'), findsOneWidget);
      expect(find.text('Spot that looks like a pustule'), findsOneWidget);
      expect(find.text('This is not a medical diagnosis.'), findsOneWidget);

      backend.answers['GET /me/scans'] = [
        FakeAnswer(200, scanPageJson([8])),
      ];
      await tap(tester, 'Delete this scan');
      expect(find.text('Delete this scan?'), findsOneWidget);
      await tap(tester, 'Delete');

      expect(backend.count('DELETE /me/scans/9'), 1);
      expect(find.byType(ScanTab), findsOneWidget);
      expect(find.text('Scan deleted'), findsOneWidget);
      expect(
        find.byType(ScanRow),
        findsOneWidget,
        reason: 'the list was read again',
      );
    });

    testWidgets('Cancel deletes nothing', (tester) async {
      final backend = await openList(tester);
      await tester.tap(find.byType(ScanRow).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tap(tester, 'Delete this scan');
      await tap(tester, 'Cancel');

      expect(backend.count('DELETE /me/scans/9'), 0);
      expect(find.byType(ScanResultScreen), findsOneWidget);
    });
  });

  group('51 progress', () {
    testWidgets('the server\'s trends; another period is asked for', (
      tester,
    ) async {
      final backend = await openList(
        tester,
        before: (backend) => backend.answers['GET /me/scans/progress'] = [
          FakeAnswer(200, twoPointsProgress()),
        ],
      );
      await tap(tester, 'Progress');

      expect(find.byType(ProgressScreen), findsOneWidget);
      expect(find.text('Fewer'), findsOneWidget);
      expect(
        find.text('Fewer visible spots than at the start of this period.'),
        findsOneWidget,
      );
      expect(find.text('About the same'), findsOneWidget);
      expect(
        find.text(
          'Lighter dot: a photo with less detail, not counted in the trend.',
        ),
        findsNWidgets(2),
      );
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is Semantics &&
              (w.properties.label ?? '').startsWith('Visible spots, 2 scans') &&
              w.properties.label!.endsWith('from 8 spots to 3 spots.'),
        ),
        findsOneWidget,
        reason: 'the chart is read out in words',
      );
      expect(backend.seen.last.query['days'], 90);

      await tap(tester, '30 days');
      expect(backend.seen.last.query['days'], 30);
    });
  });

  testWidgets('48, 49, 50 and 51 at 200 % on 360x640', (tester) async {
    tester.view.physicalSize = const Size(720, 1280);
    tester.view.devicePixelRatio = 2;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await openList(
      tester,
      before: (backend) => backend.answers['GET /me/scans/progress'] = [
        FakeAnswer(200, twoPointsProgress()),
      ],
    );
    expect(tester.takeException(), isNull);

    await tester.tap(find.byType(ScanRow).first);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tap(tester, 'About this scan');
    expect(tester.takeException(), isNull);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap(tester, 'Progress');
    expect(find.byType(ProgressScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
