# Security, Permissions & Safe File Handling Audit Report (R3)
**Target Project:** SwordFM Android V1 (`com.swordfm.swordfm`)  
**Auditor:** Explorer 3 (Security & Storage Explorer)  
**Date:** 2026-09-25  
**Audit Scope:** AndroidManifest.xml, build.gradle.kts, Kotlin native bridge (`MainActivity.kt`, `SafBridge.kt`, `BluetoothShareService.kt`, `VideoForegroundService.kt`), and Dart services/screens (`app_paths.dart`, `bt_permissions.dart`, `saf_service.dart`, `safe_file_writer.dart`, `doc_converter.dart`, `file_utils.dart`, `web_share_server.dart`, `ftp_server_service.dart`, `text_reader_screen.dart`, `video_player_screen.dart`).

---

## Executive Summary

A comprehensive, line-by-line security and storage audit was conducted across the SwordFM Android V1 codebase. While the application implements modern conveniences such as Storage Access Framework (SAF) tree browsing, AES-encrypted ZIP handling, and SHA-256 integrity checks, **critical vulnerabilities and API-level failure modes exist across Android 9 through Android 14+**.

Key findings include:
1. **Critical Path Traversal Vectors**: External file intents (`MainActivity.handleOpenIntent`) and incoming RFCOMM Bluetooth file transfers (`MainActivity.TransferThread` and `BluetoothShareService`) trust raw remote filenames without basename sanitization, allowing arbitrary file overwrites inside app storage and the filesystem.
2. **Arbitrary Private File Disclosure via Browsable Deep Link**: The `swordfm://open?path=<path>` intent filter is registered as `BROWSABLE`, while Dart validation only checks for `..`. Any webpage in a mobile browser can launch intents pointing to internal app databases and shared preferences (`/data/data/com.swordfm.swordfm/...`), displaying them in `TextReaderScreen`.
3. **Local WebView JavaScript Execution**: `TextReaderScreen` loads HTML files into a WebView with `JavaScriptMode.unrestricted` without restricting origin or setting navigation delegates.
4. **Android 13+ Media Permissions Breakdown**: `StoragePermissions.ensurePermissions()` fails to request `READ_MEDIA_VIDEO` and `READ_MEDIA_AUDIO`, and `isGranted()` checks obsolete `READ_EXTERNAL_STORAGE` (capped at API 32). On Android 13+, `isGranted()` permanently returns `false` if `MANAGE_EXTERNAL_STORAGE` is denied, breaking screens like `RecentFilesScreen`.
5. **Android 10 Scoped Storage Breakdown**: `android:requestLegacyExternalStorage="true"` is missing from `AndroidManifest.xml`, while `MainActivity.allFilesAccessGranted()` unconditionally returns `true` on Android <= 10. Direct file writes fail with `EACCES` on Android 10.
6. **Bluetooth Usability Breakdown on Android <= 11**: `BtPermissions` exclusively requests Android 12+ permissions (`BLUETOOTH_SCAN`, etc.), failing immediately on Android 9–11 where `ACCESS_FINE_LOCATION` is required.
7. **Dead Component & ClassNotFoundException Crash**: `com.dropbox.core.android.AuthActivity` is registered in `AndroidManifest.xml` for `storagesfm://dropbox-callback`, but the class does not exist anywhere in the codebase or dependencies. Furthermore, `BluetoothShareService.methodChannel` is never initialized in `MainActivity`.
8. **FileProvider Incomplete Configuration**: `file_paths.xml` omits `<files-path>` and internal app data roots, causing `IllegalArgumentException` crashes whenever `writeBytesResilient` falls back to internal storage and the user shares or opens the file.
9. **Heap Exhaustion (OOM) Denial of Service**: `MainActivity.computeFileSha256` loads entire files into memory via `file.readBytes()`, crashing on files larger than the JVM heap.

---

## Detailed Audit Findings

```
========================================================================================================================
ID    Severity  Component & Location                         Vulnerability / Flaw Summary
========================================================================================================================
SEC-01 CRITICAL MainActivity.kt:288-290                     Path Traversal in External Intent File Caching
SEC-02 CRITICAL MainActivity.kt:945-950, BTService:180-189  Path Traversal in Bluetooth RFCOMM File Ingestion
SEC-03 HIGH     AndroidManifest.xml:180-188, main.dart:295  Arbitrary Internal File Disclosure via Browsable Deep Link
SEC-04 HIGH     text_reader_screen.dart:160-165             Unrestricted JavaScript in Local HTML WebView
PERM-01 HIGH    app_paths.dart:46-58, 96-103                Android 13+ Granular Media Permissions Completely Broken
PERM-02 HIGH    AndroidManifest.xml:83-86, MainActivity:732 Android 10 Scoped Storage Regression & False Grant
PERM-03 HIGH    bt_permissions.dart:19-38                   Bluetooth Completely Broken on Android 9, 10, and 11
PERM-04 MEDIUM  AndroidManifest.xml:191-196, BTService:56   Android 14 Foreground Service Type Violation (shortService)
STOR-01 HIGH    file_paths.xml:4-9, MainActivity:663-708    FileProvider Missing <files-path> Leading to Crash on Fallback
STOR-02 HIGH    doc_converter.dart:158-160, safe_writer:13  DocConverter Ignores Resilient Output Fallback Paths
STOR-03 MEDIUM  MainActivity.kt:80-90                       Process Crash via OutOfMemoryError in computeFileSha256
STOR-04 MEDIUM  constants.dart:7-14, ftp_server:18          Hardcoded Storage Path (/storage/emulated/0) Multi-user Failure
ARCH-01 HIGH    AndroidManifest.xml:229-240                 Missing Dropbox AuthActivity Class Causes ClassNotFoundException
ARCH-02 MEDIUM  BluetoothShareService.kt:42-45              Uninitialized MethodChannel in BluetoothShareService
ARCH-03 MEDIUM  MainActivity.kt:632-645, 1140-1175          Fragile InstallReceiver Static Callback Lost on Process Death
========================================================================================================================
```

