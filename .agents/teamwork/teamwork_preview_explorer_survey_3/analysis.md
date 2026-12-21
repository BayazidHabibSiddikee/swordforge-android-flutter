# Comprehensive Survey: Requirement R4 & Test Environment

**Date:** 2026-10-01T21:15:00Z  
**Author:** `teamwork_preview_explorer_survey_3`  
**Workspace:** `/home/sword/Documents/android/SwordFM_Android_V1`

---

## 1. Executive Summary

- **Flutter SDK Location:** `/home/sword/flutter/bin/flutter` (Flutter 3.44.8 • channel stable • Dart 3.12.2 • DevTools 2.57.0).
- **Global PATH Status:** `flutter` is **NOT** in the default environment `$PATH` (`which flutter` returns `which: no flutter in (...)`).
- **System Dart Binary:** `/usr/sbin/dart` (Dart 3.13.0) exists, but **cannot** execute tests or resolve dependencies due to Flutter SDK platform dependencies (fails with exit code 65: `network_info_plus_platform_interface requires the Flutter SDK`).
- **Verified Execution Command:** `/home/sword/flutter/bin/flutter test <test_target>` executes cleanly and successfully runs unit and widget tests on this system.
- **Empirical Test Verification:**
  - `test/network_screen_test.dart` (Widget Test): **PASSED 2/2 tests in 30s**.
  - `test/auth_service_test.dart` (Unit Test): **PASSED 5/5 tests in 16s**.
- **Critical Compilation Blocker Identified:**
  - `lib/widgets/file_browser/file_browser_app_bar.dart:169:15`: Missing closing bracket `]` for `children: [` in `Row`.
  - Introduced in commit `f5ac5bb`.
  - Verified by `dart analyze`: `error - lib/widgets/file_browser/file_browser_app_bar.dart:169:15 - Expected to find ']'. - expected_token`.
  - Blocks compilation of any test importing `file_browser.dart` or `main.dart` (`SwordForge`).
  - Isolated widget tests (e.g. testing `MoreScreen`, `UnifiedNetworkScreen`, `ToolsScreen`) that do not import `file_browser.dart` compile and run cleanly right now.

---

## 2. Binary & Environment Audit

### 2.1 PATH & Executable Locations

| Target Binary | Location | Status | Version / Details |
|---|---|---|---|
| `flutter` (Global PATH) | None | ❌ Not in `$PATH` | `which flutter` fails with exit code 1 |
| `flutter` (Local SDK) | `/home/sword/flutter/bin/flutter` | ✅ Found & Executable | Flutter 3.44.8, channel stable, revision `058e0af2c2` |
| `dart` (Flutter bundled) | `/home/sword/flutter/bin/dart` | ✅ Found & Executable | Dart SDK version: 3.12.2 (matches `pubspec.yaml` `sdk: ^3.12.2`) |
| `dart` (System binary) | `/usr/sbin/dart` | ⚠️ Incompatible | Dart SDK 3.13.0. Fails package resolution for Flutter SDK packages |
| `flutter_tester` engine | `/home/sword/flutter/bin/cache/artifacts/engine/linux-x64/flutter_tester` | ✅ Present & Functional | Linux x64 engine artifact ready for headless widget testing |

### 2.2 Why System Dart (`/usr/sbin/dart test`) Cannot Be Used

Running `/usr/sbin/dart test test/network_screen_test.dart` outputs:
```text
Resolving dependencies in `/home/sword/Documents/android/SwordFM_Android_V1`... 
Because network_info_plus_platform_interface 3.1.0 requires the Flutter SDK
  and no versions of network_info_plus_platform_interface match >3.1.0 <4.0.0,
  network_info_plus_platform_interface ^3.1.0 is forbidden.
So, because swordfm depends on network_info_plus_platform_interface ^3.1.0,
  version solving failed.

Flutter users should use `flutter pub` instead of `dart pub`.
```
**Conclusion:** All test execution must be routed through `/home/sword/flutter/bin/flutter test`.

---

## 3. Existing Test Infrastructure & Dependencies

### 3.1 `pubspec.yaml` Inspection

