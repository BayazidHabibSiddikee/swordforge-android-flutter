## 2026-09-25T09:40:08Z
You are Worker 1: Lead Remediation Worker for SwordFM Android V1.
Your working directory is: /home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/worker_1
Project root: /home/sword/Documents/android/SwordFM_Android_V1

MANDATORY FIRST STEP:
Read /home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/ORIGINAL_REQUEST.md, specifically the section '## Follow-up — 2026-09-25T09:24:01Z'.
Also read the detailed Explorer handoff reports:
- /home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/explorer_r1_r4_1/handoff.md
- /home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/explorer_r2_r3_1/handoff.md
- /home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/explorer_r5_1/handoff.md

MANDATORY INTEGRITY WARNING:
DO NOT CHEAT. All implementations must be genuine. DO NOT hardcode test results, create dummy/facade implementations, or circumvent the intended task. A teamwork_preview_auditor will independently verify your work. Integrity violations WILL be detected and your work WILL be rejected.

EXCLUSIVE WRITE OWNERSHIP:
You have exclusive write ownership of the following target files:
- `android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt`
- `android/app/src/main/kotlin/com/swordfm/swordfm/BluetoothShareService.kt`
- `android/app/src/main/AndroidManifest.xml`
- `lib/services/doc_converter.dart`
- `lib/main.dart`
- `lib/widgets/premium_gate.dart`
- `lib/screens/settings_screen.dart`
- `lib/services/donation_service.dart`
- `lib/services/entitlement_service.dart`
- `lib/screens/auth_screen.dart`
- `lib/screens/help_screen.dart`
- Test files in `test/` as needed to ensure test suite passes

TASKS TO IMPLEMENT:

1. R1: Prevent Arbitrary File Writes (SEC-01 & SEC-02)
   - In `MainActivity.kt`:
     - Sanitize `fileName` in `handleOpenIntent`: extract base name (`File(name).name`), strip path separators (`/`, `\`) and null bytes, handle blank/empty/dot fallback.
     - Confine target cache files strictly within `File(cacheDir, "opened")`. Enforce canonical containment check: verify `cacheFile.canonicalPath.startsWith(targetDir.canonicalPath + File.separator)`. Throw `SecurityException` on traversal attempt. Pass sanitized fileName to Flutter.
     - Add guard to ignore `storagesfm://` scheme in `handleOpenIntent`.
     - In Bluetooth reception loop in `MainActivity.kt`: sanitize incoming `filename` from JSON metadata, strip directory traversal, enforce canonical containment within download folder (`File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "SwordFM")`), and run collision checks on sanitized base name and extension.
   - In `BluetoothShareService.kt`:
     - Sanitize incoming `filename` from JSON metadata, strip traversal tokens, enforce canonical containment within download folder (`Download/SwordFM`), and run collision checks on sanitized base name and extension.

2. R2: Restore Digital PDF Extraction (BUG-D03)
   - In `lib/services/doc_converter.dart`:
     - In `fromPdf`: Attempt pure-Dart text extraction first using `_extractPdfTextSync(sourcePath)`. If non-null and not empty/blank, write output and return path. Fall back to OCR (`_ocrPdf`) ONLY if digital text is null or empty.
     - In `toMarkdown`: Attempt `_extractPdfMarkdownSync(sourcePath)` first. Fall back to `_ocrPdf` ONLY if digital extraction returns empty.
     - In `pdfToText`: Update to attempt pure-Dart digital extraction first (or route to `fromPdf`), instead of unconditionally calling `pdfToTextOcr`.

3. R3: Secure Deep Link File Disclosure (SEC-03)
   - In `lib/main.dart`:
     - In `_openFileFromIntent`:
       - Block `..` and null bytes.
       - Resolve canonical path/symbolic links inside a `try { file.resolveSymbolicLinksSync() } catch (_) { return; }` block.
       - Explicitly reject internal app sandbox directories (e.g. `/data/user/`, `/data/data/`, `shared_prefs`, `databases`, `no_backup`). Exception: allow legitimately cached opened files (`.../cache/opened/`).
       - Enforce that the canonical path resides within safe user-facing shared storage (e.g. `/storage/emulated/`, `/sdcard/`, `/storage/`, `AppPaths.home`, volume paths, or `cache/opened/`).
       - Reject if outside allowed storage boundaries.

4. R4: Fix Android 14 Crashes & OAuth (PERM-04 & ARCH-01)
   - In `android/app/src/main/AndroidManifest.xml`:
     - Remove `shortService` from `BluetoothShareService`'s `foregroundServiceType` attribute (leaving `foregroundServiceType="connectedDevice"`).
     - Remove the non-existent `<activity android:name="com.dropbox.core.android.AuthActivity" ...>` element.
     - Relocate the intent filters for `storagesfm://dropbox-callback` and `storagesfm://opendrive-callback` into `<activity android:name=".MainActivity" ...>`.

5. R5: Deprecate Premium User Logic Across the App
   - In `lib/widgets/premium_gate.dart`: Mark `@deprecated` and update `build()` to unconditionally return `child`.
   - In `lib/screens/settings_screen.dart`: Remove `_isPremium` state variable, remove premium badge/styling, replace "Premium" section with "Support & Points", make Support/Donate tile always accessible, and update sign-in subtitle.
   - In `lib/services/donation_service.dart`: Update dialog copy so donations clearly state awarding +10,000 points (`PointsService.earnCoffee()`), removing references to manual 24h premium activation.
   - In `lib/services/entitlement_service.dart`: Mark `@deprecated` while preserving existing methods for backwards compatibility.
   - In `lib/screens/auth_screen.dart` & `lib/screens/help_screen.dart`: Remove outdated "premium features/entitlements" copy.

VERIFICATION REQUIREMENTS:
- Run `/home/sword/flutter/bin/flutter test` and ensure all tests pass (including `test/doc_converter_test.dart` and `test/real_pdf_test.dart`).
- Update any test assertions if needed (e.g. `entitlement_service_test.dart`).
- Document all modified files, test outputs, and verification methods in `/home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/worker_1/handoff.md`.
- Send completion message to parent when done.