---

### Finding SEC-01: Path Traversal in External Intent File Caching
- **File & Lines:** `android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt:288-290`, `315-328`
- **Severity:** CRITICAL
- **Description:**  
  When an external application sends an `ACTION_VIEW` or `ACTION_SEND` intent with a `content://` URI, `MainActivity.handleOpenIntent` extracts the file name using `getFileName(uri)`. `getFileName` reads `OpenableColumns.DISPLAY_NAME` from the ContentProvider or takes `uri.lastPathSegment`.  
  The code directly concatenates this filename into a local cache path:
  ```kotlin
  val fileName = getFileName(uri) ?: "opened_file"
  val cacheFile = File(cacheDir, "opened/$fileName")
  cacheFile.parentFile?.mkdirs()
  inputStream.use { input ->
      cacheFile.outputStream().use { output -> input.copyTo(output) }
  }
  ```
  `fileName` is NOT sanitized. A hostile app or malicious ContentProvider can provide a `DISPLAY_NAME` containing directory traversal sequences (e.g., `../../../../data/data/com.swordfm.swordfm/shared_prefs/FlutterSharedPreferences.xml` or `../../databases/app.db`).  
  `cacheFile.parentFile?.mkdirs()` will traverse backwards from the cache directory into private app storage, and `input.copyTo(output)` will overwrite arbitrary private app files, SQLite databases, or shared preferences.
- **Proof of Failure / Vulnerability:**  
  1. A malicious third-party app creates a custom `ContentProvider`.
  2. In `query()`, the provider returns a Cursor where `OpenableColumns.DISPLAY_NAME` is set to `../../databases/app_database.db`.
  3. The malicious app fires an Intent to `MainActivity` with action `ACTION_VIEW` and grant flags.
  4. `File(cacheDir, "opened/../../databases/app_database.db")` resolves canonically to `/data/data/com.swordfm.swordfm/databases/app_database.db`.
  5. The target database file is overwritten with attacker-controlled bytes.
- **Recommendation:**  
  Sanitize the filename strictly using `File(fileName).name` and verify that the canonical path starts with the expected base directory:
  ```kotlin
  val rawName = getFileName(uri) ?: "opened_file"
  val safeName = File(rawName).name.ifBlank { "opened_file" }
  val targetDir = File(cacheDir, "opened")
  targetDir.mkdirs()
  val cacheFile = File(targetDir, safeName)
  if (!cacheFile.canonicalPath.startsWith(targetDir.canonicalPath)) {
      throw SecurityException("Path traversal attempt detected in fileName: $rawName")
  }
  ```

---

### Finding SEC-02: Path Traversal in Bluetooth RFCOMM File Ingestion
- **File & Lines:**  
  `android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt:945-958`  
  `android/app/src/main/kotlin/com/swordfm/swordfm/BluetoothShareService.kt:180-189`
- **Severity:** CRITICAL
- **Description:**  
  During RFCOMM Bluetooth file transfer reception in both `MainActivity.TransferThread` and `BluetoothShareService.TransferWorker`, metadata is received as a JSON payload:
  ```kotlin
  val filename = metaJson.getString("filename")
  ...
  val downloadFolder = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "SwordFM")
  if (!downloadFolder.exists()) {
      downloadFolder.mkdirs()
  }
  var outputFile = File(downloadFolder, filename)
  ```
  Neither component verifies that `filename` is a simple basename, nor do they canonicalize the resulting path. If a paired Bluetooth device transmits metadata containing `filename: "../../../../sdcard/evil.sh"` or `filename: "../../../Android/data/target.package/files/lib.so"`, `outputFile` will be constructed outside `SwordFM/` directory, allowing arbitrary file creation/overwrite across accessible external storage.
- **Proof of Failure / Vulnerability:**  
  1. An attacker pairs with the device via RFCOMM socket.
  2. The attacker transmits a JSON header: `{"filename": "../../DCIM/Camera/IMG_0001.jpg", "size": 100, "checksum": "..."}`.
  3. `File(downloadFolder, filename)` resolves to `/storage/emulated/0/Download/SwordFM/../../DCIM/Camera/IMG_0001.jpg` = `/storage/emulated/0/DCIM/Camera/IMG_0001.jpg`.
  4. The victim's existing camera picture is overwritten without confirmation or warning.
- **Recommendation:**  
  Strip path separators and enforce that canonical output stays within `downloadFolder`:
  ```kotlin
  val safeName = File(filename).name.ifBlank { "downloaded_file" }
  var outputFile = File(downloadFolder, safeName)
  if (!outputFile.canonicalPath.startsWith(downloadFolder.canonicalPath + File.separator)) {
      throw SecurityException("Illegal file path traversal: $filename")
  }
  ```

---

### Finding SEC-03: Arbitrary Internal File Disclosure via Browsable Deep Link
- **File & Lines:**  
  `android/app/src/main/AndroidManifest.xml:180-188`  
  `android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt:271-282`  
  `lib/main.dart:293-296`
