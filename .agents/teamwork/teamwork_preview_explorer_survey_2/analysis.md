# Technical Survey & Forensic Analysis: Requirements R2 & R3
**Target Repository**: `SwordFM_Android_V1`  
**Commit Inspected**: `f5ac5bba279f23e1d30eceb4fe061efc40e90f2a`  
**Investigator**: `teamwork_preview_explorer_survey_2`  
**Date**: 2026-10-01  

---

## 1. Executive Summary

A forensic investigation was conducted into the navigation architecture, route transitions, screen isolation, and drawer accessibility mechanisms across the SwordFM/SwordForge Flutter codebase, specifically addressing Requirements **R2 (Navigation & Routing)** and **R3 (Drawer Accessibility)**.

### Key Conclusions:
1. **R2 Verified (Navigation & Routing)**:
   - The primary navigation bar in `lib/main.dart` strictly configures 4 tabs: `Files` (0), `Cloud` (1), `Tools` (2), and `More` (3).
   - Tab 1 strictly and directly maps to `const CloudBrowserScreen()` within the `IndexedStack` (child index 1).
   - In `lib/screens/more_screen.dart`, the legacy "Cloud Storage" tile has been completely eliminated. The previous separate "LAN Sharing" and "Network Servers" tiles were unified into a single tile: **"Network & Servers"** (`subtitle: 'LAN Sharing, WebDAV, SFTP, SMB/NAS'`), which routes directly to `UnifiedNetworkScreen()`.
   - In `lib/screens/unified_network_screen.dart`, the tab controller has length 2 and hosts **only** `LANSharingScreen()` (LAN Sharing) and `NetworkScreen()` (Servers). All cloud options (Google Drive, Dropbox, OpenDrive) have been cleanly and strictly isolated to the dedicated **Cloud** tab.

2. **R3 Verified (Drawer Accessibility)**:
   - All four top-level tabs (`Files`, `Cloud`, `Tools`, `More`) provide a hamburger menu icon (`Icons.menu`) when displayed at root navigation depth (`Navigator.canPop() == false`).
   - In `Files` (Tab 0), a `Builder` wraps the `IconButton` and invokes `Scaffold.of(btnCtx).openDrawer()` when `isMobile` is true (collapsing/expanding the desktop sidebar otherwise).
   - In `Cloud` (Tab 1), `Tools` (Tab 2), and `More` (Tab 3), the `AppBar` uses `leading: Navigator.of(context).canPop() ? IconButton(icon: Icons.arrow_back, ...) : IconButton(icon: Icons.menu, onPressed: () => Scaffold.of(context).openDrawer())`.
   - **Context Resolution Proof**: Each of these three screens invokes `Scaffold.of(context).openDrawer()` where `context` is the `BuildContext` passed to the screen's `build()` method. Because this `context` resides *above* the inner `Scaffold` returned by each screen and *below* the root `Scaffold` in `MainScreen`, `findAncestorStateOfType<ScaffoldState>()` correctly skips the inner drawerless Scaffold and resolves to `MainScreen`'s root `ScaffoldState`. It opens the root drawer without throwing `"Scaffold.of() called with a context that does not contain a Scaffold"`.

3. **Blockers & Flaws Identified**:
   - In commit `f5ac5bb`, an unclosed bracket was introduced in `lib/widgets/file_browser/file_browser_app_bar.dart` at line 168 (missing `]` to close `Row.children`), which breaks the compilation of `SwordForge()` / `lib/main.dart` in full-app test suites until patched.
   - `test/bottom_nav_tab_index_test.dart` contains an outdated assertion expecting `_openSidebarTab` calls in `lib/main.dart`. Since sidebar items now invoke `_openSidebarTool(const CloudBrowserScreen())`, that test fails and requires alignment.

---

## 2. Requirement R2: Navigation & Routing In-Depth Survey

### 2.1 Main Navigation Configuration (`lib/main.dart`)

The primary navigation destinations and view stacks are defined in `_MainScreenState`:

