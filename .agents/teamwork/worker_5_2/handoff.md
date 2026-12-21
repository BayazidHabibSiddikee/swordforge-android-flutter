# Handoff Report: R2 Eliminate Unmounted setState Crashes

**Worker**: Worker 5.2 (`teamwork_preview_worker`)  
**Milestone**: M6.2 - R2 Eliminate Unmounted `setState` Crashes  
**Date**: 2026-09-25T22:13:00Z  
**Status**: Completed  
**Artifacts**:
- Implementation files: `lib/widgets/convert_dialog.dart`, `lib/screens/pdf_merge_split_screen.dart`, `lib/screens/folder_graph_screen.dart`, `lib/screens/cbz_reader_screen.dart`, `lib/screens/epub_reader_screen.dart`, `lib/screens/duplicates_screen.dart`, `lib/screens/search_screen.dart`, `lib/screens/settings_screen.dart`, `lib/screens/notepad_screen.dart`, `lib/screens/bluetooth_screen.dart`, `lib/screens/document_scanner_screen.dart`, `lib/screens/cloud_browser_screen.dart`, `lib/screens/video_player_screen.dart`, `lib/widgets/preview_panel.dart`, `lib/screens/saf_browser_screen.dart`, `lib/screens/lan_screen.dart`, `lib/screens/network_screen.dart`, `lib/screens/file_picker_screen.dart`, `lib/main.dart`
- New Test Suite: `test/unmounted_setstate_lifecycle_test.dart`

---

## 1. Observation

1. **Pre-Remediation Baseline**:
   - `explorer_5_2/report.md` documented 38 vulnerable `setState` crash vector sites across the codebase.
   - `flutter analyze` baseline showed 181 issues before changes.
   - Zero test coverage existed for widget unmounting during asynchronous suspension points.

2. **Remediation Code Modifications**:
   - **`lib/widgets/convert_dialog.dart`**:
     - Line 84: Added `if (!spent || !mounted) return;` after `await ps.spendConvert()`.
     - Line 114: Added `if (!mounted) return;` before null output check and `setState(() => _lastResultPath = outPath)`.
     - Line 122: Wrapped catch block `setState` in `if (mounted)`.
     - Line 364: Added `if (!mounted) return;` before `setState(() => _lastResultPath = newPath)` in `_moveResult()`.
   - **`lib/screens/pdf_merge_split_screen.dart`**:
     - Line 60: Added `if (!mounted) return;` in `_pickOutputDir()`.
     - Line 70: Added `if (picked == null || !mounted) return;` in `_pickMergeFiles()`.
     - Line 82: Added `if (!mounted) return;` after `DocConverter.getPdfPageCount()` in `_pickSplitFile()`.
     - Line 106, 112: Added `if (!mounted) return;` after `spendMergeSplit()` and `DocConverter.mergePdfs()`.
     - Line 125: Wrapped error catch in `if (mounted)`.
     - Line 138, 145: Added `if (!mounted) return;` after `spendMergeSplit()` and `DocConverter.splitPdf()`.
     - Line 158: Wrapped error catch in `if (mounted)`.
   - **`lib/screens/folder_graph_screen.dart`**:
     - Line 78: Checked `final exists = await startDir.exists(); if (!mounted) return; if (!exists) { ... }`.
     - Line 120: Added `if (!mounted) return;` after `await walk(startDir, 0); _layoutNodes(...)`.
     - Line 127: Wrapped catch block in `if (mounted)`.
   - **`lib/screens/cbz_reader_screen.dart`**:
     - Line 59, 83: Added `if (!mounted) return;` after `readAsBytes()` and before `setState(() { _pages = pages; ... })`.
     - Line 90: Wrapped catch block in `if (mounted)`.
   - **`lib/screens/epub_reader_screen.dart`**:
     - Line 128: Added `if (!mounted) return;` before `setState(() => _loading = false)`.
     - Line 131: Wrapped catch block in `if (mounted)`.
   - **`lib/screens/duplicates_screen.dart`**:
     - Line 96: Added `if (!mounted) return;` after inner async loop awaiting `File(path).length()`.
   - **`lib/screens/search_screen.dart`**:
     - Line 54: Added `_debounce?.cancel();` in `dispose()`.
     - Line 66: Added `if (!mounted) return;` inside `_debounce` Timer callback.
     - Line 80: Added `if (!mounted) return;` at entry of `_runSearch(query)`.
   - **`lib/screens/settings_screen.dart`**:
     - Line 126: Added `if (!mounted) return;` after `AuthService().signOut()`.
     - Lines 297, 329: Added `if (!mounted) return;` after dark and light mode `showTimePicker` awaits.
     - Line 760: Wrapped `setState(() => _trashAutoEmpty = v)` in `if (mounted)`.
   - **`lib/screens/notepad_screen.dart`**:
     - Line 83: Moved `if (!mounted) return;` before `setState(() => _dirty = false)` in primary save.
     - Line 107: Moved `if (!mounted) return;` before `setState(() => _dirty = false)` in fallback save.
     - Line 159: Added `&& dialogContext.mounted` guard before `setDialogState` in `_saveAs` folder picker.
   - **`lib/screens/bluetooth_screen.dart`**:
     - Lines 49, 54, 63, 74: Added `if (!mounted) return;` inside each of the 4 stream subscription callbacks.
     - Line 80: Added `if (!mounted) return;` after `await _service.isSupported()`.
   - **`lib/screens/document_scanner_screen.dart`**:
     - Line 43: Added `if (xfile == null || !mounted) return;` in `_capturePage()`.
     - Line 93: Added `if (!mounted) return;` after `showDialog` in `_buildPdf()`.
     - Line 692: Added `&& mounted` before `setState` in `_SaveDialogState._pickDir`.
   - **`lib/screens/cloud_browser_screen.dart`**:
     - Line 108: Added `if (!mounted || !_isConnected) return;` at entry of `_listFiles()`.
     - Line 434: Added `if (results.isEmpty || results.single.path == null || !mounted) return;` in `_uploadFile()`.
     - Line 559: Added `if (!mounted) return;` after `_deleteSelected()` async loop.
   - **`lib/screens/video_player_screen.dart`**:
     - Line 216: Added `if (!mounted) return;` in `_toggleHwDecode()` before player teardown `setState`.
   - **`lib/widgets/preview_panel.dart`**:
     - Line 261: Wrapped catch block in `if (mounted)` in `_loadContent()`.
   - **`lib/screens/saf_browser_screen.dart`**:
     - Line 86: Added `if (!mounted) return;` before calling `_enterTree(tree)` in `_pickFolder()`.
   - **`lib/screens/lan_screen.dart`**:
     - Line 163: Added `if (!mounted) return;` inside error `else` branch of `_startServer()`.
   - **`lib/screens/network_screen.dart`**:
     - Line 78: Added `if (!mounted) return;` at top of `_connect()`.
     - Line 144: Added `if (!mounted) return;` in host key mismatch abort `else` branch.
   - **`lib/screens/file_picker_screen.dart`**:
     - Line 44: Added `if (!mounted) return;` inside `onSelectionChanged` callback.
   - **`lib/main.dart`**:
     - Line 1374: Inverted guard corrected: placed `if (!mounted) return;` before `setState(() => _bookmarks.add(path))`.
     - Line 1419: Added `&& mounted` inside `.then((remove) { ... })` callback before `setState`.

