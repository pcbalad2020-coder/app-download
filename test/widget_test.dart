import 'package:flutter_test/flutter_test.dart';

import 'package:download/main.dart';

void main() {
  testWidgets('KM2 MUSIC app builds', (WidgetTester tester) async {
    await tester.pumpWidget(const TarabApp());
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(seconds: 2));

    expect(find.byType(TarabApp), findsOneWidget);
  });
}