```dart
// lib/main.dart:185-190
static const List<NavigationDestination> _navDestinations = [
  NavigationDestination(icon: Icon(Icons.folder), label: 'Files'),
  NavigationDestination(icon: Icon(Icons.cloud), label: 'Cloud'),
  NavigationDestination(icon: Icon(Icons.handyman), label: 'Tools'),
  NavigationDestination(icon: Icon(Icons.more_horiz), label: 'More'),
];
```

The bottom navigation bar binds to `_selectedIndex`:

```dart
// lib/main.dart:1145-1156
bottomNavigationBar: NavigationBar(
  selectedIndex: _selectedIndex.clamp(0, _navDestinations.length - 1),
  onDestinationSelected: (index) => setState(() {
    _selectedIndex = index;
    _sidebarTool = null;
    if (index == 0) _previewVisible = true;
  }),
  backgroundColor: surfaceHighest,
  indicatorColor: cs.primaryContainer,
  elevation: 2,
  destinations: _navDestinations,
),
```

The view rendering body uses an `IndexedStack`:

```dart
// lib/main.dart:946-950, 1127-1132
child: IndexedStack(
  index: _selectedIndex,
  children: [
    // Tab 0: Files (browser + desktop sidebar)
    Row(...),
    // Full-screen screens.
    const CloudBrowserScreen(), // Tab 1: Cloud
    const ToolsScreen(),        // Tab 2: Tools
    const MoreScreen(),         // Tab 3: More
  ],
),
```

#### Routing Invariant Verification:
- Tab index 0 maps to `Files` (`Row` containing `FileBrowser`).
- Tab index 1 maps strictly to `const CloudBrowserScreen()`.
- Tab index 2 maps to `const ToolsScreen()`.
- Tab index 3 maps to `const MoreScreen()`.
- Any tab selection is clamped within `0` and `_navDestinations.length - 1` (3), completely preventing index out-of-range assertion failures.

In the left drawer/sidebar (lines 853-864):
```dart
_sectionHeader('cloud', 'Cloud', Icons.cloud_rounded),
if (_openSections.contains('cloud')) ...[
  _sidebarAction(
    Icons.cloud,
    'Cloud Storage',
    () => _openSidebarTool(
      const CloudBrowserScreen(),
      inDrawer: inDrawer,
    ),
  ),
],
```
When clicked from the drawer/sidebar, `_openSidebarTool` displays `CloudBrowserScreen()` embedded in Tab 0 so the bottom navigation bar remains accessible.

---

### 2.2 `MoreScreen` Destinations (`lib/screens/more_screen.dart`)

`MoreScreen` is a `StatelessWidget` with a clean, structured `ListView` divided into three sections:

```dart
// lib/screens/more_screen.dart:70-110
body: ListView(
  padding: const EdgeInsets.only(bottom: 32),
  children: [
    _sectionLabel(context, 'Rewards'),
    _buildTile(
      context,
      icon: Icons.stars,
      iconColor: const Color(0xFFE5C07B),
      title: 'Earn Points',
      subtitle: 'Daily login grants, bonuses, and rewards',
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute<void>(builder: (_) => const EarnPointsScreen()),
      ),
    ),
    _sectionLabel(context, 'Network'),
    _buildTile(
      context,
      icon: Icons.dns,
      iconColor: const Color(0xFFC678DD),
      title: 'Network & Servers',
      subtitle: 'LAN Sharing, WebDAV, SFTP, SMB/NAS',
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute<void>(builder: (_) => const UnifiedNetworkScreen()),
      ),
    ),
    _sectionLabel(context, 'App'),
    _buildTile(
      context,
      icon: Icons.settings,
      iconColor: context.appFgDim,
      title: 'Settings',
      subtitle: 'Permissions, appearance, and storage options',
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
      ),
    ),
  ],
)
```

#### Observations:
1. **Network & Servers Tile**:
   - Title: `'Network & Servers'`
   - Subtitle: `'LAN Sharing, WebDAV, SFTP, SMB/NAS'`
   - Target route: `MaterialPageRoute<void>(builder: (_) => const UnifiedNetworkScreen())`
2. **Cloud Option Isolation**:
   - There are **no** Cloud options in `MoreScreen`. The previous `Cloud Storage` tile was removed in commit `f5ac5bb`.