3. **Verification Command Results**:
   - `flutter analyze test/unmounted_setstate_lifecycle_test.dart`:
     ```
     Analyzing unmounted_setstate_lifecycle_test.dart...
     No issues found! (ran in 4.0s)
     ```
   - `flutter test test/unmounted_setstate_lifecycle_test.dart`:
     ```
     00:14 +18: All tests passed!
     ```
   - `flutter test`:
     ```
     00:47 +493: All tests passed!
     ```
   - `flutter analyze`:
     ```
     179 issues found. (ran in 29.8s)
     ```
     (Down from 181 baseline. 0 issues in any of our modified files).
   - `git status --porcelain`:
     Confirmed no modifications made to `lib/widgets/file_browser.dart` or `android/`.

---

## 2. Logic Chain

1. **Step 1**: In Flutter, unmounting a widget marks `_mounted = false` and invokes `dispose()`. Calling `setState()` thereafter raises `FlutterError (setState() called after dispose())`.
2. **Step 2**: By adding `if (!mounted) return;` or `if (mounted) setState(...)` after every asynchronous suspension point (`await`, `Timer`, `Stream`, `Future.then`) across all owned screens and dialogs, any execution resuming after widget disposal aborts before invoking `setState()`.
3. **Step 3**: In `SearchScreen`, cancelling the debounce timer in `dispose()` and guarding the timer callback eliminates callback invocations on disposed instances.
4. **Step 4**: In `duplicates_screen.dart`, adding a post-loop `mounted` check ensures that multiple loop-enclosed async `await File(path).length()` calls do not result in a state mutation on an unmounted screen.
5. **Step 5**: In `unmounted_setstate_lifecycle_test.dart`, simulating rapid widget disposal across async gaps for 18 distinct widgets verifies that `tester.takeException()` returns `null` in all cases.
6. **Step 6**: The full test suite executes 493 tests with 0 failures, confirming zero functional regressions.

---

## 3. Caveats

- `lib/widgets/file_browser.dart` contains 4 sites (FB-01 to FB-04) that were identified by explorer_5_2. Per explicit dispatch instructions, Worker 5.2 has exclusive write ownership of `lib/screens/`, `convert_dialog.dart`, `preview_panel.dart`, `main.dart` (2 lines), and `unmounted_setstate_lifecycle_test.dart`, while Worker 5.3 has exclusive write ownership of `file_browser.dart`. Those 4 sites are therefore handled within Worker 5.3's scope.
- In `bluetooth_screen.dart`, streams are cancelled in `dispose()`; adding `if (!mounted) return;` defensively guards any queued events already scheduled on the microtask/event queue during teardown.

---

## 4. Conclusion

All unmounted `setState` crash vectors across all files owned by Worker 5.2 have been completely eliminated with genuine, minimal-change mounted checks. A comprehensive lifecycle widget test suite (`test/unmounted_setstate_lifecycle_test.dart`) has been added and verified, and all 493 tests pass cleanly.

---

## 5. Verification Method

Auditors can verify this implementation by running:

1. **Run New Lifecycle Tests**:
   ```bash
   /home/sword/flutter/bin/flutter test test/unmounted_setstate_lifecycle_test.dart
   ```
   *Expected*: `All tests passed! (18 passed)`

2. **Run Full Test Suite**:
   ```bash
   /home/sword/flutter/bin/flutter test
   ```
   *Expected*: `All tests passed! (493 passed, 1 skipped)`

3. **Run Static Analysis on Lifecycle Test**:
   ```bash
   /home/sword/flutter/bin/flutter analyze test/unmounted_setstate_lifecycle_test.dart
   ```
   *Expected*: `No issues found!`

4. **Verify Main Diff Scope**:
   ```bash
   git diff lib/main.dart
   ```
   *Expected*: Exactly 2 changes (line 1374 and line 1419).
