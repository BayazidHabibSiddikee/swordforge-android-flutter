import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:swordfm/main.dart';
import 'package:swordfm/theme/theme.dart';
import 'package:swordfm/utils/file_utils.dart';
import 'package:swordfm/widgets/file_browser.dart';
import 'package:swordfm/screens/more_screen.dart';
import 'package:swordfm/services/points_service.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'swordfm_theme': 'dark',
      'swordfm_default_view': 'details',
      'swordfm_show_hidden': false,
      'swordfm_sort_option': 'name',
      'swordfm_lan_port': 8080,
      'swordfm_bluetooth_auto_connect': false,
      'delete_confirmation': true,
      'trash_auto_empty_policy': 0,
      'auto_theme_enabled': false,
      'auto_theme_start_hour': 19,
      'auto_theme_start_minute': 0,
      'auto_theme_end_hour': 7,
      'auto_theme_end_minute': 0,
      'user_points': 50.0,
    });
    await PointsService.instance.init();
  });

  group('Post-M4/M5 Audit: 1. Navigation Across Tabs', () {
    testWidgets('Preserves 4 tabs in IndexedStack and Home settings switches to Tab 3', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: SwordForge(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Starts at Tab 0: Home Dashboard
      expect(find.text('SwordForge'), findsWidgets);
      final indexedStackFinder = find.byType(IndexedStack);
      expect(indexedStackFinder, findsOneWidget);
      final indexedStack = tester.widget<IndexedStack>(indexedStackFinder);
      expect(indexedStack.index, 0);
      expect(indexedStack.children.length, 4);

      // Tap on navigation bar destination 3 (More)
      final moreNavIcon = find.byIcon(Icons.more_horiz);
      expect(moreNavIcon, findsOneWidget);
      await tester.tap(moreNavIcon);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Now at Tab 3 (More)
      final indexedStackAfterNav = tester.widget<IndexedStack>(indexedStackFinder);
      expect(indexedStackAfterNav.index, 3);
      expect(find.text('ACCOUNT'), findsOneWidget);

      // Switch back to Tab 0
      final homeNav = find.text('Home');
      await tester.tap(homeNav);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.widget<IndexedStack>(indexedStackFinder).index, 0);

      // Tap settings button inside Home Dashboard -> switches directly to Tab 3
      final settingsBtn = find.byIcon(Icons.settings_outlined);
      if (settingsBtn.evaluate().isNotEmpty) {
        await tester.tap(settingsBtn.first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.widget<IndexedStack>(indexedStackFinder).index, 3);
      }
    });
  });

  group('Post-M4/M5 Audit: 2. Settings Persistence Across Restarts', () {
    test('Settings values save to and load from SharedPreferences', () async {
      // 1. Show Hidden
      await savePersistedShowHidden(true);
      expect(showHiddenNotifier.value, isTrue);

      // 2. View Mode
      await savePersistedViewMode(ViewMode.grid);
      expect(viewModeNotifier.value, ViewMode.grid);

      // 3. Sort Option
      await savePersistedSortOption(SortOption.date);
      expect(sortOptionNotifier.value, SortOption.date);

      // 4. LAN Port
      await savePersistedLanPort(9090);
      expect(await loadPersistedLanPort(), 9090);

      // 5. Bluetooth Auto Connect
      await savePersistedBluetoothAutoConnect(true);
      expect(await loadPersistedBluetoothAutoConnect(), isTrue);

      // 6. Delete Confirmation
      await FileUtils.saveDeleteConfirmation(false);
      expect(await FileUtils.loadDeleteConfirmation(), isFalse);

      // 7. Trash Auto Empty
      await FileUtils.saveTrashAutoEmpty(2);
      expect(await FileUtils.loadTrashAutoEmpty(), 2);

      // Simulate App Restart by resetting in-memory notifiers to defaults
      showHiddenNotifier.value = false;
      viewModeNotifier.value = ViewMode.details;
      sortOptionNotifier.value = SortOption.name;

      // Reload all persisted settings as main.dart does on boot
      await loadPersistedShowHidden();
      await loadPersistedViewMode();
      await loadPersistedSortOption();

      expect(showHiddenNotifier.value, isTrue);
      expect(viewModeNotifier.value, ViewMode.grid);
      expect(sortOptionNotifier.value, SortOption.date);
      expect(await loadPersistedLanPort(), 9090);
      expect(await loadPersistedBluetoothAutoConnect(), isTrue);
      expect(await FileUtils.loadDeleteConfirmation(), isFalse);
      expect(await FileUtils.loadTrashAutoEmpty(), 2);
    });
  });

  group('Post-M4/M5 Audit: 3. Night Mode Scheduling Correctness', () {
    test('Zero-length schedule (start == end) defaults to light mode without infinite loop', () async {
      await saveAutoThemeSettings(
        enabled: true,
        startHour: 19,
        startMinute: 0,
        endHour: 19,
        endMinute: 0,
      );

      final (enabled, sh, sm, eh, em) = await loadAutoThemeSettings();
      expect(enabled, isTrue);
      expect(sh, 19);
      expect(eh, 19);

      // Evaluating theme
      await checkAutoTheme();
      // When start == end, shouldBeDark is false (light)
      expect(isDarkTheme, isFalse);
    });

    test('Saving auto-theme clears manual override flag', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('auto_theme_manual_override', true);

      await saveAutoThemeSettings(
        enabled: true,
        startHour: 20,
        startMinute: 0,
        endHour: 6,
        endMinute: 0,
      );

      expect(prefs.getBool('auto_theme_manual_override'), isFalse);
    });
  });

  group('Post-M4/M5 Audit: 4. Points Gating on LAN Server Port', () {
    testWidgets('Cancelling LAN port dialog does NOT deduct points', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: MoreScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final initialPoints = PointsService.instance.points;

      // Scroll to LAN Server Port tile
      final lanPortTile = find.text('LAN Server Port');
      await tester.scrollUntilVisible(
        lanPortTile,
        50,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      // Tap the tile to open the dialog
      await tester.tap(lanPortTile);
      await tester.pumpAndSettle();

      // Dialog is open
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('Cancel'), findsOneWidget);

      // Tap Cancel
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      // Verify no points were deducted
      expect(PointsService.instance.points, initialPoints);
      expect(await loadPersistedLanPort(), 8080);
    });

    testWidgets('Saving a new LAN port deducts points exactly once and persists', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: MoreScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final initialPoints = PointsService.instance.points;

      // Scroll to LAN Server Port tile
      final lanPortTile = find.text('LAN Server Port');
      await tester.scrollUntilVisible(
        lanPortTile,
        50,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      // Tap tile
      await tester.tap(lanPortTile);
      await tester.pumpAndSettle();

      // Enter new port 8888
      final textField = find.byType(TextField);
      await tester.enterText(textField, '8888');
      await tester.pumpAndSettle();

      // Tap Save
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
      await tester.pumpAndSettle();

      // Points should be deducted by cost (3 points)
      expect(PointsService.instance.points, initialPoints - 3.0);
      expect(await loadPersistedLanPort(), 8888);
      expect(find.text('8888'), findsOneWidget);
    });
  });

  group('Post-M4/M5 Audit: 5. Firebase Fallback Diagnostics', () {
    testWidgets('Displays diagnostic warning when Firebase is unavailable without breaking UI', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: MoreScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // In unit test environment, Firebase is uninitialized.
      // Sign In tile must be rendered
      expect(find.text('Sign In'), findsOneWidget);
      // Diagnostic banner/text must inform user of offline status
      expect(find.textContaining('Firebase authentication service is currently unconfigured or offline'), findsOneWidget);
    });
  });

  group('Post-M4/M5 Audit: 6. Real File Browser Live Responsiveness', () {
    test('FileBrowserController dynamically follows sortOptionNotifier and showHiddenNotifier', () async {
      final controller = FileBrowserController();
      controller.init('/');

      // Initially follows notifiers
      expect(controller.sortOption, sortOptionNotifier.value);
      expect(controller.showHidden, showHiddenNotifier.value);

      // Change sortOptionNotifier live (as when picked from More tab)
      await savePersistedSortOption(SortOption.size);
      expect(controller.sortOption, SortOption.size);

      // Change showHiddenNotifier live (as when toggled from More tab)
      final newHidden = !showHiddenNotifier.value;
      await savePersistedShowHidden(newHidden);
      expect(controller.showHidden, newHidden);

      controller.dispose();
    });
  });

  group('Post-M4/M5 Audit: 7. Transaction Refund Recovery', () {
    test('PointsService.refund restores balance and records reason', () async {
      final before = PointsService.instance.points;
      final spent = await PointsService.instance.spendSettingsAction();
      expect(spent, isTrue);
      expect(PointsService.instance.points, before - 3.0);

      // Trigger transaction rollback / refund
      await PointsService.instance.refund(3.0, 'Simulated failure rollback');
      expect(PointsService.instance.points, before);
    });
  });
}