```yaml
environment:
  sdk: ^3.12.2

dependencies:
  flutter:
    sdk: flutter
  provider: ^6.1.2
  path_provider: ^2.1.6
  shared_preferences: ^2.2.0
  ...

dev_dependencies:
  flutter_test:
    sdk: flutter
  flutter_lints: ^6.0.0
  test: any
  cloud_firestore_platform_interface: ^8.0.6
  firebase_core_platform_interface: ^8.1.0
  network_info_plus_platform_interface: ^3.1.0
  plugin_platform_interface: ^2.1.8
  flutter_launcher_icons: ^0.14.4
```

**Key Findings:**
1. **No Mockito / Mocktail:** Neither `mockito` nor `mocktail` is listed in `dependencies` or `dev_dependencies`. Code searches confirm 0 usage of Mockito/Mocktail in Dart test files.
2. **Provider Available:** `provider: ^6.1.2` is present, but the application primarily relies on `ChangeNotifier`, `ValueNotifier`, and standard `StatefulWidget` state management.
3. **Platform Interface Packages:** Pre-declared to allow installing fake platform implementations (e.g. for Firestore).

### 3.2 Existing `test/` Structure (52 test files)

The test directory contains:
- **Unit Tests:** Service testing (`auth_service_test.dart`, `cloud_service_test.dart`, `archive_service_test.dart`, etc.).
- **Widget Tests:** Screen and UI testing (`network_screen_test.dart`, `widget_test.dart`, `ui_overflow_test.dart`, `image_viewer_delete_test.dart`, `unmounted_setstate_lifecycle_test.dart`).
- **Regression & Stress Tests:** Viewport bounds checking, lifecycle teardown, adversarial security tests.

### 3.3 Established Testing Patterns & Helpers in the Repository

#### 1. Mocking Platform Method Channels
The project uses `TestDefaultBinaryMessengerBinding` without external mocking libraries:
```dart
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

// Teardown:
addTearDown(() {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(devices, null);
});
```

#### 2. SharedPreferences Mocking
Always set initial values to bypass the splash screen or set test defaults:
```dart
SharedPreferences.setMockInitialValues({'splash_shown': true});
```

#### 3. Simulating Mobile Screen Dimensions & Viewports
Used to test RenderFlex overflows on narrow screens:
```dart
void usePhoneViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 3.0; // logical 360 x 800 dp
  addTearDown(tester.view.reset);
}
```

#### 4. Path Provider Mocking
Prevents `MissingPluginException` for `path_provider`:
```dart
const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
    .setMockMethodCallHandler(pathProvider, (call) async {
  if (call.method == 'getApplicationSupportDirectory' ||
      call.method == 'getTemporaryDirectory') {
    return Directory.systemTemp.createTempSync('swordfm_test').path;
  }
  return null;
});
```

---

## 4. Empirical Test Verification Results

### Test Run 1: `test/network_screen_test.dart`
```bash
/home/sword/flutter/bin/flutter test test/network_screen_test.dart
```
**Result:**
```text
00:24 +0: NetworkScreen UI renders with empty profile list
00:29 +1: NetworkScreen UI shows select profile message when no connection
00:30 +2: All tests passed!
```
- **Exit Code:** 0
- **Time:** 30 seconds
- **Status:** **PASS**

### Test Run 2: `test/auth_service_test.dart`
```bash
/home/sword/flutter/bin/flutter test test/auth_service_test.dart
```
**Result:**
```text
00:16 +0: AuthService errorMessage weak-password returns helpful message
00:16 +1: AuthService errorMessage email-already-in-use returns helpful message
00:16 +2: AuthService errorMessage wrong-password returns helpful message
00:16 +3: AuthService errorMessage user-not-found returns helpful message
00:16 +4: AuthService errorMessage generic error returns fallback message
00:16 +5: All tests passed!
```
- **Exit Code:** 0
- **Time:** 16 seconds
- **Status:** **PASS**

### Test Run 3: `test/bottom_nav_tab_index_test.dart`
- **Result:** Failed assertions (2 passed, 2 failed).
- **Cause:** `bottom_nav_tab_index_test.dart` performs static regex inspection on `lib/main.dart` searching for `_openSidebarTab(...)`. In the recent UI update (commit `f5ac5bb`), `_openSidebarTab` was unhooked from the UI (now an unused element at line 1422), so the regex returned 0 matches.

