import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/features/scans/screens/consent_screens.dart';

import '../../support/fake_backend.dart';
import '../../support/scan_answers.dart';
import '../profile/profile_screens_test.dart' show openProfile, tap;

/// Profile → "Scan agreement".
Future<FakeBackend> openAgreement(
  WidgetTester tester, {
  required bool agreed,
}) async {
  final app = await openProfile(
    tester,
    before: (backend) => backend
      ..on('GET /me/scan-consent', FakeAnswer(200, consentJson(agreed: agreed)))
      ..on('DELETE /me/scan-consent', const FakeAnswer(204))
      ..on('GET /privacy-notice', FakeAnswer(200, privacyNoticeJson())),
  );
  await tap(tester, 'Scan agreement');
  return app.backend;
}

void main() {
  testWidgets('agreed: when, what it says; withdrawing asks, then is sent', (
    tester,
  ) async {
    final backend = await openAgreement(tester, agreed: true);

    expect(find.byType(ScanAgreementScreen), findsOneWidget);
    expect(find.text('You agreed on 14 December 2026.'), findsOneWidget);
    expect(find.text(consentPoints.first), findsOneWidget);

    backend.answers['GET /me/scan-consent'] = [FakeAnswer(200, consentJson())];
    await tap(tester, 'Withdraw my agreement');
    expect(find.text('Withdraw your agreement?'), findsOneWidget);
    expect(
      find.textContaining('The scans you already took stay'),
      findsOneWidget,
      reason: 'choice B said before withdrawing',
    );
    await tap(tester, 'Withdraw');

    expect(backend.count('DELETE /me/scan-consent'), 1);
    expect(find.text('Agreement withdrawn'), findsOneWidget);
    expect(
      find.text("You haven't agreed. You'll be asked before your next scan."),
      findsOneWidget,
    );
    expect(find.text('Withdraw my agreement'), findsNothing);
  });

  testWidgets('Cancel withdraws nothing', (tester) async {
    final backend = await openAgreement(tester, agreed: true);

    await tap(tester, 'Withdraw my agreement');
    await tap(tester, 'Cancel');

    expect(backend.count('DELETE /me/scan-consent'), 0);
    expect(find.text('Withdraw my agreement'), findsOneWidget);
  });

  testWidgets('not agreed: nothing to withdraw; the privacy notice opens', (
    tester,
  ) async {
    await openAgreement(tester, agreed: false);

    expect(find.text('Withdraw my agreement'), findsNothing);
    await tap(tester, 'Read the privacy notice');
    expect(find.byType(PrivacyNoticeScreen), findsOneWidget);
  });

  testWidgets('the Profile opens the privacy notice too; 200 % text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(720, 1280);
    tester.view.devicePixelRatio = 2;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await openAgreement(tester, agreed: true);
    expect(tester.takeException(), isNull);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await tap(tester, 'Privacy notice');
    expect(find.byType(PrivacyNoticeScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