- **Severity:** HIGH
- **Description:**  
  `AndroidManifest.xml` exposes a custom deep link with the `BROWSABLE` category:
  ```xml
  <intent-filter android:autoVerify="false">
      <action android:name="android.intent.action.VIEW" />
      <category android:name="android.intent.category.DEFAULT" />
      <category android:name="android.intent.category.BROWSABLE" />
      <data android:scheme="swordfm" />
  </intent-filter>
  ```
  In `MainActivity.kt`:
  ```kotlin
  if (uri.scheme == "swordfm" && uri.host == "open") {
      val path = uri.getQueryParameter("path") ?: return
      runOnMain {
          fileIntentsChannel?.invokeMethod("onFileOpened", mapOf(
              "path" to path,
              "mimeType" to "",
              "fileName" to File(path).name,
          ))
      }
      return
  }
  ```
  In `lib/main.dart`:
  ```dart
  void _openFileFromIntent(String path) {
    final target = FileOpenRouter.resolve(path, source: FileOpenSource.externalIntent);
    final file = File(path);
    // Gate the swordfm:// QR deep link: only open paths the app can see.
    // Reject traversal, null bytes, and roots outside the shared storage.
    if (path.contains('..') || path.contains(String.fromCharCode(0))) return;
    if (!file.existsSync()) return;
  ```
  The comment claims to "Reject roots outside the shared storage", but **no root check exists in code**! Only `contains('..')` and null bytes are checked.  
  Because `BROWSABLE` is present, any website visited in Chrome or external mobile browser can execute:
  `<a href="swordfm://open?path=/data/user/0/com.swordfm.swordfm/shared_prefs/FlutterSharedPreferences.xml">Click</a>`.  
  The path contains no `..`, exists on disk, and opens immediately in `TextReaderScreen`, allowing the user's private application configuration, tokens, or encryption keys to be displayed on screen and copied to clipboard.
- **Proof of Failure / Vulnerability:**  
  1. A victim visits `http://attacker.com` in Chrome on Android.
  2. The page triggers `window.location = "swordfm://open?path=/data/user/0/com.swordfm.swordfm/shared_prefs/FlutterSharedPreferences.xml"`.
  3. `MainActivity` forwards this path to Flutter.
  4. Flutter checks: `!path.contains('..')` -> TRUE. `file.existsSync()` -> TRUE.
  5. `FileOpenRouter.resolve` identifies `.xml` as text and opens `TextReaderScreen(filePath: path)`.
  6. The app's private preferences and credentials are rendered in the foreground.
- **Recommendation:**  
  1. Remove `BROWSABLE` if the deep link is only intended for internal QR codes, OR
  2. Enforce strict root validation in Dart and Kotlin ensuring the path resides strictly inside public shared storage (e.g. `/storage/emulated/0`):
  ```dart
  final canonical = file.resolveSymbolicLinksSync();
  final allowedPrefixes = [
    '/storage/emulated/0/',
    '/sdcard/',
  ];
  final isAllowed = allowedPrefixes.any((prefix) => canonical.startsWith(prefix));
  if (!isAllowed) return;
  ```

---

### Finding SEC-04: Unrestricted JavaScript in Local HTML WebView
- **File & Lines:** `lib/screens/text_reader_screen.dart:160-165`
- **Severity:** HIGH
- **Description:**  
  When an HTML file is opened (via file browser or external `ACTION_VIEW` intent with mime type `text/html`), `TextReaderScreen` instantiates a WebView:
  ```dart
  Widget _buildHtmlView() {
    final controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..loadFile(widget.filePath);
    return WebViewWidget(controller: controller);
  }
  ```
  `JavaScriptMode.unrestricted` is configured for a local file URL (`file://`). In Android WebView, enabling unrestricted JavaScript on local files allows malicious JavaScript to execute with file scheme privileges. Furthermore, no `NavigationDelegate` is attached to block outgoing network requests or exfiltration attempts.
- **Proof of Failure / Vulnerability:**  
  1. An attacker crafts an HTML file containing `<script>` payload.
  2. The victim downloads or receives the file and taps it in SwordFM.
  3. The WebView runs the script in `JavaScriptMode.unrestricted`.
  4. The script can make DOM queries, trigger further navigation, or leak contextual data.
- **Recommendation:**  
  Disable JavaScript execution by default (`JavaScriptMode.disabled`) when viewing untrusted local HTML documents, or sanitize the HTML using a safe rendering pipeline:
  ```dart
  final controller = WebViewController()
    ..setJavaScriptMode(JavaScriptMode.disabled)
    ..setNavigationDelegate(
      NavigationDelegate(
        onNavigationRequest: (NavigationRequest request) {
          // Block external navigation from local HTML preview
          return NavigationDecision.prevent;
        },
      ),
    )
    ..loadFile(widget.filePath);
  ```

---

### Finding PERM-01: Android 13+ Granular Media Permissions Completely Broken
- **File & Lines:** `lib/utils/app_paths.dart:46-58`, `96-103`
- **Severity:** HIGH
- **Description:**  
  On Android 13+ (API 33+), the legacy `READ_EXTERNAL_STORAGE` permission is deprecated and never granted by the OS. Instead, Android requires granular media permissions:
  - `READ_MEDIA_IMAGES`
  - `READ_MEDIA_VIDEO`
  - `READ_MEDIA_AUDIO`
  In `AndroidManifest.xml` lines 21-23, all three permissions are declared. However, in `StoragePermissions.ensurePermissions()`:
  ```dart
  final mediaStatus = await Permission.mediaLibrary.request();
  final storageStatus = await Permission.storage.request();
  final photosStatus = await Permission.photos.request();
  ```
  **Flaws:**
  1. `Permission.videos` (`READ_MEDIA_VIDEO`) is **NEVER requested**.
  2. `Permission.audio` (`READ_MEDIA_AUDIO`) is **NEVER requested**.
  3. `Permission.mediaLibrary` is for Apple Music on iOS, not Android!
  4. In `StoragePermissions.isGranted()`:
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
     `isGranted()` only checks `storage.status` (which always returns denied on API 33+ when MANAGE_EXTERNAL_STORAGE is absent) and `mediaLibrary.status`. It **never checks** `photos.status`, `videos.status`, or `audio.status`!
