import 'package:flutter_test/flutter_test.dart';
import 'package:smartagv/main.dart';

void main() {
  testWidgets('SmartAGV login page smoke test', (WidgetTester tester) async {
    // Build our app and trigger a frame.
    await tester.pumpWidget(const SmartAGV());

    // Verify that the login page elements are present.
    expect(find.text('LOGIN'), findsOneWidget);
    expect(find.text('Username'), findsOneWidget);
    expect(find.text('Password'), findsOneWidget);
  });
}
