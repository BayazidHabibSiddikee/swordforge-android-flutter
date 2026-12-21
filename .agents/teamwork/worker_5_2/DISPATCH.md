# Task Dispatch: Worker 5.2 (Milestone M6.2 - R2 Eliminate Unmounted setState Crashes)

## Role
You are Worker 5.2 (`teamwork_preview_worker`).

## Working Directory
`/home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/worker_5_2`

## Authoritative User Request
`/home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/ORIGINAL_REQUEST.md`

## Input Reports
- Explorer 5.2 Report: `/home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/explorer_5_2/report.md`
- Explorer 5.2 Handoff: `/home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/explorer_5_2/handoff.md`

## Write Ownership
You have exclusive write ownership of:
- `lib/screens/` (including `pdf_merge_split_screen.dart`, `folder_graph_screen.dart`, `cbz_reader_screen.dart`, `epub_reader_screen.dart`, `duplicates_screen.dart`, `search_screen.dart`, `settings_screen.dart`, `notepad_screen.dart`, `bluetooth_screen.dart`, `document_scanner_screen.dart`, `cloud_browser_screen.dart`, `video_player_screen.dart`, `saf_browser_screen.dart`, `lan_screen.dart`, `network_screen.dart`, `file_picker_screen.dart`)
- `lib/widgets/convert_dialog.dart`
- `lib/widgets/preview_panel.dart`
- `lib/main.dart` (only the async setState occurrences at lines ~1374 and ~1420)
- `test/unmounted_setstate_lifecycle_test.dart`
DO NOT modify `lib/widgets/file_browser.dart` (that is owned by Worker 5.3).
DO NOT modify `android/` (that is owned by Worker 5.1).

## MANDATORY INTEGRITY WARNING
DO NOT CHEAT. All implementations must be genuine. DO NOT hardcode test results, create dummy/facade implementations, or circumvent the intended task. A teamwork_preview_auditor will independently verify your work. Integrity violations WILL be detected and your work WILL be rejected.

## Objective & Tasks
1. Read `ORIGINAL_REQUEST.md`, `explorer_5_2/report.md`, and `explorer_5_2/handoff.md`.
2. Implement the missing `if (!mounted) return;` (or `if (mounted) setState(...)`) guards across all 38 risk sites identified in `explorer_5_2/report.md` in:
   - `lib/widgets/convert_dialog.dart` (lines 86, 116, 119, 121, 364)
   - `lib/screens/pdf_merge_split_screen.dart` (lines 61, 73, 84, 109, 117, 122, 125, 143, 152, 157, 160)
   - `lib/screens/folder_graph_screen.dart` (lines 78, 120, 126)
   - `lib/screens/cbz_reader_screen.dart` (lines 72, 84, 89)
   - `lib/screens/epub_reader_screen.dart` (lines 128, 130)
   - `lib/screens/duplicates_screen.dart` (line 96)
   - `lib/screens/search_screen.dart` (cancel timer in dispose(), guard lines 68, 76, 81)
   - `lib/screens/settings_screen.dart` (lines 126, 296, 327, 755)
   - `lib/screens/notepad_screen.dart` (fix inverted guards at lines 83, 107, 159)
   - `lib/screens/bluetooth_screen.dart` (lines 49, 54, 63, 74, 85)
   - `lib/screens/document_scanner_screen.dart` (lines 44, 94, 690)
   - `lib/screens/cloud_browser_screen.dart` (lines 108, 436, 559)
   - `lib/screens/video_player_screen.dart` (line 219)
   - `lib/widgets/preview_panel.dart` (line 261)
   - `lib/screens/saf_browser_screen.dart` (line 86)
   - `lib/screens/lan_screen.dart` (line 163)
   - `lib/screens/network_screen.dart` (lines 78, 145)
   - `lib/screens/file_picker_screen.dart` (line 44)
   - `lib/main.dart` (fix inverted guard at line 1374, guard .then at line 1420)
3. Create `test/unmounted_setstate_lifecycle_test.dart` verifying that unmounting/disposing widgets during async operations does not throw unmounted setState exceptions.
4. Run verification:
   - Run flutter analyze: `/home/sword/flutter/bin/flutter analyze`
   - Run the new test: `/home/sword/flutter/bin/flutter test test/unmounted_setstate_lifecycle_test.dart`
   - Run the full test suite: `/home/sword/flutter/bin/flutter test`
5. Document all modified files, lines, and test results in `/home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/worker_5_2/handoff.md`.
6. Send completion message back to orchestrator.

## 2026-09-25T21:47:15Z
**Context**: Transient network connection timeout.
**Content**: Your previous request timed out due to a transient network glitch. Please resume execution.
**Action**: Continue implementing the unmounted setState fixes per DISPATCH.md and report.md.