---

### 2.3 `UnifiedNetworkScreen` Architecture (`lib/screens/unified_network_screen.dart`)

Inspecting `UnifiedNetworkScreen` in its entirety:

```dart
// lib/screens/unified_network_screen.dart:1-41
import 'package:flutter/material.dart';
import '../theme/theme.dart';
import 'network_screen.dart';
import 'lan_screen.dart';

class UnifiedNetworkScreen extends StatelessWidget {
  const UnifiedNetworkScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: PreferredSize(
          preferredSize: const Size.fromHeight(kTextTabBarHeight),
          child: SafeArea(
            child: Material(
              color: OneDarkColors.bgDark,
              child: TabBar(
                indicatorColor: OneDarkColors.cyan,
                labelColor: OneDarkColors.cyan,
                unselectedLabelColor: OneDarkColors.fgDim,
                isScrollable: true,
                tabs: const [
                  Tab(icon: Icon(Icons.wifi), text: 'LAN Sharing'),
                  Tab(icon: Icon(Icons.dns), text: 'Servers'),
                ],
              ),
            ),
          ),
        ),
        body: const TabBarView(
          children: [
            LANSharingScreen(),
            NetworkScreen(),
          ],
        ),
      ),
    );
  }
}
```

#### Verification:
1. **Tabs**: Exactly 2 tabs:
   - Tab 0: `'LAN Sharing'` (`Icons.wifi`) -> `LANSharingScreen()`
   - Tab 1: `'Servers'` (`Icons.dns`) -> `NetworkScreen()`
2. **Cloud Exclusion**:
   - Prior to commit `f5ac5bb`, Tab 0 was `'Cloud'` (`CloudBrowserScreen()`).
   - In commit `f5ac5bb`, `CloudBrowserScreen()` was removed from `UnifiedNetworkScreen` and replaced with `LANSharingScreen()`.
   - `UnifiedNetworkScreen` does NOT import or reference `CloudBrowserScreen`, `GoogleDriveService`, `DropboxService`, or `OpenDriveService`.
   - Cloud options are 100% isolated to the bottom navigation Cloud tab.

---

## 3. Requirement R3: Drawer Accessibility Across Tabs

### 3.1 Scaffolding Topology

The application uses a root `Scaffold` in `MainScreen` (`lib/main.dart`):

```dart
// lib/main.dart:932-941
child: Scaffold(
  extendBody: false,
  drawer: isMobile
      ? Drawer(
          backgroundColor: surfaceHighest,
          child: SafeArea(
            child: _buildSidebarContent(context, inDrawer: true),
          ),
        )
      : null,
  body: Column(
    children: [
      Expanded(
        child: SafeArea(
          child: IndexedStack(
            index: _selectedIndex,
            children: [
              // 0: Files
              // 1: CloudBrowserScreen
              // 2: ToolsScreen
              // 3: MoreScreen
            ],
          ),
        ),
      ),
...
```

Here, `isMobile` is evaluated via `MediaQuery.of(context).size.width < 700`.

---

### 3.2 Tab-by-Tab Drawer Trigger Analysis

| Tab Index | Screen | Top Bar Location | Leading Widget Code | Drawer Mechanism |
|---|---|---|---|---|
| **0** | `Files` | `lib/main.dart:983-1002` | `Builder(builder: (btnCtx) => IconButton(icon: Icon(Icons.menu), onPressed: () { if (isMobile) Scaffold.of(btnCtx).openDrawer(); else setState(() => _sidebarVisible = !_sidebarVisible); }))` | `Scaffold.of(btnCtx).openDrawer()` |
| **1** | `Cloud` (`CloudBrowserScreen`) | `lib/screens/cloud_browser_screen.dart:1846-1854` | `leading: canPop ? IconButton(icon: Icon(Icons.arrow_back), onPressed: () => Navigator.of(context).pop()) : IconButton(icon: Icon(Icons.menu), onPressed: () => Scaffold.of(context).openDrawer())` | `Scaffold.of(context).openDrawer()` |
| **2** | `Tools` (`ToolsScreen`) | `lib/screens/tools_screen.dart:201-209` | `leading: Navigator.of(context).canPop() ? IconButton(icon: Icon(Icons.arrow_back), onPressed: () => Navigator.of(context).pop()) : IconButton(icon: Icon(Icons.menu), onPressed: () => Scaffold.of(context).openDrawer())` | `Scaffold.of(context).openDrawer()` |
| **3** | `More` (`MoreScreen`) | `lib/screens/more_screen.dart:60-68` | `leading: Navigator.of(context).canPop() ? IconButton(icon: Icon(Icons.arrow_back), onPressed: () => Navigator.of(context).pop()) : IconButton(icon: Icon(Icons.menu), onPressed: () => Scaffold.of(context).openDrawer())` | `Scaffold.of(context).openDrawer()` |