- **Proof of Failure across API Levels:**  
  - On **Android 13+ (API 33+)**:
    1. User installs app and declines `MANAGE_EXTERNAL_STORAGE` ("All files access").
    2. User grants photo permissions.
    3. User opens `RecentFilesScreen`.
    4. Line 49 of `recent_files_screen.dart` calls `StoragePermissions.isGranted()`.
    5. `manage.isGranted` is `false`.
    6. `storage.isGranted` is `false` (API 33 ignores `READ_EXTERNAL_STORAGE`).
    7. `media.isGranted` is `false` (mediaLibrary is iOS).
    8. `isGranted()` returns `false`!
    9. `RecentFilesScreen` sets `_permissionDenied = true` and shows "Storage permission required" error screen, permanently blocking the user from viewing recent files even though media permissions were granted!
    10. In addition, video files and audio files cannot be accessed because `READ_MEDIA_VIDEO` and `READ_MEDIA_AUDIO` were never requested.
- **Recommendation:**  
  Update `StoragePermissions` to request and check granular media permissions on API 33+:
  ```dart
  static Future<bool> ensurePermissions() async {
    ...
    if (sdkInt != null && sdkInt >= 33) {
      final statuses = await [
        Permission.photos,
        Permission.videos,
        Permission.audio,
      ].request();
      if (statuses.values.any((s) => s.isGranted)) return true;
    }
  ```
  And update `isGranted()`:
  ```dart
  static Future<bool> isGranted() async {
    if (!Platform.isAndroid) return true;
    if (await Permission.manageExternalStorage.isGranted) return true;
    final sdk = await _sdkInt();
    if (sdk != null && sdk >= 33) {
      final photos = await Permission.photos.isGranted;
      final videos = await Permission.videos.isGranted;
      final audio = await Permission.audio.isGranted;
      return photos || videos || audio;
    }
    return await Permission.storage.isGranted;
  }
  ```

---

### Finding PERM-02: Android 10 Scoped Storage Regression & False Grant
- **File & Lines:**  
  `android/app/src/main/AndroidManifest.xml:83-86`  
  `android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt:732-740`
- **Severity:** HIGH
- **Description:**  
  1. In `AndroidManifest.xml`, the `<application>` tag does NOT declare `android:requestLegacyExternalStorage="true"`.
  2. In `MainActivity.kt`:
     ```kotlin
     private fun allFilesAccessGranted(): Boolean {
         return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
             Environment.isExternalStorageManager()
         } else {
             // Pre-Android 11 the legacy permission flows through the normal
             // runtime permission; treat app as granted once we're passed here.
             true
         }
     }
     ```
  On Android 10 (API 29), Scoped Storage is enforced unless `android:requestLegacyExternalStorage="true"` is declared. Because this attribute is missing, any direct `java.io.File` or Dart `dart:io File` access to shared external storage (`/storage/emulated/0/...`) throws `EACCES (Permission denied)` even if the user granted runtime storage permissions.  
  Furthermore, on both Android 9 (API 28) and Android 10 (API 29), `allFilesAccessGranted()` unconditionally returns `true` without checking `ContextCompat.checkSelfPermission(this, Manifest.permission.READ_EXTERNAL_STORAGE)`. If a user revokes storage permission in Android settings, the app falsely reports full access granted.
- **Proof of Failure across API Levels:**  
  - On **Android 10 (API 29)**:
    1. User grants runtime storage permission.
    2. App tries to read or create a file in `/storage/emulated/0/Download/SwordFM`.
    3. Because `requestLegacyExternalStorage` is missing, the OS enforces scoped storage sandbox.
    4. Direct file access throws `java.io.FileNotFoundException: open failed: EACCES (Permission denied)`.
  - On **Android 9 (API 28)**:
    1. User opens Settings -> Apps -> SwordFM -> Permissions -> Revokes Storage.
    2. User re-opens SwordFM.
    3. `main.dart` calls `allFilesAccessGranted()`.
    4. Kotlin returns `true` unconditionally (line 738).
    5. App displays full storage UI without prompting for permission.
    6. Directory browsing throws uncaught `FileSystemException` and displays empty folders.
- **Recommendation:**  
  1. Add `android:requestLegacyExternalStorage="true"` to `<application>` in `AndroidManifest.xml`.
  2. Implement proper runtime permission checking in `allFilesAccessGranted()`:
     ```kotlin
     private fun allFilesAccessGranted(): Boolean {
         return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
             Environment.isExternalStorageManager()
         } else {
             androidx.core.content.ContextCompat.checkSelfPermission(
                 this, android.Manifest.permission.READ_EXTERNAL_STORAGE
             ) == android.content.pm.PackageManager.PERMISSION_GRANTED
         }
     }
     ```

---

### Finding PERM-03: Bluetooth Completely Broken on Android 9, 10, and 11
- **File & Lines:** `lib/services/bt_permissions.dart:18-38`, `lib/screens/bluetooth_screen.dart:90-108`
- **Severity:** HIGH
- **Description:**  
  `BtPermissions.ensurePermissions()` is implemented as follows:
  ```dart
  static Future<bool> ensurePermissions() async {
    try {
      final scanStatus = await Permission.bluetoothScan.request();
      final connectStatus = await Permission.bluetoothConnect.request();
      final advertiseStatus = await Permission.bluetoothAdvertise.request();
      return scanStatus.isGranted &&
          connectStatus.isGranted &&
          advertiseStatus.isGranted;
    } catch (_) {
      return false;
    }
  }
  ```
  The permissions `BLUETOOTH_SCAN`, `BLUETOOTH_CONNECT`, and `BLUETOOTH_ADVERTISE` were introduced in **Android 12 (API 31)**. They do NOT exist on Android 9 (API 28), Android 10 (API 29), or Android 11 (API 30).  
  On Android <= 11, Bluetooth device discovery requires `ACCESS_FINE_LOCATION` or `ACCESS_COARSE_LOCATION` at runtime, while `BLUETOOTH` and `BLUETOOTH_ADMIN` are normal install-time permissions.  
  When `Permission.bluetoothScan.request()` is executed on Android <= 11, `permission_handler` returns `PermissionStatus.denied` or `permanentlyDenied` because those permissions cannot be granted on API <= 30. Because `ensurePermissions()` checks `scanStatus.isGranted && connectStatus.isGranted && advertiseStatus.isGranted`, it ALWAYS evaluates to `false`.
