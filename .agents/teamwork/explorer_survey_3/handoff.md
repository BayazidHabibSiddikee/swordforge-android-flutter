# Handoff Report — Explorer 3 (Security & Storage Explorer)

## 1. Observation

1. **Path Traversal in `MainActivity.kt:288-290`**:
   ```kotlin
   val fileName = getFileName(uri) ?: "opened_file"
   val cacheFile = File(cacheDir, "opened/$fileName")
   cacheFile.parentFile?.mkdirs()
   inputStream.use { input ->
       cacheFile.outputStream().use { output -> input.copyTo(output) }
   }
   ```
   `getFileName(uri)` queries `OpenableColumns.DISPLAY_NAME`. No basename sanitization or path canonicalization is performed prior to `cacheFile.parentFile?.mkdirs()`.

2. **Path Traversal in Bluetooth Transfer Reception**:
   `MainActivity.kt:945-950` and `BluetoothShareService.kt:180-189`:
   ```kotlin
   val filename = metaJson.getString("filename")
   ...
   val downloadFolder = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "SwordFM")
   if (!downloadFolder.exists()) {
       downloadFolder.mkdirs()
   }
   var outputFile = File(downloadFolder, filename)
   ```
   Directly instantiates `File(downloadFolder, filename)` with raw untrusted remote JSON filename.

3. **Arbitrary Private File Disclosure via Browsable Deep Link**:
   `AndroidManifest.xml:180-188`:
   ```xml
   <intent-filter android:autoVerify="false">
       <action android:name="android.intent.action.VIEW" />
       <category android:name="android.intent.category.DEFAULT" />
       <category android:name="android.intent.category.BROWSABLE" />
       <data android:scheme="swordfm" />
   </intent-filter>
   ```
   `MainActivity.kt:271-282` forwards `path` directly to Flutter:
   ```kotlin
   val path = uri.getQueryParameter("path") ?: return
   ...
   fileIntentsChannel?.invokeMethod("onFileOpened", mapOf("path" to path, ...))
   ```
   `lib/main.dart:293-296`:
   ```dart
   if (path.contains('..') || path.contains(String.fromCharCode(0))) return;
   if (!file.existsSync()) return;
   ```
   No root containment check exists. Any path outside shared storage (e.g. `/data/user/0/com.swordfm.swordfm/shared_prefs/FlutterSharedPreferences.xml`) opens directly in `TextReaderScreen`.

4. **Android 13+ Granular Permissions Breakdown**:
   `lib/utils/app_paths.dart:46-48`:
   ```dart
   final mediaStatus = await Permission.mediaLibrary.request();
   final storageStatus = await Permission.storage.request();
   final photosStatus = await Permission.photos.request();
   ```
   Omits `Permission.videos` and `Permission.audio`.
   `lib/utils/app_paths.dart:96-103`:
   ```dart
   static Future<bool> isGranted() async {
     if (!Platform.isAndroid) return true;
     final manage = await Permission.manageExternalStorage.status;
     if (manage.isGranted) return true;
     final media = await Permission.mediaLibrary.status;
     final storage = await Permission.storage.status;
     return media.isGranted || storage.isGranted;
   }
   ```
   On API 33+, `Permission.storage.status` is never granted; `Permission.photos`, `videos`, and `audio` are not checked in `isGranted()`.

5. **Android 10 Scoped Storage & False Permission Grant**:
   `AndroidManifest.xml:83-86`: `<application>` tag lacks `android:requestLegacyExternalStorage="true"`.
   `MainActivity.kt:732-740`:
   ```kotlin
   private fun allFilesAccessGranted(): Boolean {
       return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
           Environment.isExternalStorageManager()
       } else {
           true
       }
   }
   ```
   Returns `true` unconditionally on API <= 29 without verifying runtime permission.

6. **Bluetooth Broken on Android <= 11**:
   `lib/services/bt_permissions.dart:21-26`:
   Calls `bluetoothScan`, `bluetoothConnect`, `bluetoothAdvertise` without checking SDK version; lacks `Permission.location` request for API <= 30.

7. **Missing Dropbox AuthActivity Class**:
   `AndroidManifest.xml:230`: declares `com.dropbox.core.android.AuthActivity`.
   Search for `AuthActivity` across workspace confirms the class does not exist. `build.gradle.kts` does not include Dropbox SDK.

8. **FileProvider Missing `<files-path>`**:
   `android/app/src/main/res/xml/file_paths.xml:4-9`: Contains only `external-path`, `external-files-path`, `external-cache-path`, and `cache-path`. Omits `files-path` and internal app data roots used by `safe_file_writer.dart:25-28`.

9. **DocConverter Return Value Discarded**:
   `lib/services/doc_converter.dart:158-160`:
   ```dart
   final outPath = _resolveOutputPath(sourcePath, '.pdf');
   await _writeOutput(outPath, bytes);
   return outPath;
   ```
   Repeated across 11 other conversion methods; `outPath` is returned rather than the actual written path from `writeBytesResilient`.

---

## 2. Logic Chain

