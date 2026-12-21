# Handoff Report: R1 (Android 13+ Granular Media Permissions PERM-01) & R4 (Remove Hardcoded Storage Paths STOR-04) in Dart

## 1. Observation

### 1.1 Project & Dependency Baseline
- **Location of `app_paths.dart`**: The dispatch prompt referenced `lib/services/app_paths.dart`. File search (`find_by_name`) reveals the authoritative file is `lib/utils/app_paths.dart`. No file named `app_paths.dart` exists in `lib/services/`.
- **Dependencies in `pubspec.yaml`**:
  - `device_info_plus: ^13.2.0` (line 57, resolved to `13.2.0` in `pubspec.lock:1264`)
  - `permission_handler: ^13.0.1` (line 19, resolved to `13.0.1`, transitive `permission_handler_android: 14.0.0`)
  - `path_provider: ^2.1.6` (line 17, resolved to `2.1.6`)
- **Android Manifest Declarations (`android/app/src/main/AndroidManifest.xml`)**:
  - Lines 19-24:
    ```xml
    <uses-permission android:name="android.permission.READ_EXTERNAL_STORAGE"
        android:maxSdkVersion="32" />
    <uses-permission android:name="android.permission.READ_MEDIA_IMAGES" />
    <uses-permission android:name="android.permission.READ_MEDIA_VIDEO" />
    <uses-permission android:name="android.permission.READ_MEDIA_AUDIO" />
    <uses-permission android:name="android.permission.MANAGE_EXTERNAL_STORAGE" />
    ```
  - `READ_MEDIA_VISUAL_USER_SELECTED` is currently absent from `AndroidManifest.xml` (needed for full Android 14 partial access).

### 1.2 R1 (PERM-01) Observations in `lib/utils/app_paths.dart`
Direct observations of `lib/utils/app_paths.dart`:
- Lines 16-59: `StoragePermissions.ensurePermissions()`:
  ```dart
  38:     if (sdkInt != null && sdkInt >= 30) {
  39:       // Prompt the "All files access" settings page...
  42:       final granted = await requestAllFilesAccess();
  43:       if (granted) return true;
  44:     }
  45: 
  46:     final mediaStatus = await Permission.mediaLibrary.request();
  47:     final storageStatus = await Permission.storage.request();
  48:     final photosStatus = await Permission.photos.request();
  49: 
  50:     debugPrint(
  51:       'Storage permissions: manage=$manage, media=$mediaStatus, '
  52:       'storage=$storageStatus, photos=$photosStatus',
  53:     );
  54: 
  55:     return manage.isGranted ||
  56:         mediaStatus.isGranted ||
  57:         storageStatus.isGranted ||
  58:         photosStatus.isGranted;
  ```
  - `Permission.mediaLibrary` (line 46) is iOS MPMediaLibrary / Apple Music only; on Android it does not map to any storage permission.
  - `Permission.storage` (line 47) maps to `READ_EXTERNAL_STORAGE` (`maxSdkVersion="32"`), which is completely ignored and denied by the OS on Android 13+ (API 33+).
  - Only `Permission.photos` is requested on line 48. `Permission.videos` (`READ_MEDIA_VIDEO`) and `Permission.audio` (`READ_MEDIA_AUDIO`) are **never requested**.
- Lines 62-69: `_sdkInt()` implementation:
  ```dart
  static Future<int?> _sdkInt() async {
    try {
      final info = await DeviceInfoPlugin().androidInfo;
      return info.version.sdkInt;
    } catch (_) {
      return null;
    }
  }
  ```
  `device_info_plus` is already imported and functioning in this method, but the method is private and not cached.
- Lines 87-93: `openStorageSettings()`:
  ```dart
  static Future<void> openStorageSettings() async {
    if (await Permission.storage.isPermanentlyDenied) {
      await openAppSettings();
    } else {
      await Permission.storage.request();
    }
  }
  ```
  Exclusively relies on `Permission.storage`. On API 33+, this never checks or requests granular media permissions.
- Lines 96-103: `StoragePermissions.isGranted()`:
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
  When `MANAGE_EXTERNAL_STORAGE` is denied, `storage.isGranted` is evaluated. On API 33+, `Permission.storage.status` is permanently `PermissionStatus.denied`. As a result, `isGranted()` permanently returns `false` on API 33+, even when `Permission.photos`, `Permission.videos`, and `Permission.audio` are granted.