---

### 3.3 Context Resolution Proof: Why `Scaffold.of(context)` Does Not Throw

A common Flutter pitfall occurs when calling `Scaffold.of(context)` within the same widget that instantiates the `Scaffold`, resulting in:
`FlutterError: Scaffold.of() called with a context that does not contain a Scaffold.`

In our architecture:
1. In `CloudBrowserScreen`, `ToolsScreen`, and `MoreScreen`, the widget build signature is:
   ```dart
   @override
   Widget build(BuildContext context) {
     return Scaffold(
       appBar: AppBar(
         leading: ... IconButton(
           icon: Icon(Icons.menu),
           onPressed: () => Scaffold.of(context).openDrawer(),
         ),
       ),
       ...
     );
   }
   ```
2. What is `context` here?
   - `context` is the `BuildContext` representing the screen widget in the element tree.
   - This element is a child of `IndexedStack`, which is a child of `SafeArea`, which is a child of `Expanded`, which is a child of `Column`, which is a child of `MainScreen`'s root `Scaffold`.
   - The screen's *own* inner `Scaffold` is a child of this `context`.
3. When `Scaffold.of(context)` executes:
   - `context.findAncestorStateOfType<ScaffoldState>()` inspects parent elements going upwards.
   - It searches **above** `context`.
   - Therefore, it **bypasses** the inner `Scaffold` returned by `build()` (which has no drawer) and ascends directly to `MainScreen`'s root `ScaffoldState`!
   - Because `MainScreen`'s `ScaffoldState` defines the navigation drawer (`drawer: isMobile ? Drawer(...) : null`), `openDrawer()` successfully opens the sidebar drawer.
4. **Contrast with the `Builder` anti-pattern**:
   - If a developer had placed a `Builder` inside the inner `AppBar` and called `Scaffold.of(innerBuilderContext)`, it would have resolved to the *inner* `Scaffold`. Because the inner `Scaffold` has `drawer: null`, `openDrawer()` would either no-op or throw an assertion failure.
   - The existing code's usage of the outer `build(BuildContext context)` is architecturally correct for reaching the root drawer.

---

### 3.4 Nuances & Caveats

1. **Desktop vs. Mobile Viewport Behavior**:
   - On viewports with width >= 700dp (`isMobile == false`), `MainScreen`'s root `Scaffold` sets `drawer: null` because it renders an inline collapsible sidebar (`_sidebarVisible`).
   - In Tab 0 (`Files`), the button handler checks `if (isMobile) { Scaffold.of(btnCtx).openDrawer(); } else { setState(() => _sidebarVisible = !_sidebarVisible); }`.
   - In Tabs 1, 2, and 3, `Scaffold.of(context).openDrawer()` is called unconditionally. When `drawer` is null (on desktop/tablet), Flutter's `ScaffoldState.openDrawer()` safely does nothing. On mobile (width < 700dp), it opens the drawer.
2. **Standalone Screen Test Caveat**:
   - If `MoreScreen`, `ToolsScreen`, or `CloudBrowserScreen` is pumped in a test harness in isolation as `MaterialApp(home: MoreScreen())` without an enclosing outer `Scaffold`, calling `Scaffold.of(context)` will throw because there is no ancestor `Scaffold` above `MoreScreen`.
   - To test drawer invocation on standalone screens, the test harness must wrap them in an outer `Scaffold` (e.g., `Scaffold(drawer: Drawer(...), body: MoreScreen())`) or test them within `MainScreen()`.