1. From Observation 1, because `fileName` is sourced from `OpenableColumns.DISPLAY_NAME` and passed directly to `File(cacheDir, "opened/$fileName")`, a crafted filename containing `../` navigates out of `cacheDir` and writes into arbitrary app-writable paths.
2. From Observation 2, because remote incoming Bluetooth frame metadata `metaJson.getString("filename")` is passed directly to `File(downloadFolder, filename)`, a malicious peer can write files outside `downloadFolder` via relative directory traversal.
3. From Observation 3, because the `swordfm://` intent filter declares `BROWSABLE`, external browsers can invoke it. Because `main.dart` only checks `!path.contains('..')`, absolute paths to internal private files bypass the check and open in `TextReaderScreen`, leaking private app configuration.
4. From Observation 4, on Android 13+, `READ_EXTERNAL_STORAGE` is ignored by the OS. Since `StoragePermissions.isGranted()` only checks `manageExternalStorage` and `storage.status`, any user who denies `MANAGE_EXTERNAL_STORAGE` will be treated as having zero storage permissions, causing `RecentFilesScreen` to fail permanently.
5. From Observation 5, because `requestLegacyExternalStorage="true"` is omitted and targetSdk is 34+, Android 10 forces scoped storage sandbox. Raw file writes fail with `EACCES`. Meanwhile, `allFilesAccessGranted()` falsely returns `true` on Android 9 and 10, blinding the application to revoked permissions.
6. From Observation 6, because `BtPermissions.ensurePermissions()` requests Android 12+ permissions (`bluetoothScan`, etc.) on Android <= 11, the OS rejects them. Because it requires all three to be granted and never requests `location`, Bluetooth sharing is completely disabled on Android 9, 10, and 11.
7. From Observation 7, registering a non-existent class `com.dropbox.core.android.AuthActivity` causes Android to throw `ClassNotFoundException` upon receiving the OAuth callback intent, while `MainActivity` never receives the intent because the scheme was registered on the wrong component.
8. From Observation 8, when `DocConverter` fails to write to read-only external storage, `writeBytesResilient` writes to `getApplicationDocumentsDirectory()` (`/data/user/0/...`). When the user taps "Open With" or "Share", `MainActivity` calls `FileProvider.getUriForFile`, which throws `IllegalArgumentException` because `/data/user/0/...` is not mapped in `file_paths.xml`.
9. From Observation 9, when `writeBytesResilient` falls back to internal storage, `DocConverter` discards the fallback path and returns `outPath` (the non-existent external path), causing subsequent UI calls to report file missing.

---

## 3. Caveats

- Android build/compile commands could not be run locally because the Flutter CLI binary is not present in the default PATH on this environment. However, all source code and Android manifest files were inspected directly.
- Testing on physical Android devices across distinct OEM ROMs (Samsung OneUI, Xiaomi MIUI, etc.) was not performed; analysis is based on official Android Open Source Project (AOSP) documentation and framework behavior.
- No other caveats.

---

## 4. Conclusion

The SwordFM Android V1 codebase has significant functional and security vulnerabilities in storage handling and component exposure:
1. **Critical Vulnerabilities**: Two path traversal vulnerabilities in file ingestion (external intents and Bluetooth) and one internal file disclosure vulnerability via browsable deep links.
2. **Version-Specific Permission Regressions**: Android 10 scoped storage failure, Android 13+ granular media permission omission, and Android <= 11 Bluetooth permission blockage.
3. **Architectural & Crash Vectors**: Missing `AuthActivity` class in manifest, `FileProvider` crash on internal fallback paths, `DocConverter` returning non-existent paths, and JVM heap exhaustion in `computeFileSha256`.

All 13 specific findings with file paths, line numbers, logical proofs, and concrete fix recommendations are documented in `/home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/explorer_survey_3/survey_r3_report.md`.

---

## 5. Verification Method

1. **Verify SEC-01 & SEC-02 (Path Traversal)**:
   - Inspect `android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt:288-290` and `945-950`.
   - Invalidation condition: `File(name).name` stripping and `canonicalPath.startsWith(...)` checks are implemented.
2. **Verify SEC-03 (Browsable Deep Link)**:
   - Inspect `android/app/src/main/AndroidManifest.xml:180-188` and `lib/main.dart:295`.
   - Invalidation condition: `BROWSABLE` is removed or `path` is validated against allowed shared storage roots.
3. **Verify PERM-01 (Android 13+ Media Permissions)**:
   - Inspect `lib/utils/app_paths.dart:46-58` and `96-103`.
   - Invalidation condition: `Permission.photos`, `Permission.videos`, and `Permission.audio` are requested and checked.
4. **Verify PERM-02 (Android 10 Scoped Storage)**:
   - Inspect `android/app/src/main/AndroidManifest.xml:83-86` and `MainActivity.kt:732-740`.
   - Invalidation condition: `requestLegacyExternalStorage="true"` added and `ContextCompat.checkSelfPermission` verified for API <= 29.
5. **Verify ARCH-01 (Missing Dropbox AuthActivity)**:
   - Run grep for `class AuthActivity` in `android/app/src/main/`.
   - Invalidation condition: Activity moved into `MainActivity` intent filters or SDK added.