- **Consumer Impact (`lib/screens/recent_files_screen.dart`)**:
  - Lines 54-67:
    ```dart
    final granted = await StoragePermissions.isGranted();
    if (!granted) {
      if (mounted) {
        setState(() {
          _loading = false;
          _permissionDenied = true;
          _error = 'Storage permission required\n\n...';
        });
      }
      return;
    }
    ```
    Because `StoragePermissions.isGranted()` returns `false`, `RecentFilesScreen` completely locks out the user and shows an unrecoverable permission-denied error screen.

### 1.3 R4 (STOR-04) Observations across Dart Files
Full search across `lib/` identified 10 locations with hardcoded `/storage/emulated/0`:

1. **`lib/utils/constants.dart:9, 11` (`AppPaths.home`)**:
   ```dart
   7:   static String get home {
   8:     if (Platform.isAndroid) {
   9:       final dir = Directory('/storage/emulated/0');
   10:       if (dir.existsSync()) return dir.path;
   11:       return '/storage/emulated/0';
   12:     }
   13:     return Platform.environment['HOME'] ?? '/home/user';
   14:   }
   ```
   All downstream getters (`desktop`, `documents`, `downloads`, `pictures`, `music`, `videos`, `places`, `swordfmDownloads`) concatenate with `$home`. On secondary users (e.g. user `10`), `/storage/emulated/0` is inaccessible or non-existent, breaking all file operations.

2. **`lib/widgets/file_browser.dart:2436` (`_showFolderPickerDialog`)**:
   ```dart
   2435:   Future<String?> _showFolderPickerDialog(String excludePath) async {
   2436:     String current = '/storage/emulated/0';
   ```
   Folder picker falls back to `/storage/emulated/0` instead of dynamic `AppPaths.home`.

3. **`lib/widgets/file_browser.dart:4251` (`_FolderPickerDialogState.build`)**:
   ```dart
   4251:     final canGoUp = _current != '/storage' && _current != '/storage/emulated/0' && _current.length > 1;
   ```
   Blocks navigating up only if path equals `/storage/emulated/0`. On user `10`, `_current == '/storage/emulated/10'` allows navigating up to `/storage/emulated` or `/storage`, where the user has no permissions.

4. **`lib/widgets/convert_dialog.dart:56` (`_friendlyResultPath`)**:
   ```dart
   55:   String _friendlyResultPath(String path) {
   56:     if (path.startsWith('/storage/emulated/0/')) {
   57:       return 'Phone / ${path.substring(21)}';
   58:     }
   59:     return path;
   60:   }
   ```
   Does not recognize secondary user profiles (`/storage/emulated/10/...`), displaying raw full Unix paths instead of clean "Phone / ..." labels.

5. **`lib/screens/storage_analysis_screen.dart:19-20` (`StorageAnalysisScreen`)**:
   ```dart
   19:   const StorageAnalysisScreen({super.key, String? rootPath})
   20:       : rootPath = rootPath ?? '/storage/emulated/0';
   ```
   Default `rootPath` is hardcoded to `/storage/emulated/0`. Note: `tools_screen.dart:254` calls `const StorageAnalysisScreen()`, so constructor const-compatibility must be preserved.

6. **`lib/screens/storage_analysis_screen.dart:41, 46` (`_loadDiskInfo`)**:
   ```dart
   41:     // 'df /storage/emulated/0' is Android-only; on desktop it would spawn a
   ...
   46:       final result = await Process.run('df', ['/storage/emulated/0']);
   ```
   Directly executes `df /storage/emulated/0`, ignoring `widget.rootPath` and failing on non-zero user profiles.

7. **`lib/main.dart:1058` (`_friendlyPath`)**:
   ```dart
   1058:     const root = '/storage/emulated/0';
   1059:     const sdRoot = '/storage/';
   ...
   1076:     if (path == root || path == '$root/') return 'Phone';
   1077:     if (path.startsWith('$root/')) {
   1078:       final rest = path.substring(root.length + 1);
   ```
   Hardcodes root to `/storage/emulated/0` when formatting breadcrumbs and paths.

