# Context: Remediation Pass (R1–R5) & Final Verification

## Environment & Project
- **Project Root**: `/home/sword/Documents/android/SwordFM_Android_V1`
- **Working Directory**: `/home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/orchestrator_3`
- **Flutter SDK**: `/home/sword/flutter/bin/flutter`
- **Java SDK**: Java 17 OpenJDK (`/usr/lib/jvm/java-17-openjdk`)
- **Parent Conversation ID**: `88269abf-57b8-4ba1-8e5b-db1949aaccfb` (Sentinel)

## Scope & Requirements from ORIGINAL_REQUEST.md (Follow-up 2026-09-25T09:24:01Z)
1. **R1: Prevent Arbitrary File Writes (SEC-01 & SEC-02)**
   - In `MainActivity.kt` and `BluetoothShareService.kt`, sanitize incoming filenames from Intent URIs and Bluetooth JSON metadata.
   - Prevent directory traversal (strip path separators, handle null bytes).
   - Ensure written files are strictly confined to the intended cache or download directories using canonical path containment checks.
2. **R2: Restore Digital PDF Extraction (BUG-D03)**
   - In `DocConverter.dart`, revert unconditional OCR text extraction.
   - App must attempt pure-Dart digital text extraction first (`_extractPdfTextSync`, `_extractPdfMarkdownSync`).
   - Fall back to `pdfx`/Tesseract OCR path only if digital extraction fails (null or empty).
3. **R3: Secure Deep Link File Disclosure (SEC-03)**
   - In `main.dart`, update `swordfm://` deep link handler.
   - Block `..`, resolve symbolic links safely, and explicitly verify resolved file paths reside within safe user-facing shared storage directories.
   - Reject any attempt to open internal app sandbox files (`/data/user/0/...`, `/data/data/...`, `shared_prefs`, `databases`, `no_backup`).
4. **R4: Fix Android 14 Crashes & OAuth (PERM-04 & ARCH-01)**
   - Remove `shortService` foreground service type from `BluetoothShareService` in `AndroidManifest.xml` (prevents Android 14 force-kill after 3 minutes).
   - Remove missing `com.dropbox.core.android.AuthActivity` declaration from `AndroidManifest.xml`.
   - Move Dropbox/OpenDrive OAuth intent filters into `.MainActivity` to route auth callbacks cleanly.
5. **R5: Deprecate Premium User Logic**
   - Remove explicit logic checking for a "premium user" subscription status across the app.
   - Replace feature gating with the existing points deduction system.
   - Make `PremiumGate` transparent and deprecate legacy `isPremium` properties.

## Current State Summary
- Requirements R1–R5 were implemented by `worker_1`.
- Worker 1 handoff documented 423/423 tests passing and successful Gradle dry-run.
- Orchestrator 2 halted due to a 429 rate limit during multi-agent dispatch. Quota has reset.
- Orchestrator 3 must conduct independent reviews, adversarial challenge tests, and a forensic integrity audit, evaluate gate criteria, and deliver the final verified project state.
