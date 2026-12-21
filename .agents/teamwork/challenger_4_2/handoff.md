# Handoff Report — Adversarial Verification: Permissions & Storage Paths (Tier 3)

**Agent**: `challenger_4_2` (Adversarial Verifier)  
**Date**: 2026-09-25  
**Working Directory**: `/home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/challenger_4_2`  
**Verdict**: **CONFIRM_CORRECTNESS**  

---

## 1. Observation

### 1.1 Worker Handoff and Modified Source Files
Worker `worker_4_2` submitted remediation for Tier 3 covering:
- `lib/utils/app_paths.dart` (R1: Android 13+ granular media permissions & Android 14 limited status)
- `android/app/src/main/AndroidManifest.xml` (R2: legacy external storage flag, location permissions, neverForLocation, visual user selected)
- `android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt` (R2: API <= 29 storage access checks, SecurityException guards; R3: 64KB chunked streaming SHA-256; R4: `getPrimaryStoragePath` channel method)
- `lib/services/bt_permissions.dart` (R2: Bluetooth permissions branching between API <= 30 and API >= 31)
- `lib/utils/constants.dart` (R4: dynamic storage root resolution and multi-user profile detection)
- `lib/main.dart` (R4: `_friendlyPath` and `_friendlySegment` multi-user profile regex parsing)
- `lib/widgets/file_browser.dart` (R4: folder picker dialog dynamic root and navigation boundary)
- `lib/widgets/convert_dialog.dart` (R4: convert dialog dynamic friendly path matching)
- `lib/screens/storage_analysis_screen.dart` (R4: dynamic `_effectiveRoot` for folder size calculation and `df` command)
- `lib/services/ftp_server_service.dart` and `lib/screens/lan_screen.dart` (R4: FTP server root defaulting to `AppPaths.home`)
- `test/remediation_tier3_test.dart` (16 unit tests)

### 1.2 Test Execution Results
1. **Worker Tier 3 Unit Test Suite**:
   ```bash
   /home/sword/flutter/bin/flutter test test/remediation_tier3_test.dart
   ```
   *Result*: 16/16 passed, 0 failed.

2. **Challenger Adversarial Test Suite** (`test/challenger_tier3_adversarial_test.dart`):
   ```bash
   /home/sword/flutter/bin/flutter test test/challenger_tier3_adversarial_test.dart
   ```
   *Result*: 17/17 passed, 0 failed.
   - Verified `StoragePermissions.sdkInt` across SDKs [28, 29, 30, 31, 32, 33, 34, 35].
   - Verified Android 14 partial access oracle: `PermissionStatus.limited` returns `true`, denied/permanentlyDenied/restricted return `false`.
   - Verified granular media evaluation matrix (photos, videos, audio combinations).
   - Statically and structurally verified that on API 33+, `Permission.storage` is excluded and only `photos`, `videos`, and `audio` are requested/checked.
   - Empirically verified via platform channel interception that on SDKs [28, 29, 30], `BtPermissions.requestAll()` requests `Permission.location` only.
   - Empirically verified via platform channel interception that on SDKs [31, 32, 33, 34, 35], `BtPermissions.requestAll()` requests `Permission.bluetoothScan`, `Permission.bluetoothConnect`, and `Permission.bluetoothAdvertise`.
   - Verified multi-user profile simulation for `/storage/emulated/0`, `/storage/emulated/10`, `/storage/emulated/11`, `/storage/emulated/100`, `/storage/emulated/999` across `AppPaths`, `_friendlyPath`, `_friendlySegment`, folder picker dialogs, convert dialogs, storage analysis screen, and FTP server.
   - Verified strict zero `/storage/emulated/0` invariant in `lib/` (0 in production code outside the single fallback in `constants.dart:83`).
   - Verified memory safety in `MainActivity.kt` (0 executable `file.readBytes()`, 64KB buffer streaming, comprehensive exception and error catching).
   - Verified `AndroidManifest.xml` attributes.