8. **`lib/main.dart:1101` (`_friendlySegment`)**:
   ```dart
   1101:     if (segment == 'storage' || segment == 'emulated' || segment == '0') {
   1102:       return '';
   1103:     }
   ```
   Only hides `'0'`. On secondary users (user `'10'`), the breadcrumb displays the raw user ID segment `'10'`.

9. **`lib/services/ftp_server_service.dart:18` (`FtpServerService.shareRoot`)**:
   ```dart
   18:   String shareRoot = '/storage/emulated/0';
   ```
   Default FTP root is hardcoded to `/storage/emulated/0`.

10. **`lib/screens/lan_screen.dart:215` (`_startFtp`)**:
    ```dart
    215:       _ftpServer.sharePin = _server.pin;
    216:       await _ftpServer.start();
    ```
    Never sets `_ftpServer.shareRoot`, leaving it at the hardcoded default `/storage/emulated/0`.

- **Observations in `test/`**:
  `test/remediation_audit_test.dart:142-147`, `test/playback_resume_store_test.dart:17, 43, 96`, and `test/adversarial_remediation_test.dart:389-422` use `/storage/emulated/0/...` as static mock path strings for string-manipulation and unit-test validation (e.g. testing `..` sanitization). These are test inputs and do not interact with the filesystem.

---

## 2. Logic Chain

### 2.1 R1 (PERM-01) Logic Chain
1. **OS Architecture**: Starting in Android 13 (API 33), Google deprecated `READ_EXTERNAL_STORAGE` and divided external media access into granular runtime permissions: `READ_MEDIA_IMAGES`, `READ_MEDIA_VIDEO`, and `READ_MEDIA_AUDIO`.
2. **Permission Handler Mapping**: In the `permission_handler` Flutter package:
   - `Permission.photos` -> `android.permission.READ_MEDIA_IMAGES`
   - `Permission.videos` -> `android.permission.READ_MEDIA_VIDEO`
   - `Permission.audio` -> `android.permission.READ_MEDIA_AUDIO`
   - `Permission.storage` -> `android.permission.READ_EXTERNAL_STORAGE` / `WRITE_EXTERNAL_STORAGE`
3. **Android 14 (API 34) Selected Access**: On Android 14+, when a user chooses "Select photos and videos" (`READ_MEDIA_VISUAL_USER_SELECTED`), `permission_handler` returns `PermissionStatus.limited`. An `.isGranted` check alone returns `false`. Therefore, the check must evaluate `status.isGranted || status.isLimited`.
4. **SDK Version Branching**:
   - `DeviceInfoPlugin().androidInfo.version.sdkInt` (from `device_info_plus: ^13.2.0`) accurately provides the runtime API level in Dart.
   - If `apiLevel >= 33`: The application must request `Permission.photos`, `Permission.videos`, and `Permission.audio`. Media access is deemed granted if any of the requested media permissions is granted or limited.
   - If `apiLevel < 33`: The application must request `Permission.storage` (`READ_EXTERNAL_STORAGE`).
   - If `apiLevel >= 30`: `MANAGE_EXTERNAL_STORAGE` is checked and requested first for full arbitrary file management.
5. **Consistency across Methods**:
   - `StoragePermissions.ensurePermissions()`: Requests notification permission (API 33+), then attempts `manageExternalStorage` (API 30+), then branches by API level (media permissions on API 33+, storage on API <= 32).
   - `StoragePermissions.isGranted()`: Returns true if `manageExternalStorage.isGranted`, or (on API 33+) if `photos`, `videos`, or `audio` is granted/limited, or (on API <= 32) if `storage.isGranted`.
   - `StoragePermissions.openStorageSettings()`: On API 33+, checks if any granular media permission is permanently denied before opening system app settings; otherwise re-requests them.

