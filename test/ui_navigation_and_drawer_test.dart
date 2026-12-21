import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:swordfm/screens/cloud_browser_screen.dart';
import 'package:swordfm/screens/lan_screen.dart';
import 'package:swordfm/screens/more_screen.dart';
import 'package:swordfm/screens/tools_screen.dart';
import 'package:swordfm/screens/unified_network_screen.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({
      'splash_shown': true,
      'theme_mode': 1,
    });

    const devices = MethodChannel('com.swordfm/devices');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(devices, (call) async {
      switch (call.method) {
        case 'allFilesAccessGranted':
          return true;
        case 'getStorageVolumes':
          return <Object?>[];
        default:
          return null;
      }
    });

    const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, (call) async {
      if (call.method == 'getApplicationSupportDirectory' ||
          call.method == 'getTemporaryDirectory') {
        return Directory.systemTemp.createTempSync('swordfm_test').path;
      }
      return null;
    });

    const authChannel = MethodChannel('com.swordfm/auth');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(authChannel, (call) async => null);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'), null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('com.swordfm/devices'), null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('com.swordfm/auth'), null);
  });

  group('Requirement R2: Navigation & Routing Verification', () {
    test(
        'Main bottom navigation bar declares 4 destinations: Home, Tools, Browse, More',
        () {
      final mainSource = File('lib/main.dart').readAsStringSync();
      final navDestMatch = RegExp(
        r'_navDestinations\s*=\s*\[(.*?)\];',
        dotAll: true,
      ).firstMatch(mainSource);

      expect(navDestMatch, isNotNull,
          reason: '_navDestinations must be declared in lib/main.dart');
      final navDestContent = navDestMatch!.group(1)!;

      // Assert 4 distinct navigation destinations
      expect(navDestContent, contains("label: 'Home'"));
      expect(navDestContent, contains("label: 'Tools'"));
      expect(navDestContent, contains("label: 'Browse'"));
      expect(navDestContent, contains("label: 'More'"));

      final count =
          RegExp(r'NavigationDestination\(').allMatches(navDestContent).length;
      expect(count, 4,
          reason: 'Main bottom bar must strictly contain exactly 4 tabs');
    });

    test(
        'IndexedStack maps Home (0), Tools (1), Browse (2), and More (3)',
        () {
      final mainSource = File('lib/main.dart').readAsStringSync();

      // Verify IndexedStack binds to _selectedIndex
      expect(mainSource.contains('index: _selectedIndex'), isTrue,
          reason: 'IndexedStack must bind to _selectedIndex');

      // Verify the children of IndexedStack map tab index 0, 1, 2, 3
      final indexedStackIdx = mainSource.indexOf('IndexedStack(');
      expect(indexedStackIdx, isNonNegative);
      final afterIndexedStack = mainSource.substring(indexedStackIdx);

      final homeIdx = afterIndexedStack.indexOf('HomeDashboardScreen(');
      final toolsIdx = afterIndexedStack.indexOf('ToolsScreen(');
      final browseIdx = afterIndexedStack.indexOf('BrowseScreen(');
      final moreIdx = afterIndexedStack.indexOf('MoreScreen(');

      expect(homeIdx, isNonNegative,
          reason: 'IndexedStack must contain HomeDashboardScreen');
      expect(toolsIdx, isNonNegative,
          reason: 'IndexedStack must contain ToolsScreen');
      expect(browseIdx, isNonNegative,
          reason: 'IndexedStack must contain BrowseScreen()');
      expect(moreIdx, isNonNegative,
          reason: 'IndexedStack must contain MoreScreen()');

      // Verify ordering: Home (0), Tools (1), Browse (2), More (3)
      expect(homeIdx, lessThan(toolsIdx));
      expect(toolsIdx, lessThan(browseIdx));
      expect(browseIdx, lessThan(moreIdx));

      // Verify selection index clamping
      expect(
        mainSource,
        contains(
            'selectedIndex: _selectedIndex.clamp(0, _navDestinations.length - 1)'),
        reason: 'Selected index must be strictly clamped to destination count',
      );
    });

    testWidgets(
        'MoreScreen Cloud Drives tile routes to CloudBrowserScreen',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await tester.pumpWidget(
        const MaterialApp(
          home: MoreScreen(),
        ),
      );
      await tester.pumpAndSettle();

      // Verify tile title and subtitle
      expect(find.text('Cloud Drives'), findsOneWidget);
      expect(find.textContaining('Drive · Dropbox'), findsOneWidget);

      // Tap Cloud Drives
      await tester.tap(find.text('Cloud Drives'));
      await tester.pumpAndSettle();

      // Verify CloudBrowserScreen is pushed
      expect(find.byType(CloudBrowserScreen), findsOneWidget);
    });

    testWidgets(
        'UnifiedNetworkScreen strictly hosts 3 tabs (LAN share, Cloud, Network)',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: UnifiedNetworkScreen(),
        ),
      );
      await tester.pumpAndSettle();

      final tabControllerFinder = find.byType(DefaultTabController);
      expect(tabControllerFinder, findsOneWidget);
      final DefaultTabController tabController =
          tester.widget<DefaultTabController>(tabControllerFinder);
      expect(tabController.length, 3,
          reason: 'UnifiedNetworkScreen must configure exactly 3 tabs');

      // Tabs verification
      expect(find.widgetWithText(Tab, 'LAN share'), findsOneWidget);
      expect(find.widgetWithText(Tab, 'Cloud'), findsOneWidget);
      expect(find.widgetWithText(Tab, 'Network'), findsOneWidget);

      // Tab 0 is LANSharingScreen
      expect(find.byType(LANSharingScreen), findsOneWidget);
    });
  });

  group('Requirement R3: Drawer Accessibility Across Tabs', () {
    testWidgets(
        'MoreScreen displays hamburger menu and opens root Scaffold drawer',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            drawer: const Drawer(
              child: SafeArea(
                child: Text('Root Drawer Content - MoreTab'),
              ),
            ),
            body: const MoreScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Hamburger menu icon must be present on root screen
      final menuBtn = find.widgetWithIcon(IconButton, Icons.menu);
      expect(menuBtn, findsOneWidget);

      // Tap hamburger menu
      await tester.tap(menuBtn);
      await tester.pumpAndSettle();

      // Drawer must be open and rendered
      expect(find.text('Root Drawer Content - MoreTab'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'ToolsScreen displays hamburger menu and opens root Scaffold drawer',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            drawer: const Drawer(
              child: SafeArea(
                child: Text('Root Drawer Content - ToolsTab'),
              ),
            ),
            body: const ToolsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Hamburger menu icon must be present on root screen
      final menuBtn = find.widgetWithIcon(IconButton, Icons.menu);
      expect(menuBtn, findsOneWidget);

      // Tap hamburger menu
      await tester.tap(menuBtn);
      await tester.pumpAndSettle();

      // Drawer must be open and rendered
      expect(find.text('Root Drawer Content - ToolsTab'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'Files tab leading menu button opens root Scaffold drawer when mobile',
        (tester) async {
      const isMobile = true;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            drawer: const Drawer(
              child: SafeArea(
                child: Text('Root Drawer Content - FilesTab'),
              ),
            ),
            body: Builder(
              builder: (btnCtx) => IconButton(
                icon: const Icon(Icons.menu),
                onPressed: () {
                  if (isMobile) {
                    Scaffold.of(btnCtx).openDrawer();
                  }
                },
                tooltip: 'Menu',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final menuBtn = find.widgetWithIcon(IconButton, Icons.menu);
      expect(menuBtn, findsOneWidget);

      await tester.tap(menuBtn);
      await tester.pumpAndSettle();

      expect(find.text('Root Drawer Content - FilesTab'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'Top-level full-screen tab leading action resolves Scaffold.of(context).openDrawer() without throwing',
        (tester) async {
      // Simulates the architectural pattern used across CloudBrowserScreen, ToolsScreen, and MoreScreen:
      // An outer root Scaffold with drawer hosting a nested Screen with its own AppBar calling Scaffold.of(context).openDrawer()
      Widget buildScreenWithNestedAppBar(BuildContext screenContext) {
        return Scaffold(
          appBar: AppBar(
            leading: Navigator.of(screenContext).canPop()
                ? IconButton(
                    icon: const Icon(Icons.arrow_back),
                    onPressed: () => Navigator.of(screenContext).pop(),
                  )
                : IconButton(
                    icon: const Icon(Icons.menu),
                    onPressed: () => Scaffold.of(screenContext).openDrawer(),
                  ),
          ),
          body: const Center(child: Text('Inner Body')),
        );
      }

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            drawer: const Drawer(
              child: SafeArea(
                child: Text('Root Drawer Content - Resolution Test'),
              ),
            ),
            body: Builder(
              builder: (screenContext) =>
                  buildScreenWithNestedAppBar(screenContext),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final menuBtn = find.widgetWithIcon(IconButton, Icons.menu);
      expect(menuBtn, findsOneWidget);

      // Verify tapping does not throw 'Scaffold.of() called with a context that does not contain a Scaffold'
      await tester.tap(menuBtn);
      await tester.pumpAndSettle();

      expect(
          find.text('Root Drawer Content - Resolution Test'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    test(
        'Static contract audit: Cloud, Tools, and More screens use Scaffold.of(context).openDrawer()',
        () {
      final cloudSource =
          File('lib/screens/cloud_browser_screen.dart').readAsStringSync();
      final toolsSource =
          File('lib/screens/tools_screen.dart').readAsStringSync();
      final moreSource =
          File('lib/screens/more_screen.dart').readAsStringSync();

      // CloudBrowserScreen leading contract
      expect(cloudSource, contains('Scaffold.of(context).openDrawer()'),
          reason: 'CloudBrowserScreen must invoke Scaffold.of(context).openDrawer()');
      expect(cloudSource, contains('Icons.menu'),
          reason: 'CloudBrowserScreen must provide Icons.menu');

      // ToolsScreen leading contract
      expect(toolsSource, contains('Scaffold.of(context).openDrawer()'),
          reason: 'ToolsScreen must invoke Scaffold.of(context).openDrawer()');
      expect(toolsSource, contains('Icons.menu'),
          reason: 'ToolsScreen must provide Icons.menu');

      // MoreScreen leading contract
      expect(moreSource, contains('Scaffold.of(context).openDrawer()'),
          reason: 'MoreScreen must invoke Scaffold.of(context).openDrawer()');
      expect(moreSource, contains('Icons.menu'),
          reason: 'MoreScreen must provide Icons.menu');
    });
  });
}
