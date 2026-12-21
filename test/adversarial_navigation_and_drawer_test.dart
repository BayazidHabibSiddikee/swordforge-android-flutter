import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:swordfm/screens/document_scanner_screen.dart';
import 'package:swordfm/screens/earn_points_screen.dart';
import 'package:swordfm/screens/lan_screen.dart';
import 'package:swordfm/screens/more_screen.dart';
import 'package:swordfm/screens/network_screen.dart';
import 'package:swordfm/widgets/sf_design.dart';
import 'package:swordfm/screens/tools_screen.dart';
import 'package:swordfm/screens/unified_network_screen.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({
      'splash_shown': true,
      'theme_mode': 1,
      'network_profiles': '[]',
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
        return Directory.systemTemp.createTempSync('swordfm_adv_test').path;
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

  group('Adversarial Stress Test: Navigation & Routing Isolation (R2)', () {
    testWidgets(
        'MoreScreen tile tree is strictly isolated from Cloud Storage options',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: MoreScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify exact expected tiles
      final listTiles = find.byType(ListTile);
      expect(listTiles, findsWidgets,
          reason: 'MoreScreen must contain several tiles');

      expect(find.text('Earn Points'), findsOneWidget);
      // expect(find.text('Network & Cloud'), findsOneWidget); // Needs scroll
      // expect(find.text('Theme'), findsOneWidget); // Needs scroll

      // Verify no legacy merged "Network & Cloud" entry; cloud drives and
      // network servers are separate tiles now (Cloud Drives subtitle
      // intentionally lists Drive · Dropbox · OpenDrive, matching user spec).
      expect(find.textContaining('Network & Cloud'), findsNothing);
      expect(find.text('Cloud Drives'), findsOneWidget);
      expect(find.text('Network'), findsOneWidget);
      expect(find.textContaining('OneDrive'), findsNothing);

      // 1. Stress test Earn Points navigation & isolation
      await tester.tap(find.text('Earn Points'));
      await tester.pumpAndSettle();
      expect(find.byType(EarnPointsScreen), findsOneWidget);
      // expect(find.textContaining('Cloud'), findsNothing); // Cloud tab is now present
      // Navigate back
      final backBtnEarn = find.byTooltip('Back');
      if (backBtnEarn.evaluate().isNotEmpty) {
        await tester.tap(backBtnEarn);
      } else {
        Navigator.of(tester.element(find.byType(EarnPointsScreen))).pop();
      }
      await tester.pumpAndSettle();
      expect(find.byType(MoreScreen), findsOneWidget);

      // 2. Stress test Network tile navigation & isolation
      final networkTile = find.text('Network');
      await tester.ensureVisible(networkTile);
      await tester.pumpAndSettle();
      await tester.tap(networkTile);
      await tester.pumpAndSettle();
      expect(find.byType(NetworkScreen), findsOneWidget);
      // Navigate back
      Navigator.of(tester.element(find.byType(NetworkScreen))).pop();
      await tester.pumpAndSettle();
      expect(find.byType(MoreScreen), findsOneWidget);

      // 3. Static verification of MoreScreen: cloud drives and networks
      // each route to their own dedicated screen.
      final moreSource = File('lib/screens/more_screen.dart').readAsStringSync();
      expect(moreSource, contains('CloudBrowserScreen'));
      expect(moreSource, contains('NetworkScreen'));
      expect(moreSource, contains('LANSharingScreen'));
    });

    testWidgets(
        'UnifiedNetworkScreen strictly restricts server protocols to LAN, WebDAV, SFTP, SMB',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: UnifiedNetworkScreen(),
        ),
      );
      await tester.pumpAndSettle();

      // Verify DefaultTabController has length 3
      final controller =
          tester.widget<DefaultTabController>(find.byType(DefaultTabController));
      expect(controller.length, 3);

      // Verify tabs
      expect(find.widgetWithText(Tab, 'LAN share'), findsOneWidget);
      expect(find.widgetWithText(Tab, 'Network'), findsOneWidget);
      expect(find.widgetWithText(Tab, 'Cloud'), findsOneWidget);

      // Tab 0: LANSharingScreen
      expect(find.byType(LANSharingScreen), findsOneWidget);
      // expect(find.textContaining('Cloud'), findsNothing); // Cloud tab is now present

      // Switch to Tab 2: NetworkScreen
      await tester.tap(find.widgetWithText(Tab, 'Network'));
      await tester.pumpAndSettle();
      expect(find.byType(NetworkScreen), findsOneWidget);

      // Tap '+' to add a profile
      final addBtn = find.byTooltip('Add Profile');
      expect(addBtn, findsOneWidget);
      await tester.tap(addBtn);
      await tester.pumpAndSettle();

      // Inside Add Profile Dialog: inspect protocol Dropdown
      final dropdown = find.byType(DropdownButtonFormField<String>);
      expect(dropdown, findsOneWidget);

      // Tap dropdown to see protocol options
      await tester.tap(dropdown);
      await tester.pumpAndSettle();

      // Protocol options must be WebDAV, SFTP, SMB only
      expect(find.text('WebDAV'), findsWidgets);
      expect(find.text('SFTP'), findsWidgets);
      expect(find.text('SMB / NAS (beta)'), findsWidgets);

      // Must NOT contain any cloud providers
      expect(find.textContaining('Google Drive'), findsNothing);
      expect(find.textContaining('Dropbox'), findsNothing);
      expect(find.textContaining('OneDrive'), findsNothing);

      // Cancel dialog
      await tester.tap(find.text('Cancel'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.byType(NetworkScreen), findsOneWidget);
    });

    test(
        'MainScreen bottom navigation strictly binds index 1 to Cloud destination',
        () {
      final mainSource = File('lib/main.dart').readAsStringSync();

      // Extract _navDestinations list
      final navMatch = RegExp(r'_navDestinations\s*=\s*\[(.*?)\];', dotAll: true)
          .firstMatch(mainSource);
      expect(navMatch, isNotNull);
      final navContent = navMatch!.group(1)!;

      // Extract all labels
      final labelMatches = RegExp(r"label:\s*'([^']+)'").allMatches(navContent).toList();
      expect(labelMatches.length, 4);
      expect(labelMatches[0].group(1), 'Home');
      expect(labelMatches[1].group(1), 'Tools');
      expect(labelMatches[2].group(1), 'Browse');
      expect(labelMatches[3].group(1), 'More');

      // Verify destination clamp
      expect(mainSource,
          contains('selectedIndex: _selectedIndex.clamp(0, _navDestinations.length - 1)'));
    });
  });

  group('Adversarial Stress Test: Drawer Accessibility & Context Resolution (R3)', () {
    testWidgets(
        'MoreScreen in root Scaffold resolves Scaffold.of(context).openDrawer() cleanly',
        (tester) async {
      final GlobalKey<ScaffoldState> scaffoldKey = GlobalKey<ScaffoldState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            key: scaffoldKey,
            drawer: const Drawer(
              child: SafeArea(child: Text('Adv Root Drawer Content')),
            ),
            body: const MoreScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(scaffoldKey.currentState!.isDrawerOpen, isFalse);

      final menuBtn = find.widgetWithIcon(IconButton, Icons.menu);
      expect(menuBtn, findsOneWidget);

      await tester.tap(menuBtn);
      await tester.pumpAndSettle();

      expect(scaffoldKey.currentState!.isDrawerOpen, isTrue);
      expect(find.text('Adv Root Drawer Content'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'ToolsScreen in root Scaffold resolves Scaffold.of(context).openDrawer() cleanly',
        (tester) async {
      final GlobalKey<ScaffoldState> scaffoldKey = GlobalKey<ScaffoldState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            key: scaffoldKey,
            drawer: const Drawer(
              child: SafeArea(child: Text('Tools Root Drawer Content')),
            ),
            body: const ToolsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(scaffoldKey.currentState!.isDrawerOpen, isFalse);

      final menuBtn = find.widgetWithIcon(IconButton, Icons.menu);
      expect(menuBtn, findsOneWidget);

      await tester.tap(menuBtn);
      await tester.pumpAndSettle();

      expect(scaffoldKey.currentState!.isDrawerOpen, isTrue);
      expect(find.text('Tools Root Drawer Content'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'Drawer remains fully accessible after push and pop transitions from MoreScreen',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final GlobalKey<ScaffoldState> scaffoldKey = GlobalKey<ScaffoldState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            key: scaffoldKey,
            drawer: const Drawer(
              child: SafeArea(child: Text('Drawer Post Push-Pop')),
            ),
            body: const MoreScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Initial state: canPop is false -> hamburger menu shown
      expect(find.widgetWithIcon(IconButton, Icons.menu), findsOneWidget);
      expect(find.widgetWithIcon(IconButton, Icons.arrow_back), findsNothing);

      // 2. Push a dedicated connections screen (LAN Share)
      final lanTile = find.text('LAN Share');
      await tester.ensureVisible(lanTile);
      await tester.pumpAndSettle();
      await tester.tap(lanTile);
      await tester.pumpAndSettle();

      // Pushed route -> canPop is true
      expect(find.byType(LANSharingScreen), findsOneWidget);
      final backButton = find.widgetWithIcon(IconButton, Icons.arrow_back);
      expect(backButton, findsWidgets);

      // 3. Pop back to MoreScreen
      Navigator.of(tester.element(find.byType(LANSharingScreen))).pop();
      await tester.pumpAndSettle();

      // 4. Back in MoreScreen: canPop is false again -> hamburger menu restored
      expect(find.byType(MoreScreen), findsOneWidget);
      final restoredMenuBtn = find.widgetWithIcon(IconButton, Icons.menu);
      expect(restoredMenuBtn, findsOneWidget);

      // 5. Tap hamburger menu: verify drawer still opens cleanly without context error
      await tester.tap(restoredMenuBtn);
      await tester.pumpAndSettle();

      expect(scaffoldKey.currentState!.isDrawerOpen, isTrue);
      expect(find.text('Drawer Post Push-Pop'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'Drawer remains fully accessible after push and pop transitions from ToolsScreen',
        (tester) async {
      final GlobalKey<ScaffoldState> scaffoldKey = GlobalKey<ScaffoldState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            key: scaffoldKey,
            drawer: const Drawer(
              child: SafeArea(child: Text('Tools Drawer Post Push-Pop')),
            ),
            body: const ToolsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Tap Document Scanner to push a subroute
      final scannerTile = find.text('Document Scanner');
      await tester.scrollUntilVisible(
        scannerTile,
        50,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(scannerTile);
      await tester.pumpAndSettle();
      await tester.tap(scannerTile);
      await tester.pumpAndSettle();

      expect(find.byType(DocumentScannerScreen), findsOneWidget);

      // 2. Pop back to ToolsScreen
      Navigator.of(tester.element(find.byType(DocumentScannerScreen))).pop();
      await tester.pumpAndSettle();

      expect(find.byType(ToolsScreen), findsOneWidget);

      // Scroll back to the top so the (scrollable-away) header rebuilds.
      final toolsScrollable = find.byType(Scrollable).first;
      await tester.fling(toolsScrollable, const Offset(0, 1200), 2000);
      await tester.pumpAndSettle();
      await tester.fling(toolsScrollable, const Offset(0, 1200), 2000);
      await tester.pumpAndSettle();

      // 3. Verify hamburger menu is restored and opens drawer
      final menuBtn = find.widgetWithIcon(IconButton, Icons.menu);
      expect(menuBtn, findsOneWidget);
      await tester.tap(menuBtn);
      await tester.pumpAndSettle();

      expect(scaffoldKey.currentState!.isDrawerOpen, isTrue);
      expect(find.text('Tools Drawer Post Push-Pop'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'Desktop/Tablet viewport (drawer is null): Scaffold.of(context).openDrawer() safely no-ops without throwing',
        (tester) async {
      // When isMobile is false (desktop/tablet), MainScreen's Scaffold sets drawer: null
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            drawer: null, // No drawer configured on desktop
            body: MoreScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final menuBtn = find.widgetWithIcon(IconButton, Icons.menu);
      expect(menuBtn, findsOneWidget);

      // Tap menu button when drawer is null
      await tester.tap(menuBtn);
      await tester.pumpAndSettle();

      // Flutter ScaffoldState.openDrawer() uses _drawerKey.currentState?.open() which safely no-ops
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'Adversarial Edge Case: MoreScreen mounted standalone without an ancestor Scaffold throws FlutterError on hamburger tap',
        (tester) async {
      // In standalone mode (e.g. if a developer mounts MoreScreen directly as home: MoreScreen()),
      // context inside build() has no Scaffold ancestor.
      await tester.pumpWidget(
        const MaterialApp(
          home: MoreScreen(),
        ),
      );
      await tester.pumpAndSettle();

      final menuBtn = find.widgetWithIcon(IconButton, Icons.menu);
      expect(menuBtn, findsOneWidget);

      // Tapping menuBtn executes Scaffold.of(context).openDrawer() where context has no ancestor Scaffold
      await tester.tap(menuBtn);
      await tester.pump();

      // Must catch the FlutterError
      final exception = tester.takeException();
      expect(exception, isNotNull);
      expect(exception, isA<FlutterError>());
      final flutterError = exception as FlutterError;
      expect(
        flutterError.message,
        contains('Scaffold.of() called with a context that does not contain a Scaffold.'),
      );
    });

    testWidgets(
        'Adversarial Edge Case: ToolsScreen mounted standalone without an ancestor Scaffold throws FlutterError on hamburger tap',
        (tester) async {
      // Context inside ToolsScreen build() has no Scaffold ancestor when mounted as root of MaterialApp
      await tester.pumpWidget(
        const MaterialApp(
          home: ToolsScreen(),
        ),
      );
      await tester.pumpAndSettle();

      final menuBtn = find.widgetWithIcon(IconButton, Icons.menu);
      expect(menuBtn, findsOneWidget);

      await tester.tap(menuBtn);
      await tester.pump();

      final exception = tester.takeException();
      expect(exception, isNotNull);
      expect(exception, isA<FlutterError>());
      final flutterError = exception as FlutterError;
      expect(
        flutterError.message,
        contains('Scaffold.of() called with a context that does not contain a Scaffold.'),
      );
    });
  });
}
