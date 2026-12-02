import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/app.dart';

void main() {
  testWidgets('the app starts', (tester) async {
    await tester.pumpWidget(const SkinCareApp());

    expect(find.text('SkinCare'), findsOneWidget);
  });
}
