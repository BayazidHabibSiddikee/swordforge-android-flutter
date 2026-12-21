# Scope: UI and Navigation Verification (R1-R4)

## Architecture
- Presentation Layer: Flutter Material 3 with One Dark theme.
- Navigation: `IndexedStack` inside `MainScreen`'s root `Scaffold` with 4 bottom destinations: Files (0), Cloud (1), Tools (2), More (3).
- Screens:
  - `CloudBrowserScreen`: Cloud storage provider browser (Google Drive, Dropbox, OpenDrive).
  - `ToolsScreen`: Utilities (Storage Analyzer, App Manager, Duplicate Finder, etc.).
  - `MoreScreen`: App options (Earn Points, Network & Servers, Settings).
  - `UnifiedNetworkScreen`: Tabbed view for LAN Sharing and Network Servers (SMB, SFTP, WebDAV).
- AppBar / Layout:
  - `FileBrowserAppBar`: Responsive toolbar with scrollable action group (`SingleChildScrollView(scrollDirection: Axis.horizontal, reverse: true)`) preventing RenderFlex overflow across narrow viewports (320px, 360px, 400px).
  - Drawer Access: `Icons.menu` leading action calling `Scaffold.of(context).openDrawer()` resolving to root `MainScreen` Scaffold.

## Feature Inventory
| # | Feature | Description | Milestone | Source |
|---|---------|-------------|-----------|--------|
| 1 | R1: FileBrowserAppBar UI Overflow Prevention | Selection mode with 9 action icons must not overflow on small screens (320px, 360px, 400px). Fix missing bracket syntax error on line 169. | M1 | Survey (Explorer 1) |
| 2 | R2: Navigation & Routing Verification | Cloud tab strictly routes to `CloudBrowserScreen`. MoreScreen "Network & Servers" routes to `UnifiedNetworkScreen` (LAN & Servers only, no Cloud). | M1 | Survey (Explorer 2) |
| 3 | R3: Drawer Accessibility Verification | Cloud, Tools, More, and Files tabs show hamburger menu and open root Scaffold drawer without context exceptions. | M1 | Survey (Explorer 2) |
| 4 | R4: Test Execution & Harness Verification | Execute tests using `/home/sword/flutter/bin/flutter test`. Provide clean widget tests in `test/`. | M1 | Survey (Explorer 3) |

## Milestones
| # | Name | Scope | Dependencies | Status |
|---|------|-------|-------------|--------|
| M1 | UI & Navigation Widget Tests & Verification | Fix bracket defect in `file_browser_app_bar.dart`, write widget tests for R1, R2, R3 in `test/`, execute tests via `/home/sword/flutter/bin/flutter test`, verify pass/fail status, and generate final verification report. | none | IN_PROGRESS |

## Test Plan & Acceptance Criteria
1. Fix syntax defect in `lib/widgets/file_browser/file_browser_app_bar.dart:168-169` (`fix_file_browser_app_bar_bracket.patch`).
2. Add `test/file_browser_app_bar_test.dart` verifying R1 layout at 320px, 360px, and 400px screen widths in selection mode (9 icons).
3. Add `test/ui_navigation_and_drawer_test.dart` verifying R2 (Cloud routing, MoreScreen -> UnifiedNetworkScreen isolation) and R3 (Drawer accessibility and `openDrawer()` invocation across tabs).
4. Run tests with `/home/sword/flutter/bin/flutter test test/file_browser_app_bar_test.dart` and `/home/sword/flutter/bin/flutter test test/ui_navigation_and_drawer_test.dart`.
5. Verify both test suites pass with 0 failures.