### 2.2 R4 (STOR-04) Logic Chain
1. **Multi-User / Work Profile Storage**: On Android, each user profile is assigned a unique integer UID (e.g. user `0` for primary personal profile, user `10` for secondary user or work profile). Primary shared storage is located at `/storage/emulated/<userId>`.
2. **Failure of Hardcoded `/0`**: Hardcoding `/storage/emulated/0` causes catastrophic failures when running inside a secondary user or work profile because Android SELinux and filesystem permissions block UID `10` from accessing `/storage/emulated/0`.
3. **Dynamic Resolution Strategy in Dart**:
   - Primary source: `getStorageVolumes()` from `lib/services/device_service.dart` queries Android's `StorageManager.getStorageVolumes()` natively. The volume where `!isRemovable` has `path == '/storage/emulated/<userId>'`.
   - Secondary source: `path_provider.getExternalStorageDirectory()` returns `/storage/emulated/<userId>/Android/data/<package>/files`. Parsing the `/storage/emulated/\d+` prefix provides the exact user storage root dynamically.
   - Synchronous fallback: For immediate calls prior to async initialization, inspecting `/storage/emulated` entries for accessible numeric directories provides a valid synchronous fallback.
4. **Application Integration**:
   - Centralize storage root in `AppPaths.home`.
   - Call `await AppPaths.init();` in `main()` during app bootstrap.
   - Replace all 10 occurrences of `/storage/emulated/0` across `lib/` with `AppPaths.home`, regex-based multi-user prefix matching, or dynamic parameters.

---

## 3. Caveats

1. **Android 14 Visual Media Selected Access Manifest Requirement**:
   To enable partial media access (`PermissionStatus.limited`) on Android 14 (API 34), `android.permission.READ_MEDIA_VISUAL_USER_SELECTED` must be declared in `android/app/src/main/AndroidManifest.xml`. Explorer_4_2 must ensure this tag is present alongside `PERM-02`.
2. **Audio Access on Android 14**:
   `READ_MEDIA_VISUAL_USER_SELECTED` only applies to visual media (`photos` and `videos`). `Permission.audio` does not have a "limited" status on Android; it is either granted or denied.
3. **Desktop & Test Compatibility**:
   `DeviceInfoPlugin().androidInfo` throws or fails when executed on desktop or during unit tests unless guarded with `Platform.isAndroid`. All SDK version checks must be guarded with `Platform.isAndroid` (defaulting to safe non-Android behavior).
4. **Const Constructor Preservation in `StorageAnalysisScreen`**:
   `lib/screens/tools_screen.dart:254` invokes `const StorageAnalysisScreen()`. Making `rootPath = rootPath ?? AppPaths.home` directly in the constructor initializer would break `const`. Therefore, `StorageAnalysisScreen` must keep `final String? rootPath; const StorageAnalysisScreen({super.key, this.rootPath});` and resolve the effective path via `widget.rootPath ?? AppPaths.home` inside `_StorageAnalysisScreenState`.

---

## 4. Conclusion & Proposed Implementation

### 4.1 Proposed Refactoring for R1 (PERM-01)

