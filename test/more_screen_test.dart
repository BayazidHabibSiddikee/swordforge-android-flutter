import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:swordfm/screens/more_screen.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({
      'auto_theme_enabled': false,
      'auto_theme_start_hour': 19,
      'auto_theme_start_minute': 0,
      'auto_theme_end_hour': 7,
      'auto_theme_end_minute': 0,
      'trash_auto_empty_policy': 0,
      'delete_confirmation': true,
    });
  });

  group('MoreScreen M5 Hub Verification', () {
    testWidgets('renders all 5 groups: Account, Rewards, Preferences, Connections, App', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: MoreScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify Group 1: Account
      expect(find.text('ACCOUNT'), findsOneWidget);
      expect(find.text('Sign In'), findsOneWidget);

      // Verify Group 2: Rewards
      expect(find.text('REWARDS'), findsOneWidget);
      expect(find.text('Earn Points'), findsOneWidget);
      expect(find.text('Support Development'), findsOneWidget);

      // Verify Group 3: Preferences
      expect(find.text('PREFERENCES'), findsOneWidget);
      expect(find.text('Theme'), findsOneWidget);
      expect(find.text('Default View'), findsOneWidget);

      // Verify Group 4: Connections
      final lanPortTile = find.text('LAN Server Port');
      await tester.scrollUntilVisible(
        lanPortTile,
        50,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('CONNECTIONS'), findsOneWidget);
      // Split connections group: Cloud Drives, Network, LAN Share are
      // separate entries (plus Bluetooth Auto-Connect + LAN Server Port).
      expect(find.text('Network'), findsOneWidget);
      expect(find.text('LAN Share'), findsOneWidget);
      expect(find.text('Bluetooth Auto-Connect'), findsOneWidget);
      expect(lanPortTile, findsOneWidget);

      // Verify Group 5: App
      final sourceCodeTile = find.text('Source Code');
      await tester.scrollUntilVisible(
        sourceCodeTile,
        50,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('APP'), findsOneWidget);
      expect(find.text('Help & How-To'), findsOneWidget);
      expect(find.text('Known Limitations'), findsOneWidget);
      expect(find.text('Version'), findsOneWidget);
      expect(find.text('Privacy Policy'), findsOneWidget);
      expect(sourceCodeTile, findsOneWidget);
    });

    testWidgets('Known Limitations dialog opens and closes cleanly', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: MoreScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final limitationsTile = find.text('Known Limitations');
      await tester.scrollUntilVisible(
        limitationsTile,
        50,
        scrollable: find.byType(Scrollable).first,
      );
      // Scroll slightly more so the tile is comfortably inside viewport bounds
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -80));
      await tester.pumpAndSettle();

      await tester.tap(limitationsTile);
      await tester.pumpAndSettle();

      // Dialog is displayed
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.textContaining('DOCX viewer'), findsOneWidget);
      expect(find.textContaining('Chromecast not supported'), findsOneWidget);

      // Dismiss dialog
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('Drawer callback triggered when hamburger icon is tapped', (tester) async {
      bool drawerOpened = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MoreScreen(
              onOpenDrawer: () {
                drawerOpened = true;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final menuBtn = find.widgetWithIcon(IconButton, Icons.menu);
      expect(menuBtn, findsOneWidget);
      await tester.tap(menuBtn);
      await tester.pumpAndSettle();

      expect(drawerOpened, isTrue);
    });
  });
}