### Test Run 4: `test/ui_overflow_test.dart` and `test/widget_test.dart`
- **Result:** Failed during compilation.
- **Error:**
  ```text
  Compilation failed for testPath=test/widget_test.dart: 
  lib/widgets/file_browser/file_browser_app_bar.dart:106:27: Error: Can't find ']' to match '['.
                  children: [
                            ^
  ```

---

## 5. Critical Flaw Analysis: Syntax Blocker in `FileBrowserAppBar`

### 5.1 Root Cause & Evidence
In commit `f5ac5bb` ("Fix UI overflow in FileBrowserAppBar..."):
```diff
diff --git a/lib/widgets/file_browser/file_browser_app_bar.dart b/lib/widgets/file_browser/file_browser_app_bar.dart
@@ -104,3 +104,8 @@
               child: Row(
                 mainAxisSize: MainAxisSize.min,
                 children: [
                   if (!inSelectMode) ...[
                     ...
                   ] else ...[
                     ...
                   ),
-            ],
-          ],
-        ),
+                ],
+              ),
+            ),
+          ),
```
- Previously, two closing `],` brackets closed:
  1. `else ...[` collection-if array
  2. `children: [` collection array of `Row`
- The commit deleted both `],` and only inserted one `],`.
- Consequently, `children: [` on line 106 has no closing `]`.
- Verified by `dart analyze`:
  ```text
  error - lib/widgets/file_browser/file_browser_app_bar.dart:169:15 - Expected to find ']'. - expected_token
  ```

### 5.2 Proposed Fix
In `lib/widgets/file_browser/file_browser_app_bar.dart`:
```dart
// Line 167:
                    operations.sharePaths(context, controller.actionPaths),
                tooltip: 'Share…',
              ),
                ], // closes the else ...[
              ],   // <-- ADD MISSING CLOSING BRACKET for children: [
            ),
          ),
        ),
```

---

## 6. Recommendations for Writing Widget Tests (R1, R2, R3)

### 6.1 Strategy to Avoid Blocker During Authoring
Since the syntax error in `lib/widgets/file_browser/file_browser_app_bar.dart` only affects tests that import `file_browser.dart` (or `main.dart` directly):
1. **R2 (Navigation & Routing) and R3 (Drawer Accessibility)** tests can be written immediately by importing the specific screens (`screens/more_screen.dart`, `screens/unified_network_screen.dart`, `screens/tools_screen.dart`, `screens/cloud_browser_screen.dart`). These screens compile cleanly with zero errors.
2. **R1 (FileBrowserAppBar UI)** test requires fixing the missing `]` or testing `FileBrowserAppBar` once the syntax error is patched.

### 6.2 Implementation Blueprint: Widget Test for R2 (Navigation & Routing)

```dart
// test/navigation_routing_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swordfm/screens/more_screen.dart';
import 'package:swordfm/screens/unified_network_screen.dart';
import 'package:swordfm/screens/lan_screen.dart';
import 'package:swordfm/screens/network_screen.dart';

void main() {
  testWidgets('MoreScreen routes to UnifiedNetworkScreen with LAN and Servers tabs only', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MoreScreen(),
      ),
    );

    // Verify "Network & Servers" tile is present
    expect(find.text('Network & Servers'), findsOneWidget);
    expect(find.text('LAN Sharing, WebDAV, SFTP, SMB/NAS'), findsOneWidget);

    // Tap the tile
    await tester.tap(find.text('Network & Servers'));
    await tester.pumpAndSettle();

    // Verify UnifiedNetworkScreen is pushed
    expect(find.byType(UnifiedNetworkScreen), findsOneWidget);
    expect(find.text('LAN Sharing'), findsOneWidget);
    expect(find.text('Servers'), findsOneWidget);
    
    // Verify NO Cloud options are in UnifiedNetworkScreen
    expect(find.text('Google Drive'), findsNothing);
    expect(find.text('Dropbox'), findsNothing);
    expect(find.text('OneDrive'), findsNothing);
  });
}
```

### 6.3 Implementation Blueprint: Widget Test for R3 (Drawer Accessibility)