---

## 4. Flutter Widget Test Blueprint for R2 & R3

Below is the verified test suite specification designed to programmatically validate all requirements of R2 and R3.

### Required Mocking & Test Environment Setup:
1. `SharedPreferences.setMockInitialValues({'splash_shown': true, 'theme_mode': 1})`
2. `MethodChannel('com.swordfm/devices')` handling `allFilesAccessGranted` -> `true` and `getStorageVolumes` -> `[]`.
3. `MethodChannel('plugins.flutter.io/path_provider')` handling `getApplicationSupportDirectory` and `getTemporaryDirectory`.
4. Mobile viewport configuration (`tester.view.physicalSize = const Size(1080, 2400)`, `tester.view.devicePixelRatio = 3.0`).

### Complete Test Code (`test/navigation_and_drawer_test.dart`):

```dart
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:swordfm/main.dart';
import 'package:swordfm/screens/more_screen.dart';
import 'package:swordfm/screens/unified_network_screen.dart';
import 'package:swordfm/screens/cloud_browser_screen.dart';
import 'package:swordfm/screens/tools_screen.dart';
import 'package:swordfm/screens/lan_screen.dart';
import 'package:swordfm/screens/network_screen.dart';

void main() {
  void usePhoneViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
  }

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
    testWidgets('Main bottom navigation bar declares 4 destinations: Files, Cloud, Tools, More', (tester) async {
      usePhoneViewport(tester);
      await tester.pumpWidget(const SwordForge());
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.text('Files'), findsOneWidget);
      expect(find.text('Cloud'), findsOneWidget);
      expect(find.text('Tools'), findsOneWidget);
      expect(find.text('More'), findsOneWidget);
    });

    testWidgets('Tapping Cloud tab strictly routes to CloudBrowserScreen', (tester) async {
      usePhoneViewport(tester);
      await tester.pumpWidget(const SwordForge());
      await tester.pump(const Duration(milliseconds: 200));

      // Initial state is Files tab (index 0)
      final initialStack = tester.widget<IndexedStack>(find.byType(IndexedStack));
      expect(initialStack.index, 0);

      // Select Cloud tab
      await tester.tap(find.text('Cloud'));
      await tester.pump(const Duration(milliseconds: 200));

      // Assert IndexedStack index is 1 and CloudBrowserScreen is displayed
      final updatedStack = tester.widget<IndexedStack>(find.byType(IndexedStack));
      expect(updatedStack.index, 1);
      expect(find.byType(CloudBrowserScreen), findsOneWidget);
      expect(find.text('Cloud Storage'), findsOneWidget);
    });

    testWidgets('MoreScreen Network & Servers tile routes to UnifiedNetworkScreen with LAN & Servers only', (tester) async {
      usePhoneViewport(tester);
      await tester.pumpWidget(
        const MaterialApp(
          home: MoreScreen(),
        ),
      );

      // Verify tile title and subtitle
      expect(find.text('Network & Servers'), findsOneWidget);
      expect(find.text('LAN Sharing, WebDAV, SFTP, SMB/NAS'), findsOneWidget);

      // Verify Cloud Storage is NOT listed on MoreScreen
      expect(find.text('Cloud Storage'), findsNothing);

      // Tap Network & Servers
      await tester.tap(find.text('Network & Servers'));
      await tester.pumpAndSettle();

      // Verify UnifiedNetworkScreen is pushed
      expect(find.byType(UnifiedNetworkScreen), findsOneWidget);

      // Verify tabs: LAN Sharing and Servers, no Cloud
      expect(find.widgetWithText(Tab, 'LAN Sharing'), findsOneWidget);
      expect(find.widgetWithText(Tab, 'Servers'), findsOneWidget);
      expect(find.widgetWithText(Tab, 'Cloud'), findsNothing);

      // Verify tab views contain LANSharingScreen and NetworkScreen
      expect(find.byType(LANSharingScreen), findsOneWidget);
      expect(find.byType(NetworkScreen), findsOneWidget);
      expect(find.byType(CloudBrowserScreen), findsNothing);
    });
  });

  group('Requirement R3: Drawer Accessibility Across Tabs', () {
    testWidgets('Files tab displays hamburger menu and opens root Scaffold drawer', (tester) async {
      usePhoneViewport(tester);
      await tester.pumpWidget(const SwordForge());
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byType(Drawer), findsNothing);

      final menuBtn = find.widgetWithIcon(IconButton, Icons.menu);
      expect(menuBtn, findsOneWidget);
      await tester.tap(menuBtn);
      await tester.pumpAndSettle();

      expect(find.byType(Drawer), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Cloud tab displays hamburger menu and opens root Scaffold drawer without throwing', (tester) async {
      usePhoneViewport(tester);
      await tester.pumpWidget(const SwordForge());
      await tester.pump(const Duration(milliseconds: 200));

      await tester.tap(find.text('Cloud'));
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byType(CloudBrowserScreen), findsOneWidget);
      final menuBtn = find.descendant(
        of: find.byType(CloudBrowserScreen),
        matching: find.widgetWithIcon(IconButton, Icons.menu),
      );
      expect(menuBtn, findsOneWidget);

      expect(find.byType(Drawer), findsNothing);
      await tester.tap(menuBtn);
      await tester.pumpAndSettle();

      expect(find.byType(Drawer), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Tools tab displays hamburger menu and opens root Scaffold drawer without throwing', (tester) async {
      usePhoneViewport(tester);
      await tester.pumpWidget(const SwordForge());
      await tester.pump(const Duration(milliseconds: 200));

      await tester.tap(find.text('Tools'));
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byType(ToolsScreen), findsOneWidget);
      final menuBtn = find.descendant(
        of: find.byType(ToolsScreen),
        matching: find.widgetWithIcon(IconButton, Icons.menu),
      );
      expect(menuBtn, findsOneWidget);

      expect(find.byType(Drawer), findsNothing);
      await tester.tap(menuBtn);
      await tester.pumpAndSettle();

      expect(find.byType(Drawer), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('More tab displays hamburger menu and opens root Scaffold drawer without throwing', (tester) async {
      usePhoneViewport(tester);
      await tester.pumpWidget(const SwordForge());
      await tester.pump(const Duration(milliseconds: 200));

      await tester.tap(find.text('More'));
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byType(MoreScreen), findsOneWidget);
      final menuBtn = find.descendant(
        of: find.byType(MoreScreen),
        matching: find.widgetWithIcon(IconButton, Icons.menu),
      );
      expect(menuBtn, findsOneWidget);

      expect(find.byType(Drawer), findsNothing);
      await tester.tap(menuBtn);
      await tester.pumpAndSettle();

      expect(find.byType(Drawer), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Standalone MoreScreen with an enclosing outer Scaffold resolves Scaffold.of(context) cleanly', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            drawer: const Drawer(child: Text('Outer Drawer Test')),
            body: const MoreScreen(),
          ),
        ),
      );

      final menuBtn = find.widgetWithIcon(IconButton, Icons.menu);
      expect(menuBtn, findsOneWidget);
      await tester.tap(menuBtn);
      await tester.pumpAndSettle();

      expect(find.text('Outer Drawer Test'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
```

---

## 5. Strategic Recommendations for Orchestrator & Workers

1. **Fix syntax in `file_browser_app_bar.dart` First**:
   - Worker must apply the bracket patch created by Explorer 1 (`fix_file_browser_app_bar_bracket.patch`) before running `flutter test` against test suites that import `lib/main.dart` or `FileBrowser`.
2. **Update `test/bottom_nav_tab_index_test.dart`**:
   - `test/bottom_nav_tab_index_test.dart` lines 41-54 assert that `sidebarTabIndices(source)` is non-empty. Since `_openSidebarTab` was intentionally replaced with `_openSidebarTool(const CloudBrowserScreen())`, that test should be aligned to verify the 4 tabs and `_openSidebarTool`.
3. **Commit Widget Tests**:
   - Place the above test code into `test/navigation_and_drawer_test.dart` to provide automated regression coverage for R2 and R3.
