# Task Dispatch: Worker 5.3 (Milestone M6.3 - R1 Dismantle FileBrowser God Class)

## Role
You are Worker 5.3 (`teamwork_preview_worker`).

## Working Directory
`/home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/worker_5_3`

## Authoritative User Request
`/home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/ORIGINAL_REQUEST.md`

## Input Reports & Architectural Specification
- Explorer 5.1 Report: `/home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/explorer_5_1/report.md`
- Explorer 5.1 Handoff: `/home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/explorer_5_1/handoff.md`

## Write Ownership
You have exclusive write ownership of:
- `lib/widgets/file_browser.dart`
- `lib/widgets/file_browser/` (all subfiles and subdirectories)
DO NOT modify any other files in `lib/screens/` or `android/`.

## MANDATORY INTEGRITY WARNING
DO NOT CHEAT. All implementations must be genuine. DO NOT hardcode test results, create dummy/facade implementations, or circumvent the intended task. A teamwork_preview_auditor will independently verify your work. Integrity violations WILL be detected and your work WILL be rejected.

## Objective & Tasks
1. Read `ORIGINAL_REQUEST.md`, `explorer_5_1/report.md`, and `explorer_5_1/handoff.md`.
2. Dismantle `lib/widgets/file_browser.dart` (~4,356 lines down to target ~280 lines, strictly < 1,000 lines) by extracting cohesive single-responsibility widgets, controllers, types, and dialogs into `lib/widgets/file_browser/`:
   - `lib/widgets/file_browser/file_browser_types.dart`: Enums (`ViewMode`, `SortOption`, `SortDir`, `SelectionMode`, `FileTypeFilter`, `ArchiveFormat`), notifiers (`viewModeNotifier`, `showHiddenNotifier`, `rootModeNotifier`), DTOs (`SelectionInfo`, `ClipboardInfo`), persistence functions (`loadPersistedViewMode`, `savePersistedViewMode`, etc.).
   - `lib/widgets/file_browser/file_browser_controller.dart`: State management (`ChangeNotifier`), directory traversal, sorting, filtering, selection, bookmarks, history, with `!_disposed` guards and unmounted safety.
   - `lib/widgets/file_browser/file_operations_service.dart`: Business logic for copy, cut, paste, delete, shred, rename, compression, extraction, and opening files.
   - `lib/widgets/file_browser/file_browser_app_bar.dart`: Path breadcrumbs, search, sort options, view mode toggling, multi-select action header.
   - `lib/widgets/file_browser/file_action_bottom_bar.dart`: Bottom action buttons (copy, cut, paste, delete, share, rename, info, archive).
   - `lib/widgets/file_browser/file_list_view.dart`, `file_grid_view.dart`, `file_grid_item.dart`: Content rendering, item gestures, icons, drag/drop.
   - `lib/widgets/file_browser/dialogs/batch_rename_dialog.dart`: Extracted `_BatchRenameDialog`.
   - `lib/widgets/file_browser/dialogs/folder_picker_dialog.dart`: Extracted `_FolderPickerDialog`.
   - `lib/widgets/file_browser/dialogs/video_thumbnail.dart`: Extracted `_VideoThumbnail`.
   - Any additional dialogs/helpers per `explorer_5_1/report.md`.
3. In `lib/widgets/file_browser.dart`:
   - Re-export all types, notifiers, controllers, and widgets to ensure 100% backward compatibility for `main.dart`, `settings_screen.dart`, `search_screen.dart`, and `file_picker_screen.dart`.
   - Implement `FileBrowser` coordinator as a clean, cohesive widget (< 1,000 lines, target ~280 lines) wrapping controller, app bar, list/grid view, and action bottom bar.
   - Guard all async calls (`_computeFolderSize`, `showDateRangePicker`, dialogs) with `if (!mounted) return;`.
