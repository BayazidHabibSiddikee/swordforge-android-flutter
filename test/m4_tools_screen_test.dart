import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:swordfm/screens/tools_screen.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Widget buildTestWidget() {
    return const MaterialApp(
      home: Scaffold(
        body: ToolsScreen(),
      ),
    );
  }

  group('M4 Tools Screen Validation', () {
    testWidgets('renders search bar and initial categories', (tester) async {
      tester.view.physicalSize = const Size(1080, 6000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      // Search bar exists
      expect(find.byType(TextField), findsOneWidget);
      expect(find.text('Search tools...'), findsOneWidget);

      // Categories exist
      expect(find.text('DOCUMENTS'), findsOneWidget);
      expect(find.text('CONVERSION'), findsOneWidget);
    });

    testWidgets('search filters correctly', (tester) async {
      tester.view.physicalSize = const Size(1080, 6000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      expect(find.text('Notepad'), findsOneWidget);
      expect(find.text('Convert Files'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'convert');
      await tester.pumpAndSettle();

      expect(find.text('Notepad'), findsNothing);
      expect(find.text('Convert Files'), findsOneWidget);
    });

    testWidgets('empty search shows fallback', (tester) async {
      tester.view.physicalSize = const Size(1080, 6000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'zzxyyzzznonexistent');
      await tester.pumpAndSettle();

      expect(find.text('No tools found'), findsOneWidget);
      expect(find.byIcon(Icons.search_off), findsOneWidget);
    });
  });
}
