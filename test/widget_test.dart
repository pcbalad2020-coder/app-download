import 'package:flutter_test/flutter_test.dart';

import 'package:download/main.dart';

void main() {
  testWidgets('Laqta app builds', (WidgetTester tester) async {
    await tester.pumpWidget(const LaqtaApp());
    await tester.pump();

    expect(find.byType(LaqtaApp), findsOneWidget);
  });
}
