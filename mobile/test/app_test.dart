import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/app.dart';
import 'package:skincare/core/network/backend_status.dart';

class ScriptedChecker extends BackendStatusChecker {
  ScriptedChecker(this.answers) : super(Dio());

  final List<BackendStatus> answers;

  @override
  Future<BackendStatus> check() async => answers.removeAt(0);
}

void main() {
  testWidgets('shows that the backend is reachable', (tester) async {
    await tester.pumpWidget(
      SkinCareApp(checker: ScriptedChecker([BackendStatus.connected])),
    );
    await tester.pumpAndSettle();

    expect(find.text('Connected to the backend'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
  });

  testWidgets('explains what to check, and tries again', (tester) async {
    final checker = ScriptedChecker([
      BackendStatus.unreachable,
      BackendStatus.connected,
    ]);
    await tester.pumpWidget(SkinCareApp(checker: checker));
    await tester.pumpAndSettle();

    expect(find.textContaining('Cannot reach the backend'), findsOneWidget);

    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();

    expect(find.text('Connected to the backend'), findsOneWidget);
  });
}
