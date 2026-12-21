## 2026-09-25T18:49:12Z

DO NOT CHEAT. All implementations must be genuine. DO NOT hardcode test results, create dummy/facade implementations, or circumvent the intended task. A teamwork_preview_auditor will independently verify your work. Integrity violations WILL be detected and your work WILL be rejected.

You are worker_4_2 (Replacement Worker).
Your working directory is: /home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/worker_4_2
Project root is: /home/sword/Documents/android/SwordFM_Android_V1
Authoritative request is at: /home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/ORIGINAL_REQUEST.md (specifically the latest request under ## Follow-up — 2026-09-25T15:18:52Z).
Project scope is at: /home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/PROJECT.md

Read the detailed exploration reports from our 3 Explorers before starting:
- Explorer 1 (Dart permissions R1 and dynamic paths R4): /home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/explorer_4_1/handoff.md
- Explorer 2 (Manifest, allFilesAccessGranted, and BT permissions R2): /home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/explorer_4_2/handoff.md
- Explorer 3 (Kotlin SHA-256 buffer streaming R3 and path fixes R4, patch at explorer_4_3/proposed_kotlin_fixes.patch): /home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/explorer_4_3/handoff.md

Your task is to implement and verify all 4 requirements:

1. R1. Android 13+ Granular Media Permissions (PERM-01) in Dart:
   - In `lib/utils/app_paths.dart` (the `StoragePermissions` class):
     - Dynamically check Android SDK int using `DeviceInfoPlugin().androidInfo` (or `_sdkInt()`).
     - On Android 13+ (API level >= 33), request `[Permission.photos, Permission.videos, Permission.audio]`. Drop obsolete `Permission.storage` on API 33+.
     - On Android 14+ (API 34+), handle `PermissionStatus.limited` properly (e.g. `status.isGranted || status.isLimited`).
     - Update `StoragePermissions.isGranted()` to evaluate granular permissions on API 33+ and `Permission.storage` on API <= 32.
     - Ensure fallback mechanisms, settings intents, and rationales work cleanly.

2. R2. Legacy Scoped Storage & Bluetooth (PERM-02 & PERM-03):
   - In `android/app/src/main/AndroidManifest.xml`:
     - Add `android:requestLegacyExternalStorage="true"` to `<application>` tag.
     - Update `WRITE_EXTERNAL_STORAGE` `maxSdkVersion="29"` so Android 10 (API 29) grants write permission under legacy storage.
     - Add `<uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION" />` alongside `ACCESS_FINE_LOCATION`.
     - Add `android:usesPermissionFlags="neverForLocation"` to `BLUETOOTH_SCAN`.
   - In `android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt`:
     - In `allFilesAccessGranted()`: When `Build.VERSION.SDK_INT < Build.VERSION_CODES.R` (API <= 29), check `ContextCompat.checkSelfPermission` for `Manifest.permission.READ_EXTERNAL_STORAGE` and `WRITE_EXTERNAL_STORAGE` (for API <= 29) instead of unconditionally returning `true`.
     - In `requestAllFilesAccess()`: on API <= 29, open application details settings intent (`Settings.ACTION_APPLICATION_DETAILS_SETTINGS`).
     - Guard `device.name` / `socket.remoteDevice.name` and Bluetooth calls against `SecurityException`.
   - In `lib/services/bt_permissions.dart`:
     - Check Android SDK version using `DeviceInfoPlugin().androidInfo`.
     - On API <= 30 (Android 9/10/11), check and request `Permission.location` / `Permission.locationWhenInUse` instead of Android 12+ Bluetooth runtime permissions (`bluetoothScan`, `bluetoothConnect`, `bluetoothAdvertise`).
     - On API >= 31, check and request `bluetoothScan`, `bluetoothConnect`, `bluetoothAdvertise`.

3. R3. Prevent JVM Heap Exhaustion / OOM (STOR-03):
   - In `MainActivity.kt`: refactor `computeFileSha256(path: String)`:
     - Stream file content using `FileInputStream(file).use { fis -> ... }` with a fixed 64KB buffer `ByteArray(64 * 1024)`.
     - Update `MessageDigest.getInstance("SHA-256")` chunk-by-chunk.
     - Catch `OutOfMemoryError`, `java.io.IOException`, `SecurityException`, `Exception`, and `Throwable`, returning `null` gracefully.
     - Completely eliminate `file.readBytes()`.

4. R4. Remove Hardcoded Storage Paths (STOR-04):
   - In `MainActivity.kt`:
     - Add `"getPrimaryStoragePath"` method channel handler on `com.swordfm/devices` returning `Environment.getExternalStorageDirectory().absolutePath`.
     - Fix `getStorageVolumes` in `MainActivity.kt` to guard `vol.directory` with `Build.VERSION.SDK_INT >= Build.VERSION_CODES.R` and provide fallback.
   - In `lib/utils/app_paths.dart`:
     - Ensure dynamic resolution of `AppPaths.home` / primary storage path using dynamic platform channel queries or fallback to `getExternalStorageDirectory()`.
   - In Dart code across `lib/`:
     - Replace hardcoded `/storage/emulated/0` occurrences in `lib/constants.dart`, `lib/screens/file_browser.dart`, `lib/dialogs/convert_dialog.dart`, `lib/screens/storage_analysis_screen.dart`, `lib/services/ftp_server_service.dart`, `lib/main.dart` with dynamic queries or `AppPaths.home`.
     - Handle multi-user paths (e.g. `/storage/emulated/10`) gracefully where segment matching is performed.

Verification Requirements:
- You MUST run Flutter tests: `/home/sword/flutter/bin/flutter test`
- You MUST run Android Gradle dry run: `JAVA_HOME=/usr/lib/jvm/java-17-openjdk ./android/gradlew -p android assembleDebug --dry-run`
- Create targeted unit/regression tests in `test/remediation_tier3_test.dart` verifying all 4 requirements (granular permissions, legacy storage attribute, Bluetooth location check, streaming sha256 static compliance, and dynamic storage path resolution).
- Ensure all tests pass with zero failures.

Deliverable:
Write a comprehensive handoff report to `/home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/worker_4_2/handoff.md` following the Handoff Protocol (Observation, Logic Chain, Caveats, Conclusion, Verification Method).
Maintain progress.md in your working directory.
When done, notify parent via send_message.
