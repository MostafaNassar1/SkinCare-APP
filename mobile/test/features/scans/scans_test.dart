import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/core/care_signal.dart';
import 'package:skincare/core/network/api_exception.dart';
import 'package:skincare/features/scans/controllers/scan_controllers.dart';
import 'package:skincare/features/scans/data/scans_repository.dart';

import '../../support/fake_backend.dart';
import '../../support/fake_device.dart';
import '../../support/scan_answers.dart';
import '../auth/auth_test_support.dart';
import '../routine/routine_test.dart' show settle, signedIn;

/// From now on [route] answers [answer] (the fake backend repeats its last answer).
void answerNow(AuthHarness h, String route, FakeAnswer answer) =>
    h.backend.answers[route] = [answer];

int care(AuthHarness h) => h.container.read(careChangedSignalProvider);
int scansChanged(AuthHarness h) => h.container.read(scansChangedSignalProvider);

/// The bytes the app sent with the last scan.
Object? sentPhoto(AuthHarness h) => h.backend.seen
    .lastWhere((r) => r.path == '/me/scans' && r.method == 'POST')
    .body;

void main() {
  group('the repository', () {
    test('a photo is named by its first bytes', () {
      expect(photoContentType(jpegBytes()), 'image/jpeg');
      expect(
        photoContentType(Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D])),
        'image/png',
      );
      expect(
        photoContentType(Uint8List.fromList([1, 2])),
        'application/octet-stream',
        reason: 'the server answers "Please send a JPEG or PNG photo."',
      );
    });

    test('the photo is sent as it is, as the body, with its type', () async {
      final h = await signedIn();
      h.backend.on('POST /me/scans', FakeAnswer(201, newScanJson()));
      final photo = jpegBytes(seed: 9);

      await h.container.read(scansRepositoryProvider).scan(photo);

      final request = h.backend.seen.single;
      expect(request.body, same(photo), reason: 'never shrunk or re-encoded');
      expect(request.headers['content-type'], 'image/jpeg');
    });

    test('a scan answer: concerns, dots, lines, badges, referral', () async {
      final h = await signedIn();
      h.backend.on(
        'POST /me/scans',
        FakeAnswer(
          201,
          newScanJson(
            achievements: [firstScanBadge()],
            referralNeedsChoice: true,
          ),
        ),
      );

      final answer = await h.container
          .read(scansRepositoryProvider)
          .scan(jpegBytes());

      final scan = answer.scan;
      expect(scan.concerns.single.displayName, 'Acne');
      expect(scan.concerns.single.severity, 'mild');
      expect(scan.detectedSpots.message, '3 visible spots detected.');
      expect(scan.detectedSpots.spots.map((s) => s.type), [
        'whitehead',
        null,
        'pustule',
      ]);
      expect(scan.wrinkles.lines.single.last, (x: 0.35, y: 0.31));
      expect(scan.disclaimer, 'This is not a medical diagnosis.');
      expect(
        answer.newAchievements.single.earnedText,
        'You took your first skin scan.',
      );
      expect(answer.referralNeedsChoice, isTrue);
    });

    test('an answer of the wrong shape is one clear error', () async {
      final h = await signedIn();
      h.backend.on('GET /me/scans/7', const FakeAnswer(200, {'id': 7}));

      await expectLater(
        h.container.read(scansRepositoryProvider).get(7),
        throwsA(
          isA<ApiException>().having(
            (e) => e.code,
            'code',
            ApiException.unexpectedResponse,
          ),
        ),
      );
    });

    test('every problem of a refused photo is read', () {
      final failure = ApiException(
        code: 'photo_refused',
        message: photoRefusedMessage,
        status: 422,
        details: {
          'problems': [
            {'code': 'photo_too_dark', 'message': photoRefusedMessage},
            {'code': 'photo_blurry', 'message': 'The photo is blurry.'},
          ],
        },
      );
      expect(PhotoProblem.of(failure).map((p) => p.code), [
        'photo_too_dark',
        'photo_blurry',
      ]);
      expect(
        PhotoProblem.of(
          const ApiException(code: 'scan_unavailable', message: 'x'),
        ),
        isEmpty,
      );
    });

    test('a photo link is used only while it still works', () {
      final photo = ScanPhoto.fromJson(photoJson());
      expect(photo.usableAt(DateTime.utc(2026, 12, 4, 10, 9)), isTrue);
      expect(
        photo.usableAt(DateTime.utc(2026, 12, 4, 10, 9, 40)),
        isFalse,
        reason: 'less than 30 s left: the picture may not finish loading',
      );
      expect(
        ScanPhoto.fromJson(photoJson(url: null)).usableAt(DateTime.utc(2026)),
        isFalse,
      );
    });
  });

  group('the agreement (42)', () {
    Future<AuthHarness> consent({FakeAnswer? answer}) async {
      final h = await signedIn();
      h.backend.on(
        'GET /me/scan-consent',
        answer ?? FakeAnswer(200, consentJson()),
      );
      h.read(scanConsentProvider);
      await settle(() => h.backend.count('GET /me/scan-consent') > 0);
      await settle();
      return h;
    }

    ScanConsentState stateOf(AuthHarness h) =>
        h.container.read(scanConsentProvider);
    ScanConsentController controllerOf(AuthHarness h) =>
        h.container.read(scanConsentProvider.notifier);

    test('the server\'s text, not agreed yet', () async {
      final h = await consent();

      expect(stateOf(h).agreed, isFalse);
      expect(stateOf(h).consent!.title, 'Before your first scan');
      expect(stateOf(h).consent!.points, consentPoints);
    });

    test('"I agree" sends the version that was shown, once', () async {
      final h = await consent(answer: FakeAnswer(200, consentJson(version: 3)));
      h.backend.on(
        'POST /me/scan-consent',
        FakeAnswer(
          200,
          consentJson(version: 3, agreed: true),
          const {},
          const Duration(milliseconds: 30),
        ),
      );

      final first = controllerOf(h).agree();
      final second = controllerOf(h).agree();
      expect(await first, isTrue);
      expect(await second, isFalse, reason: 'a double tap sends once');

      expect(h.backend.count('POST /me/scan-consent'), 1);
      expect(h.lastBody('POST /me/scan-consent'), {'version': 3});
      expect(stateOf(h).agreed, isTrue);
      expect(stateOf(h).consent!.agreedAt, isNotNull);
    });

    test(
      'a text changed meanwhile: the new one is shown, not agreed',
      () async {
        final h = await consent();
        h.backend.on(
          'POST /me/scan-consent',
          FakeAnswer(
            409,
            errorBody(
              'consent_outdated',
              'This agreement has changed. Please read the new version.',
              {'version': 2},
            ),
          ),
        );
        answerNow(
          h,
          'GET /me/scan-consent',
          FakeAnswer(200, consentJson(version: 2)),
        );

        expect(await controllerOf(h).agree(), isFalse);

        expect(stateOf(h).agreed, isFalse);
        expect(stateOf(h).consent!.version, 2);
        expect(
          stateOf(h).message,
          'This agreement has changed. Please read the new version.',
        );
      },
    );

    test('withdrawing is sent and the agreement read again', () async {
      final h = await consent(
        answer: FakeAnswer(200, consentJson(agreed: true)),
      );
      h.backend.on('DELETE /me/scan-consent', const FakeAnswer(204));
      answerNow(h, 'GET /me/scan-consent', FakeAnswer(200, consentJson()));

      expect(await controllerOf(h).withdraw(), isTrue);

      expect(h.backend.count('DELETE /me/scan-consent'), 1);
      expect(stateOf(h).agreed, isFalse);
    });

    test('a failed answer is said and nothing changes', () async {
      final h = await consent();
      h.backend.on('POST /me/scan-consent', const FakeAnswer.unreachable());

      expect(await controllerOf(h).agree(), isFalse);

      expect(stateOf(h).agreed, isFalse);
      expect(stateOf(h).busy, isFalse);
      expect(stateOf(h).message, isNotNull);
    });

    test('the text cannot be read: the failure is kept for the page', () async {
      final h = await consent(answer: ngrokEndpointOffline);

      expect(stateOf(h).consent, isNull);
      expect(stateOf(h).failure!.isServerOffline, isTrue);
    });

    test('the privacy notice is read from the server', () async {
      final h = await signedIn();
      h.backend.on('GET /privacy-notice', FakeAnswer(200, privacyNoticeJson()));

      final notice = await h.container.read(privacyNoticeProvider.future);

      expect(notice.sections.map((s) => s.title), [
        'Who we are',
        'Services that handle your data',
      ]);
      expect(notice.updatedOn, DateTime(2026, 12, 14));
    });
  });

  group('sending a photo (44-47)', () {
    Future<AuthHarness> sender() async {
      final h = await signedIn();
      h.read(scanSenderProvider);
      h.read(careChangedSignalProvider);
      h.read(scansChangedSignalProvider);
      return h;
    }

    ScanSendState stateOf(AuthHarness h) =>
        h.container.read(scanSenderProvider);
    ScanSender senderOf(AuthHarness h) =>
        h.container.read(scanSenderProvider.notifier);

    test('a scan: the answer, and Today and the lists are told', () async {
      final h = await sender();
      h.backend.on('POST /me/scans', FakeAnswer(201, newScanJson(id: 9)));

      await senderOf(h).send(jpegBytes());

      expect(stateOf(h).phase, ScanPhase.done);
      expect(stateOf(h).result!.scan.id, 9);
      expect(
        care(h),
        1,
        reason: 'new concerns: advice, referral, paused steps',
      );
      expect(scansChanged(h), 1);

      await senderOf(h).retry();
      expect(
        h.backend.count('POST /me/scans'),
        1,
        reason: 'the photo is forgotten',
      );
    });

    test('a double tap sends the photo once', () async {
      final h = await sender();
      h.backend.on(
        'POST /me/scans',
        FakeAnswer(
          201,
          newScanJson(),
          const {},
          const Duration(milliseconds: 30),
        ),
      );

      final first = senderOf(h).send(jpegBytes());
      expect(stateOf(h).phase, ScanPhase.sending);
      await senderOf(h).send(jpegBytes(seed: 2));
      await first;

      expect(h.backend.count('POST /me/scans'), 1);
      expect(sentPhoto(h), jpegBytes());
    });

    test(
      'a refused photo: every problem, and it is never sent again',
      () async {
        final h = await sender();
        h.backend.on(
          'POST /me/scans',
          photoRefused(['photo_too_dark', 'photo_blurry']),
        );

        await senderOf(h).send(jpegBytes());

        expect(stateOf(h).phase, ScanPhase.refused);
        expect(stateOf(h).problems.map((p) => p.code), [
          'photo_too_dark',
          'photo_blurry',
        ]);
        expect(stateOf(h).canRetry, isFalse);
        await senderOf(h).retry();
        expect(h.backend.count('POST /me/scans'), 1);
        expect(care(h), 0, reason: 'nothing changed on the server');
      },
    );

    test(
      'no agreement: after agreeing, the SAME photo is sent again',
      () async {
        final h = await sender();
        h.backend
          ..on('POST /me/scans', consentRequired)
          ..on('POST /me/scans', FakeAnswer(201, newScanJson()));
        final photo = jpegBytes(seed: 5);

        await senderOf(h).send(photo);
        expect(stateOf(h).phase, ScanPhase.needsConsent);

        await senderOf(h).retry();
        expect(stateOf(h).phase, ScanPhase.done);
        expect(h.backend.count('POST /me/scans'), 2);
        expect(sentPhoto(h), same(photo));
      },
    );

    test(
      'no answer: the failure is kept and the same photo can be sent again',
      () async {
        final h = await sender();
        h.backend
          ..on('POST /me/scans', ngrokBackendStopped)
          ..on('POST /me/scans', scanUnavailable)
          ..on('POST /me/scans', FakeAnswer(201, newScanJson()));

        await senderOf(h).send(jpegBytes());
        expect(stateOf(h).phase, ScanPhase.failed);
        expect(stateOf(h).failure!.isServerOffline, isTrue);

        await senderOf(h).retry();
        expect(stateOf(h).failure!.code, 'scan_unavailable');

        await senderOf(h).retry();
        expect(stateOf(h).phase, ScanPhase.done);
        expect(care(h), 1, reason: 'told once, for the scan that was saved');
      },
    );

    test('back to the camera forgets the photo', () async {
      final h = await sender();
      h.backend.on('POST /me/scans', const FakeAnswer.unreachable());

      await senderOf(h).send(jpegBytes());
      senderOf(h).reset();
      await senderOf(h).retry();

      expect(stateOf(h).phase, ScanPhase.idle);
      expect(h.backend.count('POST /me/scans'), 1);
    });
  });

  group('the list (49)', () {
    Future<AuthHarness> list({FakeAnswer? first}) async {
      final h = await signedIn();
      h.backend.on(
        'GET /me/scans',
        first ?? FakeAnswer(200, scanPageJson([9, 8], next: 8)),
      );
      h.read(scansListProvider);
      h.read(careChangedSignalProvider);
      await settle(() => h.backend.count('GET /me/scans') > 0);
      await settle();
      return h;
    }

    ScansListState stateOf(AuthHarness h) =>
        h.container.read(scansListProvider);
    ScansListController controllerOf(AuthHarness h) =>
        h.container.read(scansListProvider.notifier);

    test('newest first, then the older ones page by page', () async {
      final h = await list();
      expect(stateOf(h).scans!.map((s) => s.id), [9, 8]);
      expect(stateOf(h).hasMore, isTrue);

      answerNow(h, 'GET /me/scans', FakeAnswer(200, scanPageJson([7])));
      await controllerOf(h).loadMore();

      expect(h.backend.seen.last.query['before_id'], 8);
      expect(stateOf(h).scans!.map((s) => s.id), [9, 8, 7]);
      expect(stateOf(h).hasMore, isFalse);
      await controllerOf(h).loadMore();
      expect(
        h.backend.count('GET /me/scans'),
        2,
        reason: 'nothing more to ask',
      );
    });

    test('deleting a scan takes it out and tells Today', () async {
      final h = await list();
      h.backend.on('DELETE /me/scans/9', const FakeAnswer(204));
      answerNow(h, 'GET /me/scans', FakeAnswer(200, scanPageJson([8])));

      expect(await controllerOf(h).delete(9), isTrue);
      await settle();

      expect(stateOf(h).scans!.map((s) => s.id), [8]);
      expect(care(h), 1, reason: 'the latest scan decides the concerns');
    });

    test('a scan already deleted elsewhere counts as gone', () async {
      final h = await list();
      h.backend.on('DELETE /me/scans/9', scanNotFound);

      expect(await controllerOf(h).delete(9), isTrue);
      expect(stateOf(h).scans!.map((s) => s.id), [8]);
    });

    test('a failed delete keeps the scan and says why', () async {
      final h = await list();
      h.backend.on('DELETE /me/scans/9', const FakeAnswer.unreachable());

      expect(await controllerOf(h).delete(9), isFalse);

      expect(stateOf(h).scans!.map((s) => s.id), [9, 8]);
      expect(stateOf(h).message, isNotNull);
      expect(care(h), 0);
    });

    test('a scan taken elsewhere in the app refreshes the list', () async {
      final h = await list();
      answerNow(h, 'GET /me/scans', FakeAnswer(200, scanPageJson([10, 9, 8])));

      h.container.read(scansChangedSignalProvider.notifier).changed();
      await settle(() => h.backend.count('GET /me/scans') > 1);
      await settle();

      expect(stateOf(h).scans!.map((s) => s.id), [10, 9, 8]);
    });

    test('the first page cannot be read: the failure is kept', () async {
      final h = await list(first: const FakeAnswer.unreachable());

      expect(stateOf(h).scans, isNull);
      expect(stateOf(h).failure!.isConnectionProblem, isTrue);
    });
  });

  group('one scan (47, 48, 50)', () {
    Future<AuthHarness> detail({FakeAnswer? answer}) async {
      final h = await signedIn();
      h.backend.on(
        'GET /me/scans/7',
        answer ?? FakeAnswer(200, scanJson(photo: photoJson())),
      );
      h.read(scanDetailProvider(7));
      await settle(() => h.backend.count('GET /me/scans/7') > 0);
      await settle();
      return h;
    }

    ScanDetailState stateOf(AuthHarness h) =>
        h.container.read(scanDetailProvider(7));
    ScanDetailController controllerOf(AuthHarness h) =>
        h.container.read(scanDetailProvider(7).notifier);

    test('read once; a link about to end is replaced by a new one', () async {
      final h = await detail();
      expect(stateOf(h).scan!.detectedSpots.count, 3);

      await controllerOf(h).freshPhoto();
      expect(
        h.backend.count('GET /me/scans/7'),
        1,
        reason: 'the link still works',
      );

      h.now = DateTime.utc(2026, 12, 4, 10, 9, 45);
      answerNow(
        h,
        'GET /me/scans/7',
        FakeAnswer(
          200,
          scanJson(photo: photoJson(expiresAt: '2026-12-04T10:20:00Z')),
        ),
      );
      await controllerOf(h).freshPhoto();

      expect(h.backend.count('GET /me/scans/7'), 2);
      expect(
        stateOf(h).scan!.photo.expiresAt,
        DateTime.utc(2026, 12, 4, 10, 20),
      );
    });

    test('a new link that cannot be read keeps the scan on screen', () async {
      final h = await detail();
      h.now = DateTime.utc(2026, 12, 4, 10, 30);
      answerNow(h, 'GET /me/scans/7', const FakeAnswer.unreachable());

      await controllerOf(h).freshPhoto();

      expect(stateOf(h).scan, isNotNull);
      expect(stateOf(h).failure, isNull);
    });

    test('deleted on another phone: gone', () async {
      final h = await detail(answer: scanNotFound);
      expect(stateOf(h).gone, isTrue);
    });

    test('deleting it here: gone, and Today is told', () async {
      final h = await detail();
      h.read(careChangedSignalProvider);
      h.backend.on('DELETE /me/scans/7', const FakeAnswer(204));

      expect(await controllerOf(h).delete(), isNull);

      expect(stateOf(h).gone, isTrue);
      expect(care(h), 1);
    });

    test('the scan just taken is shown without asking again', () async {
      final h = await signedIn();
      h.backend.on('POST /me/scans', FakeAnswer(201, newScanJson()));
      h.read(scanSenderProvider);
      await h.container.read(scanSenderProvider.notifier).send(jpegBytes());

      h.read(scanDetailProvider(7));
      await settle();

      expect(stateOf(h).scan!.id, 7);
      expect(h.backend.count('GET /me/scans/7'), 0);
    });
  });

  test('progress (51) is read again after a new scan', () async {
    final h = await signedIn();
    h.backend.on('GET /me/scans/progress', FakeAnswer(200, progressJson()));
    h.read(scanProgressProvider(90));

    final progress = await h.container.read(scanProgressProvider(90).future);
    expect(progress.points.single.spots, 3);
    expect(progress.spots.result, 'not_enough');
    expect(h.backend.seen.single.query['days'], 90);

    h.container.read(scansChangedSignalProvider.notifier).changed();
    await h.container.read(scanProgressProvider(90).future);
    expect(h.backend.count('GET /me/scans/progress'), 2);
  });
}