- **Proof of Failure across API Levels:**  
  - On **Android 9, 10, 11 (API 28, 29, 30)**:
    1. User launches Bluetooth Screen (`BluetoothScreen`).
    2. `_initBluetooth()` calls `BtPermissions.ensurePermissions()`.
    3. `ensurePermissions()` returns `false`.
    4. Line 104 sets `_statusMessage = 'Bluetooth permissions were denied.'`
    5. Action buttons (lines 352, 393: `_permissionsReady && ...`) are permanently disabled.
    6. Bluetooth file sharing is 100% unusable on all devices running Android 11 and earlier.
- **Recommendation:**  
  Check SDK version before requesting Bluetooth permissions. For API <= 30, request `Permission.location`:
  ```dart
  static Future<bool> ensurePermissions() async {
    if (!Platform.isAndroid) return true;
    final info = await DeviceInfoPlugin().androidInfo;
    if (info.version.sdkInt >= 31) {
      final scan = await Permission.bluetoothScan.request();
      final connect = await Permission.bluetoothConnect.request();
      final advertise = await Permission.bluetoothAdvertise.request();
      return scan.isGranted && connect.isGranted && advertise.isGranted;
    } else {
      final location = await Permission.locationWhenInUse.request();
      return location.isGranted;
    }
  }
  ```

---

### Finding PERM-04: Android 14 Foreground Service Type Violation (shortService)
- **File & Lines:**  
  `android/app/src/main/AndroidManifest.xml:191-196`  
  `android/app/src/main/kotlin/com/swordfm/swordfm/BluetoothShareService.kt:56`
- **Severity:** MEDIUM
- **Description:**  
  `AndroidManifest.xml` configures `BluetoothShareService` with:
  ```xml
  <service
      android:name=".BluetoothShareService"
      android:enabled="true"
      android:exported="false"
      android:foregroundServiceType="connectedDevice|shortService" />
  ```
  On Android 14+ (API 34+):
  1. `shortService` foreground service type has a strict system timeout of **3 minutes (180 seconds)**. It cannot be combined with long-running server tasks. If `BluetoothShareService` runs longer than 3 minutes, the Android 14 OS invokes `Service.onTimeout` and terminates the service.
  2. In `BluetoothShareService.kt` line 56:
     `startForeground(NOTIFICATION_ID, buildNotification())`  
     On Android 14+, calling `startForeground(id, notification)` without specifying `foregroundServiceType` flags when multiple types are declared can throw `InvalidForegroundServiceTypeException`.
- **Proof of Failure / Vulnerability:**  
  On an Android 14 device, if the Bluetooth listening service remains active waiting for incoming transfers or receiving a large file exceeding 3 minutes:
  1. System triggers 3-minute `shortService` timeout.
  2. Service is killed by `ActivityManager`.
  3. Transfer fails with `Connection lost: Socket closed`.
- **Recommendation:**  
  Remove `shortService` from `android:foregroundServiceType` in `AndroidManifest.xml` (keep only `connectedDevice`), and pass the type explicitly in `startForeground`:
  ```xml
  android:foregroundServiceType="connectedDevice"
  ```
  ```kotlin
  if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
      startForeground(
          NOTIFICATION_ID,
          buildNotification(),
          ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE
      )
  } else {
      startForeground(NOTIFICATION_ID, buildNotification())
  }
  ```

---

### Finding STOR-01: FileProvider Missing `<files-path>` Leading to Crash on Fallback
- **File & Lines:**  
  `android/app/src/main/res/xml/file_paths.xml:4-9`  
  `android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt:663-708`  
  `lib/utils/safe_file_writer.dart:25-28`
- **Severity:** HIGH
- **Description:**  
  `file_paths.xml` defines the following roots:
  ```xml
  <paths>
      <external-path name="external_storage" path="." />
      <external-files-path name="app_files" path="." />
      <external-cache-path name="app_cache" path="." />
      <cache-path name="cache" path="." />
  </paths>
  ```
  Notice: `<files-path name="files" path="." />` (for `context.filesDir`) is NOT configured!  
  In `lib/utils/safe_file_writer.dart`:
  ```dart
  Future<String> writeBytesResilient(String path, List<int> bytes) async {
    ...
    catch (e) {
      final docs = await getApplicationDocumentsDirectory();
      final fallbackPath = p.join(docs.path, p.basename(path));
      await File(fallbackPath).writeAsBytes(bytes, flush: true);
      return fallbackPath;
    }
  }
  ```
  On Android, `getApplicationDocumentsDirectory()` resolves to `/data/user/0/com.swordfm.swordfm/app_flutter`.  
  When a file write falls back to internal storage and the user subsequently selects "Open with..." or "Share" on this converted document:
  `MainActivity.kt` executes:
  `FileProvider.getUriForFile(this, "$packageName.fileprovider", file)`
  Because `/data/user/0/...` is not in `file_paths.xml`, `FileProvider` throws:
  `java.lang.IllegalArgumentException: Failed to find configured root that contains /data/user/0/com.swordfm.swordfm/app_flutter/...`  
  This is a fatal unhandled exception that crashes the application process immediately.
- **Proof of Failure / Vulnerability:**  
  1. On Android 11+, user declines `MANAGE_EXTERNAL_STORAGE`.
  2. User converts a document using `DocConverter`.
  3. External storage is read-only, so `writeBytesResilient` writes the output to `/data/user/0/com.swordfm.swordfm/app_flutter/document.pdf`.
  4. User taps "Open with" -> `openFileWithChooser` is invoked.
  5. `FileProvider.getUriForFile` fails with `IllegalArgumentException`.
  6. App crashes.