4. Run verification:
   - Line count verification: `wc -l lib/widgets/file_browser.dart` (Must be strictly < 1,000 lines).
   - Flutter analyze: `/home/sword/flutter/bin/flutter analyze lib/widgets/file_browser.dart lib/widgets/file_browser/`
   - Run widget tests: `/home/sword/flutter/bin/flutter test test/widget_test.dart test/ui_overflow_test.dart test/unmounted_setstate_lifecycle_test.dart`
   - Run full test suite: `/home/sword/flutter/bin/flutter test` (All 493+ tests must pass with 0 failures).
5. Document all extracted files, line counts, and test outcomes in `/home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/worker_5_3/handoff.md`.
6. Send completion message back to orchestrator.


## 2026-09-25T22:13:46Z
From: 387fa5ca-565e-48fe-9a29-4ff973bd7681 (parent)
You are Worker 5.3 (teamwork_preview_worker).
Your working directory is: /home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/worker_5_3
The authoritative user request is: /home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/ORIGINAL_REQUEST.md
Your detailed task assignment is written in: /home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/worker_5_3/DISPATCH.md
Input specification & architectural reports:
- /home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/explorer_5_1/report.md
- /home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/explorer_5_1/handoff.md

Write ownership:
You have exclusive write ownership of:
- `lib/widgets/file_browser.dart`
- `lib/widgets/file_browser/` (all subfiles and directories)
DO NOT modify any other files.

MANDATORY INTEGRITY WARNING:
DO NOT CHEAT. All implementations must be genuine. DO NOT hardcode test results, create dummy/facade implementations, or circumvent the intended task. A teamwork_preview_auditor will independently verify your work. Integrity violations WILL be detected and your work WILL be rejected.

Tasks:
1. Read ORIGINAL_REQUEST.md, DISPATCH.md, and explorer_5_1/report.md.
2. Dismantle `lib/widgets/file_browser.dart` (~4,356 lines down to target ~280 lines, strictly < 1,000 lines) by extracting cohesive single-responsibility widgets, controllers, types, and dialogs into `lib/widgets/file_browser/`:
   - `lib/widgets/file_browser/file_browser_types.dart`: Enums, value notifiers, DTOs, persistence functions.
   - `lib/widgets/file_browser/file_browser_controller.dart`: State management (ChangeNotifier), directory navigation, sorting, filtering, selection, bookmarks, history, with `!_disposed` and unmounted safety.
   - `lib/widgets/file_browser/file_operations_service.dart`: File I/O operations (copy, cut, paste, delete, shred, rename, archive, open).
   - `lib/widgets/file_browser/file_browser_app_bar.dart`: Breadcrumbs, search, sort options, view mode toggle, multi-select header.
   - `lib/widgets/file_browser/file_action_bottom_bar.dart`: Action buttons (copy, cut, paste, delete, share, rename, info, archive).
   - `lib/widgets/file_browser/file_list_view.dart`, `file_grid_view.dart`, `file_grid_item.dart`: Rendering and gestures.
   - `lib/widgets/file_browser/dialogs/batch_rename_dialog.dart`, `folder_picker_dialog.dart`, `video_thumbnail.dart`, etc.
3. In `lib/widgets/file_browser.dart`:
   - Re-export all symbols so callers (`main.dart`, `settings_screen.dart`, `search_screen.dart`, `file_picker_screen.dart`) maintain 100% compatibility.
   - Keep total lines strictly < 1,000 lines (target ~280 lines).
   - Guard all async calls with `if (!mounted) return;`.
4. Run verification:
   - Line count: `wc -l lib/widgets/file_browser.dart` (< 1,000 lines).
   - Analysis: `/home/sword/flutter/bin/flutter analyze lib/widgets/file_browser.dart lib/widgets/file_browser/`
   - Run tests: `/home/sword/flutter/bin/flutter test test/widget_test.dart test/ui_overflow_test.dart test/unmounted_setstate_lifecycle_test.dart`
   - Run full test suite: `/home/sword/flutter/bin/flutter test` (All 493+ tests must pass, 0 failures).
5. Document all extracted files, line counts, and test outputs in `/home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/worker_5_3/handoff.md`.
6. Send completion message back to orchestrator_5 (conversation ID: 387fa5ca-565e-48fe-9a29-4ff973bd7681).
