# Context & Technical Specifications

## Target Repositories & Tech Stack
- **Root**: `/home/sword/Documents/android/SwordFM_Android_V1`
- **Stack**: Flutter 3.x / Dart SDK, Android Kotlin (compileSdk 37, targetSdk 34)
- **Primary Source Files**:
  - `android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt` (Intent handling, Bluetooth RFCOMM, deep link bridge)
  - `android/app/src/main/kotlin/com/swordfm/swordfm/BluetoothShareService.kt` (Background Bluetooth RFCOMM file reception)
  - `android/app/src/main/AndroidManifest.xml` (Foreground service type, Activity declarations & intent filters)
  - `lib/services/doc_converter.dart` (Document conversion, pure Dart PDF parsing vs OCR fallback)
  - `lib/main.dart` (Deep link handler, intent handling)
  - Premium logic across `lib/` (e.g., `lib/widgets/premium_gate.dart`, references to `isPremium`, subscription status)

## Core Tasks & Acceptance Criteria
1. **R1: Prevent Arbitrary File Writes (SEC-01 & SEC-02)**
   - Sanitize filenames from Intent URIs (`MainActivity.kt`) and Bluetooth JSON metadata (`BluetoothShareService.kt`, `MainActivity.kt`).
   - Strip path traversal (`..`, path separators `/`, `\`). Enforce canonical containment: file must reside strictly inside intended cache (`cacheDir/opened`) or download directory (`downloadFolder`).
   - Acceptance: Malicious filenames like `../../secrets.xml` must result in saving as `secrets.xml` strictly inside the intended directory without traversing.

2. **R2: Restore Digital PDF Extraction (BUG-D03)**
   - In `lib/services/doc_converter.dart`, revert unconditional OCR text extraction.
   - Pure-Dart digital text extraction must be attempted first.
   - Fallback to `pdfx`/Tesseract OCR ONLY if digital extraction fails (returns null or empty).
   - Acceptance: Converting a digital text PDF extracts text without invoking the slow OCR fallback; unit tests pass without `PlatformNotSupportedException`.

3. **R3: Secure Deep Link File Disclosure (SEC-03)**
   - In `lib/main.dart`, update `swordfm://` deep link handler.
   - Block `..`, verify resolved canonical path resides within safe user-facing shared storage (e.g. `/storage/emulated/0/`, `/sdcard/`, external storage paths).
   - Explicitly reject internal app sandbox files (e.g. `/data/user/0/...`, `/data/data/...`, `shared_prefs`).
   - Acceptance: Deep links targeting internal sandbox directories are rejected.

4. **R4: Fix Android 14 Crashes & OAuth (PERM-04 & ARCH-01)**
   - In `AndroidManifest.xml`, remove `shortService` tag from `BluetoothShareService` (retain `connectedDevice`).
   - Move Dropbox intent filter (`storagesfm://dropbox-callback`) into `.MainActivity` to eliminate crash on missing `com.dropbox.core.android.AuthActivity`.
   - Acceptance: `AndroidManifest.xml` valid, compiles cleanly without `shortService` and without `AuthActivity`.

5. **R5: Deprecate Premium User Logic**
   - Eliminate explicit checks for "premium user" subscription status across the app.
   - Feature access must rely purely on points deduction.
   - Acceptance: No `isPremium` boolean checks gate feature access.