- **Recommendation:**  
  Add `<files-path name="internal_files" path="." />` and `<files-path name="app_flutter" path="../app_flutter" />` (or `<root-path>` if necessary) to `file_paths.xml`:
  ```xml
  <paths>
      <files-path name="internal_files" path="." />
      <files-path name="app_flutter" path="../app_flutter" />
      <external-path name="external_storage" path="." />
      <external-files-path name="app_files" path="." />
      <external-cache-path name="app_cache" path="." />
      <cache-path name="cache" path="." />
  </paths>
  ```

---

### Finding STOR-02: DocConverter Ignores Resilient Output Fallback Paths
- **File & Lines:** `lib/services/doc_converter.dart:158-160`, `181-183`, `205-207`, `231-233`, `490-492`, `715-717`, `987-989`, `1003-1005`, `1024-1026`, `1357-1359`, `1800-1802`
- **Severity:** HIGH
- **Description:**  
  `safe_file_writer.dart` defines:
  ```dart
  /// Returns the path the file was ACTUALLY written to, so callers can show
  /// the real location instead of a path that silently doesn't exist.
  Future<String> writeBytesResilient(String path, List<int> bytes) async
  ```
  `DocConverter` wraps this in `_writeOutput`:
  ```dart
  static Future<String> _writeOutput(String path, List<int> bytes) async {
    return await writeBytesResilient(path, bytes);
  }
  ```
  However, in **every single conversion method** in `DocConverter` (e.g. `toPdf`, `toDocx`, `toText`, `toMarkdown`, etc.), the return value of `_writeOutput` is completely discarded:
  ```dart
  final outPath = _resolveOutputPath(sourcePath, '.pdf');
  await _writeOutput(outPath, bytes);
  return outPath; // <--- BUG: returns outPath, NOT the result of _writeOutput!
  ```
  When the target directory is read-only (such as external shared storage on Android 11+ without `MANAGE_EXTERNAL_STORAGE`), `writeBytesResilient` falls back to `app_flutter/document.pdf`. But `DocConverter` returns `outPath` (e.g. `/storage/emulated/0/Download/SwordFM/document.pdf`).  
  The caller and UI receive `outPath`, which **does not exist**. When the UI tries to open or display the converted file, it immediately fails with "File not found"!
- **Proof of Failure / Vulnerability:**  
  1. User triggers conversion of `test.docx` to PDF when `outPath` is not writable.
  2. `writeBytesResilient` catches exception and writes to `/data/user/0/.../test.pdf`.
  3. `DocConverter.toPdf` returns `/storage/emulated/0/Download/SwordFM/test.pdf`.
  4. UI calls `File(outPath).existsSync()`, which returns `false`.
  5. UI displays error: "Conversion produced no output" or "File not found".
- **Recommendation:**  
  Update all conversion methods to return the result of `_writeOutput`:
  ```dart
  final resolvedPath = _resolveOutputPath(sourcePath, '.pdf');
  final actualPath = await _writeOutput(resolvedPath, bytes);
  return actualPath;
  ```

---

### Finding STOR-03: Process Crash via OutOfMemoryError in computeFileSha256
- **File & Lines:** `android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt:80-90`
- **Severity:** MEDIUM
- **Description:**  
  `MainActivity.computeFileSha256` reads files into memory using `file.readBytes()`:
  ```kotlin
  fun computeFileSha256(path: String): String? {
      return try {
          val file = java.io.File(path)
          if (!file.exists()) return null
          val bytes = file.readBytes()
          val digest = MessageDigest.getInstance("SHA-256")
          digest.update(bytes)
          digest.digest().joinToString("") { "%02x".format(it) }
      } catch (e: Exception) {
          null
      }
  }
  ```
  `catch (e: Exception)` does NOT catch `java.lang.OutOfMemoryError` (which extends `java.lang.Error`). If a user computes checksum for a large video or archive (e.g., 500MB - 2GB), `file.readBytes()` attempts to allocate a contiguous byte array exceeding Android's JVM heap limit (typically 192MB - 512MB), causing an immediate crash of the application.
- **Proof of Failure / Vulnerability:**  
  1. A 600MB video file exists on storage.
  2. MethodChannel calls `computeSha256` with the video path.
  3. `file.readBytes()` throws `java.lang.OutOfMemoryError: Failed to allocate a 629145616 byte allocation with 4194304 free bytes`.
  4. App crashes immediately.
- **Recommendation:**  
  Stream the file using an `InputStream` and a 64KB buffer, identical to `TransferThread.sendFileNow`:
  ```kotlin
  fun computeFileSha256(path: String): String? {
      return try {
          val file = java.io.File(path)
          if (!file.exists()) return null
          val digest = MessageDigest.getInstance("SHA-256")
          val buffer = ByteArray(65536)
          FileInputStream(file).use { fis ->
              var n: Int
              while (fis.read(buffer).also { n = it } != -1) {
                  digest.update(buffer, 0, n)
              }
          }
          digest.digest().joinToString("") { "%02x".format(it) }
      } catch (t: Throwable) {
          null
      }
  }
  ```

---

### Finding STOR-04: Hardcoded Storage Path (`/storage/emulated/0`) Multi-user Failure
- **File & Lines:**  
  `lib/utils/constants.dart:7-14`  
  `lib/services/ftp_server_service.dart:18`
- **Severity:** MEDIUM
- **Description:**  
  `AppPaths.home` and `FtpServerService.shareRoot` hardcode the literal string `'/storage/emulated/0'`:
  ```dart
  static String get home {
    if (Platform.isAndroid) {
      final dir = Directory('/storage/emulated/0');
      if (dir.existsSync()) return dir.path;
      return '/storage/emulated/0';
    }
    return Platform.environment['HOME'] ?? '/home/user';
  }
  ```
  On Android devices with:
  1. Secondary user accounts or guest mode: Primary storage is `/storage/emulated/10/` or `/storage/emulated/1/`.
  2. Work profile (Knox / Android Enterprise): Path is segregated under work user ID.
  3. Devices where primary external storage is mounted at `/sdcard` or a different volume.  
  Hardcoded `/storage/emulated/0` causes the file browser and FTP server to attempt accessing a non-existent or permission-denied directory belonging to user 0.
