# Handoff Report — Explorer 1 (Codebase & Functional Explorer)

**Date**: 2026-09-25  
**Working Directory**: `/home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/explorer_survey_1`  
**Recipient**: Parent Agent (`d777e613-60e6-4fd1-9cb0-2465b06309f9`)  
**Scope**: Codebase Survey & R1 Functional Correctness and Edge Cases  

---

## 1. Observation

Direct observations from tool executions, static analysis, and code inspections:

1. **Test Failures**: Executing `/home/sword/flutter/bin/flutter test` resulted in 7 failing tests out of 417:
   - `test/doc_converter_test.dart:217`: `DocConverter file operations fromPdf extracts text from a generated PDF` failed with:
     ```
     PlatformNotSupportedException: Actual platform not supported by it method, try use another
       package:pdfx/src/renderer/interfaces/document.dart 76:31 assertHasPdfSupport
     ```
   - `test/real_pdf_test.dart: ME 3256 Lab Guideline Manual PDF fromPdf extracts text without crashing` and `toText round-trips PDF to TXT` failed with identical `PlatformNotSupportedException`.
   - `test/docx_reader_test.dart`: `first zoom-in tap does not throw and animates` and `rapid zoom taps re-target without throwing` failed with:
     ```
     The finder "Found 0 widgets with widget matching predicate: []" (used in a call to "tap()") could not find any matching widgets.
     ```
   - `test/real_ruet_markdown_test.dart`: Failed due to uninitialized Flutter bindings (`ServicesBinding.instance`).

2. **Video Player Touch & Drag**:
   - In `lib/screens/video_player_screen.dart:663-668`, `GestureDetector` specifies `onHorizontalDragStart`, `onHorizontalDragUpdate`, and `onHorizontalDragEnd`, but lacks `onHorizontalDragCancel`.
   - In `lib/screens/video_player_screen.dart:897-903`, the seekbar tap calculation divides `d.localPosition.dx` by `box.size.width`, where `box` is `context.findRenderObject() as RenderBox?` representing the whole screen (`context` from `build()`), while the seek bar is padded by 16px on each side.
   - In `lib/screens/video_player_screen.dart:107-119` and `440-454`, `MethodChannel('com.swordfm/video_actions').setMethodCallHandler` registers a closure calling `Navigator.of(context).pop()` without clearing the handler in `dispose()`.

3. **Document Conversion & Path Resolution**:
   - In `lib/services/doc_converter.dart:1293-1301`, `_resolveOutputPath` executes:
     ```dart
     final dir = _isWritable(sourceDir) ? sourceDir : AppPaths.swordfmDownloads;
     Directory(dir).createSync(recursive: true);
     return p.join(dir, '$base$newExt');
     ```
     On Android 11+ without `MANAGE_EXTERNAL_STORAGE`, `AppPaths.swordfmDownloads` is `/storage/emulated/0/Download/SwordFM`. `Directory.createSync` throws `FileSystemException: Permission denied`.
   - In `lib/services/doc_converter.dart:484-497`, `fromPdf` bypassed `_extractPdfTextSync` with comment `// User requested: "don't go for dart use C ocr tessaract etc"` and strictly calls `_ocrPdf`, causing `_extractPdfMarkdownSync` at line 1447 to become dead code.
   - In `lib/widgets/convert_dialog.dart:357`, `_moveResult` executes:
     ```dart
     await File(_lastResultPath!).rename(newPath);
     ```
     Moving across storage volumes (e.g. app internal cache to external SD card) triggers POSIX `EXDEV` (errno 18).
   - In `lib/services/doc_converter.dart:963-966`, `_parsePageRange` uses `List.generate(to - from + 1, ...)` without validating `to >= from` or `to <= total`.

4. **UI Layouts & Navigation**:
   - In `lib/screens/text_reader_screen.dart:108, 213, 217`, the AppBar title and error text use `color: Colors.black87` and `Colors.black54` directly over `OneDarkColors.bg` (`#282c34`), producing black text on dark background.
   - In `lib/main.dart:683, 748`, sidebar actions invoke `() => _openSidebarTab(4)` for Network and `() => _openSidebarTab(5)` for Cloud. In `IndexedStack` (lines 967-968) and `NavigationBar` (lines 996-997), tab 4 is `EarnPointsScreen` and tab 5 is `SettingsScreen`.
   - In `lib/screens/docx_reader_screen.dart:262`, `onDoubleTap: () {}` was passed as an empty lambda.

5. **Points Economy**:
   - In `lib/widgets/file_browser.dart:680-685`, opening ANY file (even local photos/text) deducts 0.5 points via `await ps.spendView()`, blocking user access to local files when points hit 0.
   - In `lib/widgets/convert_dialog.dart:77` and `lib/screens/pdf_merge_split_screen.dart:108, 142`, points are deducted before running the conversion/merge without a refund on error.