#### Target File: `lib/utils/app_paths.dart`
```dart
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:permission_handler/permission_handler.dart';

/// Handles all storage-related permissions for Android.
class StoragePermissions {
  static int? _cachedSdkInt;

  /// Returns the current Android SDK int, or null on non-Android / failure.
  static Future<int?> get sdkInt async {
    if (_cachedSdkInt != null) return _cachedSdkInt;
    if (!Platform.isAndroid) return null;
    try {
      final info = await DeviceInfoPlugin().androidInfo;
      _cachedSdkInt = info.version.sdkInt;
      return _cachedSdkInt;
    } catch (_) {
      return null;
    }
  }

  static bool _isAllowed(PermissionStatus status) =>
      status.isGranted || status.isLimited;

  /// Requests all required media/storage permissions.
  ///
  /// On Android 11+ (API 30+) full file access requires MANAGE_EXTERNAL_STORAGE.
  /// On Android 13+ (API 33+) granular media permissions (photos, videos, audio)
  /// are requested if full file access is not granted.
  /// On Android <= 32 generic storage permission is requested.
  static Future<bool> ensurePermissions() async {
    if (!Platform.isAndroid) return true;

    final apiLevel = await sdkInt ?? 33;

    // Android 13+ (API 33): notifications are a RUNTIME permission.
    if (apiLevel >= 33) {
      try {
        await Permission.notification.request();
      } catch (_) {}
    }

    // Android 11+: the app relies on MANAGE_EXTERNAL_STORAGE for arbitrary
    // file access. Try it first so the browser can read past scoped-storage.
    final manage = await Permission.manageExternalStorage.status;
    if (manage.isGranted) return true;

    // Fall back to the legacy runtime permissions below API 30.
    if (apiLevel >= 30) {
      final granted = await requestAllFilesAccess();
      if (granted) return true;
    }

    // Granular media permissions on Android 13+ (API 33+)
    if (apiLevel >= 33) {
      final statuses = await [
        Permission.photos,
        Permission.videos,
        Permission.audio,
      ].request();

      final photos = statuses[Permission.photos] ?? PermissionStatus.denied;
      final videos = statuses[Permission.videos] ?? PermissionStatus.denied;
      final audio = statuses[Permission.audio] ?? PermissionStatus.denied;

      debugPrint(
        'Granular media permissions (API $apiLevel): manage=$manage, '
        'photos=$photos, videos=$videos, audio=$audio',
      );

      return _isAllowed(photos) || _isAllowed(videos) || audio.isGranted;
    } else {
      // Android <= 32: legacy broad storage permission
      final storageStatus = await Permission.storage.request();
      debugPrint(
        'Storage permissions (API $apiLevel): manage=$manage, storage=$storageStatus',
      );
      return storageStatus.isGranted;
    }
  }

  /// Returns whether storage or media permissions are currently granted.
  static Future<bool> isGranted() async {
    if (!Platform.isAndroid) return true;
    final manage = await Permission.manageExternalStorage.status;
    if (manage.isGranted) return true;

    final apiLevel = await sdkInt ?? 33;
    if (apiLevel >= 33) {
      final photos = await Permission.photos.status;
      final videos = await Permission.videos.status;
      final audio = await Permission.audio.status;

      return _isAllowed(photos) || _isAllowed(videos) || audio.isGranted;
    } else {
      final storage = await Permission.storage.status;
      return storage.isGranted;
    }
  }

  /// Opens the system "All files access" page. Returns true once granted.
  static Future<bool> requestAllFilesAccess() async {
    try {
      final status = await Permission.manageExternalStorage.request();
      return status.isGranted || await _isAllFilesAccessGranted();
    } catch (_) {
      return await _isAllFilesAccessGranted();
    }
  }

  static Future<bool> _isAllFilesAccessGranted() async {
    final status = await Permission.manageExternalStorage.status;
    return status.isGranted;
  }

  /// Opens the app settings page or re-requests permissions.
  static Future<void> openStorageSettings() async {
    if (!Platform.isAndroid) return;

    final apiLevel = await sdkInt ?? 33;
    if (apiLevel >= 33) {
      final photosDenied = await Permission.photos.isPermanentlyDenied;
      final videosDenied = await Permission.videos.isPermanentlyDenied;
      final audioDenied = await Permission.audio.isPermanentlyDenied;

      if (photosDenied || videosDenied || audioDenied) {
        await openAppSettings();
      } else {
        await [
          Permission.photos,
          Permission.videos,
          Permission.audio,
        ].request();
      }
    } else {
      if (await Permission.storage.isPermanentlyDenied) {
        await openAppSettings();
      } else {
        await Permission.storage.request();
      }
    }
  }
}
```

---

### 4.2 Proposed Refactoring for R4 (STOR-04) in Dart

#### 1. Target File: `lib/utils/constants.dart`
**Line Range**: 6-15  
**Rationale**: Make `AppPaths.home` dynamic, querying `device_service` and `path_provider` on initialization, while preserving synchronous getter access and providing synchronous fallback detection.

