import 'package:flutter_test/flutter_test.dart';
import 'package:earnzi/main.dart';

void main() {
  testWidgets('EarnziApp renders without crashing', (WidgetTester tester) async {
    await tester.pumpWidget(const EarnziApp());
    expect(find.byType(EarnziApp), findsOneWidget);
  });
}
