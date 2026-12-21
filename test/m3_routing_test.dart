import 'package:flutter_test/flutter_test.dart';
import 'package:swordfm/main.dart';
import 'package:swordfm/screens/home_dashboard_screen.dart';
import 'package:swordfm/screens/tools_screen.dart';
import 'package:swordfm/screens/more_screen.dart';
import 'package:swordfm/screens/browse_screen.dart';

void main() {
  testWidgets('M3 Navigation Validation', (WidgetTester tester) async {
    await tester.pumpWidget(const SwordForge());
    await tester.pump(const Duration(seconds: 2));

    // Check Home Tab is selected initially
    expect(find.byType(HomeDashboardScreen), findsOneWidget);

    // Tap Tools Tab (index 1)
    await tester.tap(find.text('Tools'));
    await tester.pump(const Duration(seconds: 2));
    expect(find.byType(ToolsScreen), findsOneWidget);

    // Tap Browse Tab (index 2)
    await tester.tap(find.text('Browse'));
    await tester.pump(const Duration(seconds: 2));
    expect(find.byType(BrowseScreen), findsOneWidget);

    // Tap More Tab (index 3)
    await tester.tap(find.text('More'));
    await tester.pump(const Duration(seconds: 2));
    expect(find.byType(MoreScreen), findsOneWidget);
  });
}