---

## 2. Logic Chain

1. **Video Dragging Lockup**: Because `onHorizontalDragCancel` is omitted from `GestureDetector` (Obs 2), any interruption by Android's gesture navigation, incoming notification shade, or system dialog cancels the drag stream without firing `onHorizontalDragEnd`. Consequently, `_isDragging` remains `true` and the drag seek overlay remains permanently frozen over the video.
2. **Seekbar Truncation**: Because `box` resolves to the screen scaffold width `W` instead of the seekbar width `W - 32` (Obs 2), the maximum seek fraction reachable via touch tap is `(W - 32) / W` (~0.91 on 360dp screens). Therefore, users are physically prevented from seeking to the final 9% of the video timeline via tap.
3. **Conversion Failure on Scoped Storage**: In `_resolveOutputPath`, the fallback path `/storage/emulated/0/Download/SwordFM` is checked with synchronous `createSync` (Obs 3). On Android 11+ without all-files access, `createSync` throws `FileSystemException`, which is caught by calling methods (`toPdf`, `toDocx`), causing them to return `null`. Therefore, the asynchronous fallback in `writeBytesResilient` to the app internal documents directory is completely bypassed, breaking document conversion on scoped storage.
4. **Test Regressions in PDF Conversion**: Bypassing digital PDF text extraction in `fromPdf` in favor of OCR via `pdfx` (Obs 3) introduces an external plugin dependency that cannot execute on non-Android test environments (`PlatformNotSupportedException`). This directly caused 3 unit test failures and causes extreme latency and degradation for digital vector PDFs on device.
5. **Navigation Misdirection**: Commit `5cf187f` shifted bottom bar tabs to insert `EarnPointsScreen` at index 4, but left sidebar callbacks targeting indices 4 and 5 (Obs 4). Therefore, tapping "Network" or "Cloud" in the sidebar opens the Earn Points ad screen or Settings screen instead of the network/cloud browser.

---

## 3. Caveats

- **Device-Specific Testing**: This survey executed static analysis, unit tests, and code auditing on Linux host. Specific OEM video decoding hardware acceleration quirks (e.g. MediaTek vs Snapdragon libmpv HW decoders) require physical device integration testing.
- **Termux & Native Shell**: The external Termux integration (`RUN_COMMAND` intent and python `tools/swordconv`) was mapped in `plan.md` but is an external dependency rather than an in-app module.

---

## 4. Conclusion

The SwordFM Android V1 codebase has an ambitious, broad feature set with high test coverage (>400 passing tests), but suffers from critical functional and edge-case regressions introduced during recent rapid feature additions:
1. **Video Player**: Critical gesture cancel lockup (BUG-V01), seekbar width mismatch (BUG-V02), unmounted context pop/memory leak (BUG-V06), and unconstrained PiP (BUG-V05).
2. **Document Conversion**: Silent file overwrite (BUG-D01), scoped storage creation failure (BUG-D02), digital extraction bypassed for OCR causing test suite failure (BUG-D03), and cross-device link crash (BUG-D04).
3. **UI & Navigation**: Invisible black-on-dark text in reader (BUG-U01), misrouted sidebar navigation (BUG-U02), and disabled DOCX double-tap zoom (BUG-U03).
4. **Economy & Usability**: Aggressive point deduction on local file preview (locking users out of local files at 0 points) and unrefunded deductions on failed conversions.

All 16 findings have clear root causes and concrete fix recommendations documented in `/home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/explorer_survey_1/survey_r1_report.md`.

---

## 5. Verification Method

To independently verify these findings:
1. **Failing Test Reproduction**:
   Run the following commands using the repository Flutter SDK:
   ```bash
   /home/sword/flutter/bin/flutter test test/doc_converter_test.dart
   /home/sword/flutter/bin/flutter test test/docx_reader_test.dart
   /home/sword/flutter/bin/flutter test test/real_pdf_test.dart
   ```
   Notice the 5 failures in `doc_converter_test.dart`, `docx_reader_test.dart`, and `real_pdf_test.dart`.
2. **Visual Inspection**:
   - Inspect `lib/screens/text_reader_screen.dart:108` to verify `color: Colors.black87` over `backgroundColor: OneDarkColors.bg`.
   - Inspect `lib/main.dart:683, 748` to verify sidebar actions targeting tab indices 4 and 5.
   - Inspect `lib/screens/video_player_screen.dart:663-668` to verify the absence of `onHorizontalDragCancel`.
   - Inspect `lib/services/doc_converter.dart:1298-1299` to verify `createSync` on `AppPaths.swordfmDownloads`.