3. **Combined Tier 3 Test Suite**:
   ```bash
   /home/sword/flutter/bin/flutter test test/remediation_tier3_test.dart test/challenger_tier3_adversarial_test.dart
   ```
   *Result*: 33/33 passed, 0 failed.

4. **Full Project Flutter Test Suite**:
   ```bash
   /home/sword/flutter/bin/flutter test
   ```
   *Result*: 473 passed, 1 skipped, 0 failed.

5. **Gradle Debug Dry-Run Build**:
   ```bash
   JAVA_HOME=/usr/lib/jvm/java-17-openjdk ./android/gradlew -p android assembleDebug --dry-run
   ```
   *Result*: `BUILD SUCCESSFUL in 13s` (4 actionable tasks up-to-date).

---

## 2. Logic Chain

1. **StoragePermissions Across SDK Levels (R1)**:
   - *Observation*: `lib/utils/app_paths.dart:75-99` branches on `apiLevel >= 33`. For `apiLevel >= 33`, it requests `[Permission.photos, Permission.videos, Permission.audio]` and returns `_isAllowed(photos) || _isAllowed(videos) || audio.isGranted`. For `apiLevel < 33`, it requests `Permission.storage.request()`.
   - *Observation*: `_isAllowed(PermissionStatus status)` returns `status.isGranted || status.isLimited`.
   - *Logic*: On Android 13+ (API 33+), broad `READ_EXTERNAL_STORAGE` is obsolete and automatically rejected by Android OS. Requesting granular permissions (`photos`, `videos`, `audio`) aligns with Android 13+ platform requirements. Handling `PermissionStatus.limited` ensures Android 14+ (API 34+) partial access granted under `READ_MEDIA_VISUAL_USER_SELECTED` is recognized as accessible, preventing user lockout.

2. **Bluetooth Permissions (R2)**:
   - *Observation*: In `lib/services/bt_permissions.dart`, `requestAll()`, `ensurePermissions()`, and `areGranted()` branch on `sdk >= 31`.
   - *Observation*: Platform channel test interception on `flutter.baseflow.com/permissions/methods` confirmed:
     - At SDKs 28, 29, 30: invokes `requestPermissions` with `[3]` (`Permission.location`). No calls to Bluetooth runtime permissions are issued.
     - At SDKs 31, 32, 33, 34, 35: invokes `requestPermissions` with `[28]` (`bluetoothScan`), `[29]` (`bluetoothConnect`), and `[30]` (`bluetoothAdvertise`). No calls to location permissions are issued.
   - *Logic*: Android 12 (API 31) separated Bluetooth scanning from location tracking. Requesting Bluetooth runtime permissions on Android 11 and lower is invalid and rejected by the OS, while omitting location permission on Android 11 and lower prevents Bluetooth device discovery. Branching at API 31 satisfies both legacy and modern Android specifications.

3. **Dynamic Storage Paths and Multi-User Profiles (R4)**:
   - *Observation*: In `lib/utils/constants.dart`, `AppPaths.init()` attempts resolution via native `getPrimaryStoragePath()` (`Environment.getExternalStorageDirectory().absolutePath`), `getStorageVolumes()`, and regex extraction from `getExternalStorageDirectory()`.
   - *Observation*: `_friendlyPath` uses `RegExp(r'^/storage/emulated/\d+')` to extract the effective root, mapping paths such as `/storage/emulated/10/Download` or `/storage/emulated/100/DCIM` to `Phone / Downloads` and `Phone / Camera`.
   - *Observation*: `_friendlySegment` hides numeric directory names (`RegExp(r'^\d+$')`), preventing work profile IDs (e.g. `10`, `11`, `100`) from cluttering breadcrumbs.
   - *Observation*: `_FolderPickerDialog` checks `RegExp(r'^/storage/emulated(/\d+)?$')` preventing users from escaping their assigned profile sandbox into system storage roots.
   - *Observation*: `ConvertDialog._friendlyResultPath` matches `RegExp(r'^/storage/emulated/\d+/')` to format output paths cleanly for all users.
   - *Observation*: `StorageAnalysisScreen` and `FtpServerService` bind their root paths to `AppPaths.home` rather than hardcoding `/storage/emulated/0`.
   - *Observation*: AST grep across all `.dart` files in `lib/` revealed zero hardcoded `/storage/emulated/0` occurrences outside the fallback return at `constants.dart:83`.
   - *Logic*: Android enterprise work profiles and secondary users operate within `/storage/emulated/<userId>`. By resolving `home` dynamically and regex-matching numeric user IDs, all UI and background services support multi-user and work profile environments without crashing or displaying erroneous paths.

