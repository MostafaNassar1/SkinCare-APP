import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/core/device/face_camera.dart';
import 'package:skincare/features/scans/screens/camera_view.dart';
import 'package:skincare/features/scans/screens/consent_screens.dart';
import 'package:skincare/features/scans/screens/scan_flow_screen.dart';
import 'package:skincare/features/scans/screens/scan_result_screens.dart';
import 'package:skincare/features/scans/screens/scan_tab.dart';

import '../../support/fake_backend.dart';
import '../../support/fake_device.dart';
import '../../support/scan_answers.dart';
import '../routine/routine_screens_test.dart' show openToday, tap;

typedef Phone = ({
  FakeBackend backend,
  FakeFaceCamera camera,
  FakePhotoPicker gallery,
});

/// The app on the Scan tab, "Take a scan" tapped. [agreed]: the user already accepted the text.
Future<Phone> openScan(
  WidgetTester tester, {
  bool agreed = false,
  void Function(FakeBackend backend)? before,
}) async {
  final camera = FakeFaceCamera();
  final gallery = FakePhotoPicker();
  final backend = await openToday(
    tester,
    overrides: [
      faceCameraProvider.overrideWithValue(camera),
      photoPickerProvider.overrideWithValue(gallery),
    ],
    before: (backend) {
      backend
        ..on(
          'GET /me/scan-consent',
          FakeAnswer(200, consentJson(agreed: agreed)),
        )
        ..on(
          'POST /me/scan-consent',
          FakeAnswer(200, consentJson(agreed: true)),
        )
        ..on('GET /privacy-notice', FakeAnswer(200, privacyNoticeJson()))
        // the Scan tab: no scans yet (52)
        ..on('GET /me/scans', FakeAnswer(200, scanPageJson([])));
      before?.call(backend);
    },
  );
  await tester.tap(find.bySemanticsLabel('Scan'));
  await tester.pumpAndSettle();
  expect(find.byType(ScanTab), findsOneWidget);
  await tap(tester, 'Take a scan');
  return (backend: backend, camera: camera, gallery: gallery);
}

/// Tips → camera → shutter → "Use this photo"; the answer is awaited.
Future<void> takeAndSend(WidgetTester tester) async {
  await tap(tester, 'Open the camera');
  await tester.tap(find.bySemanticsLabel('Take the photo'));
  await tester.pumpAndSettle();
  await tap(tester, 'Use this photo');
}

/// The bytes sent with the last scan.
Object? sentPhoto(FakeBackend backend) => backend.seen
    .lastWhere((r) => r.method == 'POST' && r.path == '/me/scans')
    .body;