```dart
// test/drawer_accessibility_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swordfm/screens/more_screen.dart';
import 'package:swordfm/screens/tools_screen.dart';
import 'package:swordfm/screens/cloud_browser_screen.dart';

void main() {
  Widget buildHostScaffold(Widget child) {
    return MaterialApp(
      home: Scaffold(
        drawer: const Drawer(
          child: Text('RootDrawerContent'),
        ),
        body: child,
      ),
    );
  }

  group('Drawer accessibility in full-screen tabs', () {
    testWidgets('MoreScreen hamburger menu opens root Scaffold drawer', (tester) async {
      await tester.pumpWidget(buildHostScaffold(const MoreScreen()));
      await tester.pump();

      // Hamburger menu icon must be present when Navigator cannot pop
      expect(find.byIcon(Icons.menu), findsOneWidget);

      // Tap hamburger menu
      await tester.tap(find.byIcon(Icons.menu));
      await tester.pumpAndSettle();

      // Verify root drawer opens
      expect(find.text('RootDrawerContent'), findsOneWidget);
    });

    testWidgets('ToolsScreen hamburger menu opens root Scaffold drawer', (tester) async {
      await tester.pumpWidget(buildHostScaffold(const ToolsScreen()));
      await tester.pump();

      expect(find.byIcon(Icons.menu), findsOneWidget);
      await tester.tap(find.byIcon(Icons.menu));
      await tester.pumpAndSettle();

      expect(find.text('RootDrawerContent'), findsOneWidget);
    });

    testWidgets('CloudBrowserScreen hamburger menu opens root Scaffold drawer', (tester) async {
      await tester.pumpWidget(buildHostScaffold(const CloudBrowserScreen()));
      await tester.pump();

      expect(find.byIcon(Icons.menu), findsOneWidget);
      await tester.tap(find.byIcon(Icons.menu));
      await tester.pumpAndSettle();

      expect(find.text('RootDrawerContent'), findsOneWidget);
    });
  });
}
```

### 6.4 Implementation Blueprint: Widget Test for R1 (FileBrowserAppBar UI & Overflows)

```dart
// test/file_browser_app_bar_test.dart
// Note: Requires resolving the missing ']' in lib/widgets/file_browser/file_browser_app_bar.dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swordfm/widgets/file_browser/file_browser_app_bar.dart';
import 'package:swordfm/widgets/file_browser/file_browser_controller.dart';
import 'package:swordfm/widgets/file_browser/file_operations.dart';

void main() {
  testWidgets('FileBrowserAppBar does not overflow in selection mode on narrow viewport (360dp)', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0; // 360 x 800 dp
    addTearDown(tester.view.reset);

    final controller = FileBrowserController();
    // Simulate selection mode where all action buttons are shown
    controller.setMarkMode(true);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: PreferredSize(
            preferredSize: const Size.fromHeight(48),
            child: FileBrowserAppBar(
              controller: controller,
              operations: FileOperations(controller: controller),
              onRefresh: () async {},
            ),
          ),
          body: const SizedBox(),
        ),
      ),
    );
    await tester.pump();

    // Verify no RenderFlex exception occurred
    expect(tester.takeException(), isNull);
  });
}
```

---

## 7. Execution Constraint Reference Card for Agent Team

| Requirement | Constraint / Command | Notes |
|---|---|---|
| **Flutter Test Runner** | `/home/sword/flutter/bin/flutter test <path>` | The ONLY working test command on this machine. |
| **Dart Analyzer** | `/home/sword/flutter/bin/dart analyze <path>` | Fast static check for syntax & types. |
| **System Dart** | `/usr/sbin/dart` | **DO NOT USE** (fails dependency solving). |
| **Build Commands** | `flutter build ...` / `adb ...` | **FORBIDDEN** unless explicitly commanded by user. |
| **Mocking Framework** | Native `TestDefaultBinaryMessengerBinding` | Do not add mockito/mocktail; use existing platform channel mocks. |
| **Viewport Testing** | `tester.view.physicalSize` + `devicePixelRatio` | Always call `addTearDown(tester.view.reset)`. |
| **Root Scaffold Drawer** | Wrap test widget in `Scaffold(drawer: Drawer(...))` | Required when verifying `Scaffold.of(context).openDrawer()`. |