4. **Memory Safety (R3)**:
   - *Observation*: In `MainActivity.kt`, `computeFileSha256` reads files using a 64KB buffer via `java.io.FileInputStream(file).use` and catches `OutOfMemoryError`, `java.io.IOException`, `SecurityException`, and `Throwable`.
   - *Observation*: Zero executable calls to `readBytes()` exist in Kotlin source code.
   - *Logic*: Streaming large files in 64KB increments consumes O(1) JVM heap memory, preventing OutOfMemory errors and process termination.

---

## 3. Caveats

1. **Desktop Test Runner Platform Guards**:
   - `StoragePermissions.ensurePermissions()`, `StoragePermissions.isGranted()`, and `BtPermissions.ensurePermissions()` contain `if (!Platform.isAndroid) return true;`. This is standard practice in Flutter to prevent desktop platforms (Linux, macOS, Windows) from crashing on mobile-only platform channel invocations. Because `Platform.isAndroid` is false on the Linux unit test runner, unit tests verify these functions through static AST verification and behavioral oracle matrices, while `BtPermissions.requestAll()` is executed directly against the platform channel.
2. **Fallback in `constants.dart`**:
   - `lib/utils/constants.dart:83` retains `return '/storage/emulated/0';` as an ultimate synchronous fallback inside `_detectAndroidHomeSync()` if `/storage/emulated` cannot be inspected. This fallback is safe because it is only reached if all native channel and directory listing queries fail.

---

## 4. Conclusion

**Verdict: CONFIRM_CORRECTNESS**

Worker `worker_4_2`'s implementations for R1 (PERM-01: Granular Media Permissions), R2 (PERM-02 & PERM-03: Legacy Storage & Bluetooth), R3 (STOR-03: Memory Safety / OOM Prevention), and R4 (STOR-04: Dynamic Storage Paths) have been rigorously challenged, stress-tested, and empirically verified. All 33 Tier 3 tests and all 473 full project tests pass with zero failures. Gradle debug build dry-run completes cleanly.

---

## 5. Verification Method

To independently reproduce and verify this assessment:

1. **Run Dedicated Challenger Adversarial Test Suite**:
   ```bash
   /home/sword/flutter/bin/flutter test test/challenger_tier3_adversarial_test.dart
   ```
   *Expected*: 17 passed, 0 failed.

2. **Run Worker Unit Test Suite**:
   ```bash
   /home/sword/flutter/bin/flutter test test/remediation_tier3_test.dart
   ```
   *Expected*: 16 passed, 0 failed.

3. **Run Entire Project Test Suite**:
   ```bash
   /home/sword/flutter/bin/flutter test
   ```
   *Expected*: 473+ passed, 0 failed.

4. **Verify Gradle Debug Build**:
   ```bash
   JAVA_HOME=/usr/lib/jvm/java-17-openjdk ./android/gradlew -p android assembleDebug --dry-run
   ```
   *Expected*: `BUILD SUCCESSFUL`.

5. **Static Invalidation Conditions**:
   - Search for hardcoded paths: `grep -rn '/storage/emulated/0' lib/`. Invalidate if any occurrence exists outside `constants.dart:83`.
   - Search for memory-unsafe file reading: `grep -rn 'readBytes()' android/app/src/main/kotlin/`. Invalidate if any non-comment invocation exists.
   - Inspect `AndroidManifest.xml`. Invalidate if `android:requestLegacyExternalStorage="true"` is missing from `<application>`.