void main() {
  group('42 the agreement', () {
    testWidgets(
      'the first scan asks first; "I agree" sends the version shown',
      (tester) async {
        final phone = await openScan(tester);

        expect(find.byType(ConsentView), findsOneWidget);
        expect(find.text('Before your first scan'), findsOneWidget);
        expect(find.text(consentPoints.first), findsOneWidget);
        expect(
          phone.camera.opened,
          0,
          reason: 'no camera before the agreement',
        );

        await tap(tester, 'I agree');

        expect(phone.backend.count('POST /me/scan-consent'), 1);
        expect(phone.backend.seen.last.body, {
          'version': 1,
        }, reason: 'the agreement names the text that was shown');
        expect(find.byType(TipsView), findsOneWidget);
      },
    );

    testWidgets('already agreed: straight to the tips', (tester) async {
      final phone = await openScan(tester, agreed: true);

      expect(find.byType(TipsView), findsOneWidget);
      expect(phone.backend.count('POST /me/scan-consent'), 0);
    });

    testWidgets('the privacy notice opens from the agreement', (tester) async {
      await openScan(tester);

      await tap(tester, 'Read the privacy notice');

      expect(find.byType(PrivacyNoticeScreen), findsOneWidget);
      expect(find.text('Services that handle your data'), findsOneWidget);
      expect(find.text('Updated on 14 December 2026'), findsOneWidget);
    });

    testWidgets('the text cannot be read: the reason and "Try again"', (
      tester,
    ) async {
      await openScan(
        tester,
        before: (backend) =>
            backend.answers['GET /me/scan-consent'] = [ngrokEndpointOffline],
      );

      expect(find.text('Server offline'), findsOneWidget);
      expect(find.text('I agree'), findsNothing);
    });
  });

  group('43-46 taking and sending the photo', () {
    testWidgets('camera → check → analysing → saved, the photo sent as taken', (
      tester,
    ) async {
      final phone = await openScan(
        tester,
        agreed: true,
        before: (backend) => backend.on(
          'POST /me/scans',
          FakeAnswer(201, newScanJson(), const {}, const Duration(seconds: 2)),
        ),
      );
      expect(find.text('For a good scan'), findsOneWidget);
      expect(find.text('Relaxed face'), findsOneWidget);

      await tap(tester, 'Open the camera');
      expect(find.byKey(const ValueKey('fake-camera-preview')), findsOneWidget);
      expect(find.text('Fit your face inside the oval'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Take the photo'));
      await tester.pumpAndSettle();
      expect(find.text('Is it sharp and well lit?'), findsOneWidget);
      expect(phone.camera.sessions.single.closed, isTrue, reason: 'released');

      await tester.tap(find.text('Use this photo'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Analysing your photo'), findsOneWidget);
      expect(
        find.text('Photo sent'),
        findsOneWidget,
        reason: 'the upload is over',
      );

      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('3 visible spots detected.'), findsOneWidget);
      expect(sentPhoto(phone.backend), same(phone.camera.photo));
      expect(phone.backend.count('POST /me/scans'), 1);

      expect(
        find.byType(ScanResultScreen),
        findsOneWidget,
        reason: '48 replaces the flow',
      );
      expect(
        phone.backend.count('GET /me/scans/7'),
        0,
        reason: 'shown from the answer',
      );

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(
        find.byType(ScanTab),
        findsOneWidget,
        reason: 'Back: the tab, not the flow',
      );
    });

    testWidgets('Android back goes one stage back', (tester) async {
      await openScan(tester, agreed: true);
      await tap(tester, 'Open the camera');
      await tester.tap(find.bySemanticsLabel('Take the photo'));
      await tester.pumpAndSettle();

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(CameraView), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(TipsView), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(ScanTab), findsOneWidget);
    });

    testWidgets(
      'a gallery photo goes to the check; closing the gallery stays',
      (tester) async {
        final phone = await openScan(
          tester,
          agreed: true,
          before: (backend) =>
              backend.on('POST /me/scans', FakeAnswer(201, newScanJson())),
        );
        phone.gallery.next = null;
        await tap(tester, 'Choose a photo instead');
        expect(find.byType(TipsView), findsOneWidget);

        phone.gallery.next = jpegBytes(seed: 4);
        await tap(tester, 'Choose a photo instead');
        expect(find.byType(CheckPhotoView), findsOneWidget);
        expect(phone.camera.opened, 0);

        await tap(tester, 'Use this photo');
        expect(sentPhoto(phone.backend), jpegBytes(seed: 4));
      },
    );

    testWidgets('the other camera: the switch opens the back one', (
      tester,
    ) async {
      final phone = await openScan(tester, agreed: true);
      await tap(tester, 'Open the camera');

      await tester.tap(find.byTooltip('Use the back camera'));
      await tester.pumpAndSettle();

      expect(phone.camera.sessions.first.closed, isTrue);
      expect(phone.camera.sessions.last.front, isFalse);
      expect(find.byTooltip('Use the front camera'), findsOneWidget);
    });

    testWidgets('the camera is given back while the app is in the background', (
      tester,
    ) async {
      final phone = await openScan(tester, agreed: true);
      await tap(tester, 'Open the camera');

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pumpAndSettle();
      expect(phone.camera.sessions.single.closed, isTrue);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(phone.camera.sessions, hasLength(2));
      expect(phone.camera.sessions.last.closed, isFalse);
      expect(find.bySemanticsLabel('Take the photo'), findsOneWidget);
    });

    testWidgets('camera not allowed: settings, or a photo from the gallery', (
      tester,
    ) async {
      final phone = await openScan(tester, agreed: true);
      phone.camera.problem = CameraProblem.denied;
      await tap(tester, 'Open the camera');

      expect(find.text('Camera not allowed'), findsOneWidget);
      await tap(tester, 'Open settings');
      expect(phone.camera.settingsOpened, 1);

      await tap(tester, 'Choose a photo instead');
      expect(find.byType(CheckPhotoView), findsOneWidget);
    });
  });

  group('47 and the other answers', () {
    testWidgets('refused: every problem in the server\'s words, then retake', (
      tester,
    ) async {
      final phone = await openScan(
        tester,
        agreed: true,
        before: (backend) => backend
          ..on(
            'POST /me/scans',
            photoRefused(['photo_too_dark', 'photo_blurry']),
          )
          ..on('POST /me/scans', FakeAnswer(201, newScanJson())),
      );
      await takeAndSend(tester);

      expect(find.text("Let's try that again"), findsOneWidget);
      expect(find.text(photoRefusedMessage), findsOneWidget);
      expect(find.text('Problem photo_blurry.'), findsOneWidget);

      await tap(tester, 'Retake the photo');
      expect(find.byType(CameraView), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Take the photo'));
      await tester.pumpAndSettle();
      await tap(tester, 'Use this photo');

      expect(phone.backend.count('POST /me/scans'), 2);
      expect(find.text('3 visible spots detected.'), findsOneWidget);
    });

    testWidgets('a refused gallery photo offers another gallery photo', (
      tester,
    ) async {
      final phone = await openScan(
        tester,
        agreed: true,
        before: (backend) => backend.on('POST /me/scans', photoRefused()),
      );
      await tap(tester, 'Choose a photo instead');
      await tap(tester, 'Use this photo');

      await tap(tester, 'Choose another photo');

      expect(phone.gallery.opened, 2);
      expect(find.byType(CheckPhotoView), findsOneWidget);
    });

    testWidgets(
      'the agreement was withdrawn elsewhere: asked, then the SAME photo',
      (tester) async {
        final phone = await openScan(
          tester,
          agreed: true,
          before: (backend) => backend
            ..on('POST /me/scans', consentRequired)
            ..on('POST /me/scans', FakeAnswer(201, newScanJson())),
        );
        phone.backend.answers['GET /me/scan-consent'] = [
          FakeAnswer(200, consentJson()),
        ];
        await takeAndSend(tester);

        expect(find.byType(ConsentView), findsOneWidget);
        await tap(tester, 'I agree');

        expect(phone.backend.count('POST /me/scans'), 2);
        expect(sentPhoto(phone.backend), same(phone.camera.photo));
        expect(find.text('3 visible spots detected.'), findsOneWidget);
      },
    );

    testWidgets('no answer: the reason, and "Try again" sends the same photo', (
      tester,
    ) async {
      final phone = await openScan(
        tester,
        agreed: true,
        before: (backend) => backend
          ..on('POST /me/scans', ngrokBackendStopped)
          ..on('POST /me/scans', FakeAnswer(201, newScanJson())),
      );
      await takeAndSend(tester);

      expect(find.text('Server offline'), findsOneWidget);
      await tap(tester, 'Try again');

      expect(phone.backend.count('POST /me/scans'), 2);
      expect(sentPhoto(phone.backend), same(phone.camera.photo));
      expect(find.text('3 visible spots detected.'), findsOneWidget);
    });
  });

  group('large text on a small phone', () {
    Future<void> small(WidgetTester tester) async {
      tester.view.physicalSize = const Size(720, 1280);
      tester.view.devicePixelRatio = 2;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    }

    testWidgets('42, 43, 45 and 47 at 200 % on 360x640', (tester) async {
      await small(tester);
      await openScan(
        tester,
        before: (backend) => backend.on(
          'POST /me/scans',
          photoRefused(['photo_too_dark', 'face_turned']),
        ),
      );
      expect(tester.takeException(), isNull);

      await tap(tester, 'I agree');
      expect(find.byType(TipsView), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tap(tester, 'Open the camera');
      await tester.tap(find.bySemanticsLabel('Take the photo'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tap(tester, 'Use this photo');
      expect(find.text("Let's try that again"), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('46 at 200 %', (tester) async {
      await small(tester);
      await openScan(
        tester,
        agreed: true,
        before: (backend) => backend.on(
          'POST /me/scans',
          FakeAnswer(201, newScanJson(), const {}, const Duration(seconds: 1)),
        ),
      );
      await tap(tester, 'Open the camera');
      await tester.tap(find.bySemanticsLabel('Take the photo'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use this photo'));
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('Analysing your photo'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
    });
  });
}