```dart
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../services/device_service.dart';

/// Common paths used across the app. On Android, dynamically detects the
/// user's primary external storage directory to support secondary users and work profiles.
class AppPaths {
  static String? _cachedHome;

  /// Sets the home directory explicitly (e.g. from native storage volume discovery).
  static void setHome(String path) {
    if (path.isNotEmpty) {
      _cachedHome = path;
    }
  }

  /// Asynchronously resolves the primary storage path dynamically.
  static Future<String> init() async {
    if (_cachedHome != null) return _cachedHome!;
    if (!Platform.isAndroid) {
      _cachedHome = Platform.environment['HOME'] ?? '/home/user';
      return _cachedHome!;
    }

    try {
      final volumes = await getStorageVolumes();
      for (final v in volumes) {
        if (!v.isRemovable && v.path.isNotEmpty && Directory(v.path).existsSync()) {
          _cachedHome = v.path;
          return _cachedHome!;
        }
      }
    } catch (_) {}

    try {
      final ext = await getExternalStorageDirectory();
      if (ext != null) {
        final match = RegExp(r'^(/storage/emulated/\d+)').firstMatch(ext.path);
        if (match != null) {
          final root = match.group(1)!;
          if (Directory(root).existsSync()) {
            _cachedHome = root;
            return _cachedHome!;
          }
        }
      }
    } catch (_) {}

    _cachedHome = _detectAndroidHomeSync();
    return _cachedHome!;
  }

  static String _detectAndroidHomeSync() {
    try {
      final emulated = Directory('/storage/emulated');
      if (emulated.existsSync()) {
        final entries = emulated.listSync();
        for (final entry in entries) {
          if (entry is Directory && RegExp(r'^\d+$').hasMatch(p.basename(entry.path))) {
            try {
              entry.statSync();
              return entry.path;
            } catch (_) {}
          }
        }
      }
    } catch (_) {}
    return '/storage/emulated/0';
  }

  static String get home {
    if (_cachedHome != null) return _cachedHome!;
    if (Platform.isAndroid) {
      _cachedHome = _detectAndroidHomeSync();
      return _cachedHome!;
    }
    return Platform.environment['HOME'] ?? '/home/user';
  }
...
```

#### 2. Target File: `lib/main.dart`
- **Call `await AppPaths.init();` in `main()`** (around line 65).
- **Line 1058 (`_friendlyPath`)**:
  Replace:
  ```dart
  String _friendlyPath(String path) {
    const root = '/storage/emulated/0';
    const sdRoot = '/storage/';
  ```
  With:
  ```dart
  String _friendlyPath(String path) {
    final root = AppPaths.home;
    const sdRoot = '/storage/';
    final emulatedPrefixMatch = RegExp(r'^/storage/emulated/\d+').firstMatch(path);
    final effectiveRoot = emulatedPrefixMatch?.group(0) ?? root;
    if (path == effectiveRoot || path == '$effectiveRoot/') return 'Phone';
    if (path.startsWith('$effectiveRoot/')) {
      final rest = path.substring(effectiveRoot.length + 1);
      final parts = rest.split('/');
      final friendly = knownFolders[parts[0]] ?? parts[0];
      if (parts.length == 1) return 'Phone / $friendly';
      return 'Phone / $friendly / ${parts.sublist(1).join(' / ')}';
    }
  ```
- **Line 1101 (`_friendlySegment`)**:
  Replace:
  ```dart
  if (segment == 'storage' || segment == 'emulated' || segment == '0') {
    return '';
  }
  ```
  With:
  ```dart
  if (segment == 'storage' || segment == 'emulated' || RegExp(r'^\d+$').hasMatch(segment)) {
    return '';
  }
  ```

#### 3. Target File: `lib/widgets/file_browser.dart`
- Add import: `import '../utils/constants.dart' show AppPaths;`
- **Line 2436 (`_showFolderPickerDialog`)**:
  Replace:
  ```dart
  String current = '/storage/emulated/0';
  ```
  With:
  ```dart
  String current = AppPaths.home;
  ```
- **Line 4251 (`_FolderPickerDialogState.build`)**:
  Replace:
  ```dart
  final canGoUp = _current != '/storage' && _current != '/storage/emulated/0' && _current.length > 1;
  ```
  With:
  ```dart
  final isRoot = _current == '/storage' ||
      _current == AppPaths.home ||
      RegExp(r'^/storage/emulated(/\d+)?$').hasMatch(_current);
  final canGoUp = !isRoot && _current.length > 1 && p.dirname(_current) != _current;
  ```