- **Proof of Failure / Vulnerability:**  
  On a device with a Work Profile (User 10):
  1. SwordFM is installed in Work Profile.
  2. `AppPaths.home` returns `/storage/emulated/0`.
  3. Work profile security prevents user 10 from accessing user 0 storage.
  4. App launches into an empty screen with permission denied errors.
- **Recommendation:**  
  Query the actual primary storage volume path dynamically via `getStorageVolumes()` (which uses `StorageManager.storageVolumes` or `Environment.getExternalStorageDirectory().absolutePath`).

---

### Finding ARCH-01: Missing Dropbox AuthActivity Class Causes ClassNotFoundException
- **File & Lines:** `android/app/src/main/AndroidManifest.xml:228-240`
- **Severity:** HIGH
- **Description:**  
  `AndroidManifest.xml` declares:
  ```xml
  <!-- Dropbox OAuth callback -->
  <activity
      android:name="com.dropbox.core.android.AuthActivity"
      android:configChanges="orientation|keyboard"
      android:launchMode="singleTask"
      android:exported="true">
      <intent-filter>
          <action android:name="android.intent.action.VIEW" />
          <category android:name="android.intent.category.DEFAULT" />
          <category android:name="android.intent.category.BROWSABLE" />
          <data android:scheme="storagesfm" android:host="dropbox-callback" />
      </intent-filter>
  </activity>
  ```
  However, `com.dropbox.core:dropbox-core-sdk` is NOT included in `build.gradle.kts` dependencies, and no class named `AuthActivity` exists anywhere in the Kotlin/Java codebase!  
  Meanwhile, `DropboxService.dart` implements Dropbox OAuth directly using HTTP REST requests and expects redirects to return to the application. In `MainActivity.kt`:
  ```kotlin
  if (uri.scheme == "storagesfm" && (uri.host == "dropbox-callback" || uri.host == "opendrive-callback")) {
      MethodChannel(flutterEngine!!.dartExecutor.binaryMessenger, "com.swordfm/cloud")
          .invokeMethod("onOAuthRedirect", mapOf("uri" to uri.toString()))
  }
  ```
  `MainActivity` is prepared to process the OAuth callback, but the intent filter was registered on `AuthActivity`!  
  When the browser redirects to `storagesfm://dropbox-callback`, Android attempts to instantiate `com.dropbox.core.android.AuthActivity`, which throws `java.lang.ClassNotFoundException` and crashes. `MainActivity` never receives the intent.
- **Proof of Failure / Vulnerability:**  
  1. User attempts to link Dropbox in Cloud Browser.
  2. Browser navigates to OAuth authorization and redirects to `storagesfm://dropbox-callback?code=...`.
  3. Android OS attempts to start `com.dropbox.core.android.AuthActivity`.
  4. OS throws `ClassNotFoundException` / `ActivityNotFoundException`.
  5. OAuth flow is deadlocked.
- **Recommendation:**  
  Remove the `<activity android:name="com.dropbox.core.android.AuthActivity">` block from `AndroidManifest.xml`, and place the intent-filter inside `<activity android:name=".MainActivity">`:
  ```xml
  <!-- Dropbox & OpenDrive OAuth callback -->
  <intent-filter>
      <action android:name="android.intent.action.VIEW" />
      <category android:name="android.intent.category.DEFAULT" />
      <category android:name="android.intent.category.BROWSABLE" />
      <data android:scheme="storagesfm" android:host="dropbox-callback" />
      <data android:scheme="storagesfm" android:host="opendrive-callback" />
  </intent-filter>
  ```

---

### Finding ARCH-02: Uninitialized MethodChannel in BluetoothShareService
- **File & Lines:**  
  `android/app/src/main/kotlin/com/swordfm/swordfm/BluetoothShareService.kt:42-45`, `173`, `207`, `222`, `230`  
  `android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt:391-395`
- **Severity:** MEDIUM
- **Description:**  
  `BluetoothShareService.kt` declares a static method channel reference:
  ```kotlin
  companion object {
      @JvmStatic
      var methodChannel: MethodChannel? = null
  }
  ```
  `MainActivity` sets up its own local `methodChannel = MethodChannel(..., CHANNEL)`, but **NEVER sets `BluetoothShareService.methodChannel = methodChannel`** anywhere in `MainActivity.kt`!  
  Furthermore, `MainActivity.startServer` creates an in-process thread `serverThread = ServerThread()`, completely bypassing `BluetoothShareService`. If `BluetoothShareService` is started, all its status events (`onTransferStarted`, `onTransferProgress`, `onTransferComplete`, `onTransferError`) invoke null method channels (`BluetoothShareService.methodChannel?.invokeMethod(...)`) and are silently lost.
- **Proof of Failure / Vulnerability:**  
  1. Bluetooth background service runs.
  2. Transfer completes or fails.
  3. `BluetoothShareService.methodChannel` is `null`.
  4. Flutter receives zero callbacks and UI remains in loading/stuck state.
- **Recommendation:**  
  In `MainActivity.onCreate`, assign the MethodChannel to `BluetoothShareService.methodChannel`:
  ```kotlin
  methodChannel = MethodChannel(it.dartExecutor.binaryMessenger, CHANNEL)
  BluetoothShareService.methodChannel = methodChannel
  ```
  And unify server execution so that background RFCOMM transfers run through `BluetoothShareService`.

---