#### 4. Target File: `lib/widgets/convert_dialog.dart`
- Add import: `import '../utils/constants.dart' show AppPaths;`
- **Lines 55-60 (`_friendlyResultPath`)**:
  Replace:
  ```dart
  String _friendlyResultPath(String path) {
    if (path.startsWith('/storage/emulated/0/')) {
      return 'Phone / ${path.substring(21)}';
    }
    return path;
  }
  ```
  With:
  ```dart
  String _friendlyResultPath(String path) {
    final homePrefix = '${AppPaths.home}/';
    if (path.startsWith(homePrefix)) {
      return 'Phone / ${path.substring(homePrefix.length)}';
    }
    final emulatedMatch = RegExp(r'^/storage/emulated/\d+/').firstMatch(path);
    if (emulatedMatch != null) {
      return 'Phone / ${path.substring(emulatedMatch.end)}';
    }
    return path;
  }
  ```

#### 5. Target File: `lib/screens/storage_analysis_screen.dart`
- Add import: `import '../utils/constants.dart' show AppPaths;`
- **Lines 17-21 (Constructor)**:
  Replace:
  ```dart
  class StorageAnalysisScreen extends StatefulWidget {
    final String rootPath;
    const StorageAnalysisScreen({super.key, String? rootPath})
        : rootPath = rootPath ?? '/storage/emulated/0';
  ```
  With:
  ```dart
  class StorageAnalysisScreen extends StatefulWidget {
    final String? rootPath;
    const StorageAnalysisScreen({super.key, this.rootPath});
  ```
- **Line 26 (`_StorageAnalysisScreenState`)**:
  Add getter:
  ```dart
  String get _effectiveRoot => widget.rootPath ?? AppPaths.home;
  ```
  Update `_scan` call in `initState`:
  ```dart
  _scan(_effectiveRoot);
  ```
- **Lines 41-46 (`_loadDiskInfo`)**:
  Replace:
  ```dart
  final result = await Process.run('df', ['/storage/emulated/0']);
  ```
  With:
  ```dart
  final result = await Process.run('df', [_effectiveRoot]);
  ```

#### 6. Target File: `lib/services/ftp_server_service.dart`
- Add import: `import '../utils/constants.dart' show AppPaths;`
- **Line 18**:
  Replace:
  ```dart
  String shareRoot = '/storage/emulated/0';
  ```
  With:
  ```dart
  String shareRoot;

  FtpServerService({this.port = 2121, String? shareRoot})
      : shareRoot = shareRoot ?? AppPaths.home;
  ```
- In `lib/screens/lan_screen.dart:215`:
  ```dart
  _ftpServer.shareRoot = widget.initialShareRoot ?? _server.shareRoot;
  _ftpServer.sharePin = _server.pin;
  await _ftpServer.start();
  ```

---

## 5. Verification Method

### 5.1 Static Code & Unit Test Verification
Run the Flutter test suite using the project Flutter binary:
```bash
/home/sword/flutter/bin/flutter test test/remediation_audit_test.dart test/playback_resume_store_test.dart test/adversarial_remediation_test.dart
/home/sword/flutter/bin/flutter test
```

### 5.2 Independent Verification Checklist
1. **PERM-01 (API 33+ Granular Permissions)**:
   - Inspect `lib/utils/app_paths.dart`. Confirm `Permission.photos`, `Permission.videos`, and `Permission.audio` are requested when `sdkInt >= 33`.
   - Confirm `Permission.mediaLibrary` has been removed from Android permission calls.
   - Confirm `isGranted()` checks `_isAllowed(photos) || _isAllowed(videos) || audio.isGranted` when `sdkInt >= 33`.
   - Invalidate if `StoragePermissions.isGranted()` returns `false` on API 33+ when only media permissions are granted.
2. **Android 14 Partial Media Access**:
   - Confirm `_isAllowed` tests `status.isGranted || status.isLimited`.
   - Invalidate if `PermissionStatus.limited` causes `ensurePermissions()` or `isGranted()` to return `false`.
3. **STOR-04 (Elimination of `/storage/emulated/0`)**:
   - Execute grep across `lib/`:
     ```bash
     grep -rn '/storage/emulated/0' lib/
     ```
     Result must return 0 occurrences in `lib/` (except inside `AppPaths._detectAndroidHomeSync` fallback).
   - Verify secondary user profile path handling by passing `/storage/emulated/10/Download/file.pdf` to `_friendlyPath` and verifying it returns `'Phone / Downloads / file.pdf'` rather than raw paths.
   - Verify `tools_screen.dart` compiles cleanly with `const StorageAnalysisScreen()`.