### Finding ARCH-03: Fragile InstallReceiver Static Callback Lost on Process Death
- **File & Lines:** `android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt:632-645`, `1140-1175`
- **Severity:** MEDIUM
- **Description:**  
  In `MainActivity.installApks`:
  ```kotlin
  InstallReceiver.pendingResult = pendingResult
  val pi = PendingIntent.getBroadcast(
      this,
      sessionId,
      Intent(this, InstallReceiver::class.java).putExtra("sessionId", sessionId),
      PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
  )
  session.commit(pi.intentSender)
  ```
  In `InstallReceiver`:
  ```kotlin
  companion object {
      var pendingResult: MethodChannel.Result? = null
  }
  ```
  When `PackageInstaller` prompts the user for install confirmation, the confirmation activity takes over the foreground. If the user delays or low memory conditions occur, Android kills `MainActivity`'s hosting process.  
  When the user taps "Install", the installation completes and the OS sends the broadcast to `InstallReceiver`. A new process is created where `InstallReceiver.pendingResult` is `null`.  
  The Flutter call awaiting `installApk` hangs indefinitely until app restart.
- **Proof of Failure / Vulnerability:**  
  1. User triggers split APK install.
  2. System install confirmation dialog is displayed.
  3. OS kills SwordFM in the background due to memory pressure.
  4. User confirms install.
  5. `InstallReceiver` receives `STATUS_SUCCESS`.
  6. `pendingResult` is `null`. Dart never receives completion boolean.
- **Recommendation:**  
  Avoid keeping active synchronous MethodChannel results across asynchronous system installation sessions. Use a persistent SharedPreferences or EventChannel/broadcast queue to report install status.

---

## Android Storage Permissions Matrix

| Android Version | API Level | Storage Model | Required Permissions | SwordFM Implementation Status | Vulnerability / Failure Mode |
|---|---|---|---|---|---|
| **Android 9 & below** | <= 28 | Legacy External Storage | `READ_EXTERNAL_STORAGE`, `WRITE_EXTERNAL_STORAGE` | Partial / Broken | `allFilesAccessGranted()` returns `true` unconditionally without checking runtime permissions; `WRITE_EXTERNAL_STORAGE` has `maxSdkVersion="28"`. |
| **Android 10** | 29 | Scoped Storage Transition | `READ_EXTERNAL_STORAGE`, `requestLegacyExternalStorage` | Broken | Missing `android:requestLegacyExternalStorage="true"` causes `EACCES` on raw file writes; `allFilesAccessGranted()` falsely reports `true`. |
| **Android 11 & 12** | 30, 31, 32 | Scoped Storage + All Files Access | `MANAGE_EXTERNAL_STORAGE` (with SAF fallback) | Functional with severe bugs | SAF fallback is strictly read-only; Bluetooth and DocConverter fail to write to public storage when MANAGE_EXTERNAL_STORAGE is denied; FileProvider crashes on internal fallback files. |
| **Android 13** | 33 | Granular Media Permissions | `READ_MEDIA_IMAGES`, `READ_MEDIA_VIDEO`, `READ_MEDIA_AUDIO` | Broken | `ensurePermissions()` omits video and audio; `isGranted()` checks obsolete storage permission, permanently failing on Android 13+. |
| **Android 14+** | 34+ | Selected Photos & Strict FGS | `READ_MEDIA_VISUAL_USER_SELECTED`, typed FGS | Broken | Omits partial media grants; declares invalid `shortService` foreground service type killed after 3 minutes. |

---

## Verification & Independent Audit Instructions

To verify the findings identified in this audit:

1. **Verify SEC-01 (Path Traversal in handleOpenIntent):**
   Inspect `android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt:288-290`:
   Observe `File(cacheDir, "opened/$fileName")`. Verify that `fileName` is derived directly from `getFileName(uri)` without `File(name).name` stripping.
2. **Verify SEC-03 (Browsable Deep Link Exposure):**
   Inspect `android/app/src/main/AndroidManifest.xml:180-188` and `lib/main.dart:295`:
   Note `android.intent.category.BROWSABLE` on `swordfm://`. In `main.dart`, note that `if (path.contains('..') || path.contains(String.fromCharCode(0))) return;` permits any absolute path such as `/data/user/0/com.swordfm.swordfm/shared_prefs/FlutterSharedPreferences.xml`.
3. **Verify PERM-01 (Android 13+ Granular Permissions Breakdown):**
   Inspect `lib/utils/app_paths.dart:46-58` and `96-103`:
   Observe lines 46-48: `Permission.videos` and `Permission.audio` are missing. Observe lines 96-103: `Permission.photos`, `Permission.videos`, and `Permission.audio` are completely absent from `isGranted()`.
4. **Verify PERM-02 (Android 10 Scoped Storage Breakdown):**
   Inspect `android/app/src/main/AndroidManifest.xml:83-86`:
   Observe `<application>` tag lacks `android:requestLegacyExternalStorage="true"`.
   Inspect `android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt:732-740`:
   Observe that for `Build.VERSION.SDK_INT < Build.VERSION_CODES.R`, the method returns `true` unconditionally.
5. **Verify PERM-03 (Bluetooth Broken on Android <= 11):**
   Inspect `lib/services/bt_permissions.dart:21-26`:
   Observe `Permission.bluetoothScan`, `bluetoothConnect`, `bluetoothAdvertise` called without SDK version guard and without `Permission.location` fallback for API <= 30.
6. **Verify STOR-01 (FileProvider Crash):**
   Inspect `android/app/src/main/res/xml/file_paths.xml`:
   Verify `<files-path>` is missing. Compare against `lib/utils/safe_file_writer.dart:25-28` which writes fallback files to `getApplicationDocumentsDirectory()` (`app_flutter/`).
7. **Verify ARCH-01 (Missing Dropbox AuthActivity):**
   Inspect `android/app/src/main/AndroidManifest.xml:230`:
   Search for `com.dropbox.core.android.AuthActivity` across the workspace; observe it does not exist.
