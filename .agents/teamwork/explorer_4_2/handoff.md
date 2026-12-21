# Handoff Report: Investigation & Fix Strategy for PERM-02 & PERM-03

- **Agent**: `explorer_4_2` (Explorer)
- **Mission**: Investigate and propose exact fix strategies for R2: Legacy Scoped Storage & Bluetooth (PERM-02 & PERM-03)
- **Target Files**:
  - `android/app/src/main/AndroidManifest.xml`
  - `android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt`
  - `lib/services/bt_permissions.dart`

---

## 1. Observation

### 1.1 AndroidManifest.xml (`android/app/src/main/AndroidManifest.xml`)

1. **Missing `requestLegacyExternalStorage` on `<application>` (PERM-02)**:
   In `android/app/src/main/AndroidManifest.xml:83-86`:
   ```xml
   83:     <application
   84:         android:label="SwordFM"
   85:         android:name="${applicationName}"
   86:         android:icon="@mipmap/ic_launcher">
   ```
   The `<application>` tag omits `android:requestLegacyExternalStorage="true"`.
   On Android 10 (API level 29), Scoped Storage is enforced by default. Direct file I/O using standard filesystem paths (e.g. `/storage/emulated/0/...` or `/sdcard/...`) throws:
   `java.io.FileNotFoundException: open failed: EACCES (Permission denied)` or Dart `FileSystemException: Cannot create file, path = '...' (OS Error: Permission denied, errno = 13)`.

2. **`WRITE_EXTERNAL_STORAGE` restricted to API ≤ 28 (`maxSdkVersion="28"`)**:
   In `android/app/src/main/AndroidManifest.xml:76-78`:
   ```xml
   76:     <!-- Write external storage (API ≤ 28) for older device compatibility -->
   77:     <uses-permission android:name="android.permission.WRITE_EXTERNAL_STORAGE"
   78:         android:maxSdkVersion="28" />
   ```
   Because `android:maxSdkVersion="28"` is specified, the Android Package Manager will **not** grant `WRITE_EXTERNAL_STORAGE` to the application on Android 10 (API 29). Even with `android:requestLegacyExternalStorage="true"`, legacy file writes on Android 10 still require `WRITE_EXTERNAL_STORAGE`. Leaving `maxSdkVersion="28"` prevents write operations from functioning on Android 10.

3. **Missing `ACCESS_COARSE_LOCATION` alongside `ACCESS_FINE_LOCATION`**:
   In `android/app/src/main/AndroidManifest.xml:3-6`:
   ```xml
   3:     <uses-permission android:name="android.permission.BLUETOOTH" />
   4:     <uses-permission android:name="android.permission.BLUETOOTH_ADMIN" />
   5:     <uses-permission android:name="android.permission.ACCESS_FINE_LOCATION" />
   ```
   `android.permission.ACCESS_COARSE_LOCATION` is not declared.
   On Android (especially Android 12+ / API 31+ runtime permission pairing rules), requesting `ACCESS_FINE_LOCATION` requires `ACCESS_COARSE_LOCATION` to also be declared in the manifest. On Android 9, coarse location is also standard for Bluetooth scans.

4. **Bluetooth 12+ Scan Flag (`neverForLocation`)**:
   In `android/app/src/main/AndroidManifest.xml:8-10`:
   ```xml
   8:     <uses-permission android:name="android.permission.BLUETOOTH_SCAN" />
   9:     <uses-permission android:name="android.permission.BLUETOOTH_CONNECT" />
   10:     <uses-permission android:name="android.permission.BLUETOOTH_ADVERTISE" />
   ```
   `BLUETOOTH_SCAN` is declared without `android:usesPermissionFlags="neverForLocation"`. Without this flag, Android 12+ devices may require location permission in addition to `BLUETOOTH_SCAN` if Bluetooth scan results are used. Because SwordFM uses Bluetooth exclusively for peer-to-peer RFCOMM file sharing and never derives location, declaring `neverForLocation` avoids unnecessary location prompts on Android 12+.

---

### 1.2 Kotlin Storage & Bluetooth Logic (`MainActivity.kt` & `BluetoothShareService.kt`)

1. **`allFilesAccessGranted()` unconditionally returns `true` on API ≤ 29**:
   In `android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt:767-775`:
   ```kotlin
   767:     /** True when the app has "All files access" (MANAGE_EXTERNAL_STORAGE). */
   768:     private fun allFilesAccessGranted(): Boolean {
   769:         return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
   770:             Environment.isExternalStorageManager()
   771:         } else {
   772:             // Pre-Android 11 the legacy permission flows through the normal
   773:             // runtime permission; treat app as granted once we're passed here.
   774:             true
   775:         }
   776:     }
   ```
   On Android 9 (API 28) and Android 10 (API 29), storage permissions (`READ_EXTERNAL_STORAGE` and `WRITE_EXTERNAL_STORAGE`) are runtime permissions. If a user denies the permission or revokes it in system settings, `allFilesAccessGranted()` falsely returns `true`.

2. **Impact on Dart Callers**:
   - `lib/main.dart:264-269`:
     ```dart
     final granted = await allFilesAccessGranted();
     if (granted) {
       if (mounted) setState(() => _hasFullAccess = true);
       return;
     }
     ```
     Because `allFilesAccessGranted()` returns `true`, `main.dart` marks `_hasFullAccess = true` and skips showing the permission rationale dialog or requesting permissions.
   - `lib/screens/duplicates_screen.dart:36-37`:
     ```dart
     final granted = await allFilesAccessGranted();
     if (!granted && mounted) { ... }
     ```
     Bypasses permission prompt, immediately attempts duplicate file scan, and fails with `FileSystemException` / `EACCES`.

3. **`requestAllFilesAccess()` does nothing on API ≤ 29**:
   In `android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt:779-789`:
   ```kotlin
   779:     private fun requestAllFilesAccess(): Boolean {
   780:         return try {
   781:             if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
   782:                 val intent = Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION).apply {
   783:                     data = Uri.parse("package:$packageName")
   784:                 }
   785:                 startActivity(intent)
   786:                 true
   787:             } else {
   788:                 true
   789:             }
   ```
   On API ≤ 29, `requestAllFilesAccess()` returns `true` without launching any intent. When the user taps "Grant Access" in `duplicates_screen.dart:61` or `main.dart:276`, nothing happens on Android ≤ 10.

4. **Unguarded Bluetooth calls in `MainActivity.kt`**:
   - Line 855: `bluetoothAdapter?.cancelDiscovery()` in `ConnectThread.run()` can throw `SecurityException` if `BLUETOOTH_SCAN` (API 31+) or `BLUETOOTH_ADMIN` is not granted.
   - Line 863: `device.name ?: "Device"` throws `SecurityException` on API 31+ without `BLUETOOTH_CONNECT`.
   - Line 921: `val deviceName = socket.remoteDevice.name ?: "Unknown"` in `startTransfer` throws `SecurityException` on API 31+ without `BLUETOOTH_CONNECT`. (Note: in `BluetoothShareService.kt:114`, this is guarded by `try-catch (_: SecurityException)`, but in `MainActivity.kt:921` it is unguarded).

---

### 1.3 Dart Bluetooth Permissions (`lib/services/bt_permissions.dart`)

1. **Exclusive reliance on Android 12+ permissions (PERM-03)**:
   In `lib/services/bt_permissions.dart:18-38`:
   ```dart
   18:   static Future<bool> ensurePermissions() async {
   19:     try {
   20:       final scanStatus = await Permission.bluetoothScan.request();
   21:       final connectStatus = await Permission.bluetoothConnect.request();
   22:       final advertiseStatus = await Permission.bluetoothAdvertise.request();
   23:       return scanStatus.isGranted &&
   24:           connectStatus.isGranted &&
   25:           advertiseStatus.isGranted;
   26:     } catch (_) {
   27:       return false;
   28:     }
   29:   }
   30: 
   31:   /// Returns whether all Bluetooth permissions are currently granted.
   32:   static Future<bool> areGranted() async {
   33:     final scan = await Permission.bluetoothScan.status;
   34:     final connect = await Permission.bluetoothConnect.status;
   35:     final advertise = await Permission.bluetoothAdvertise.status;
   36:     return scan.isGranted && connect.isGranted && advertise.isGranted;
   37:   }
   ```
2. **Failure on Android 9, 10, and 11**:
   - `BLUETOOTH_SCAN`, `BLUETOOTH_CONNECT`, and `BLUETOOTH_ADVERTISE` were introduced in Android 12 (API 31).
   - On Android 9, 10, and 11 (API 28, 29, 30), `permission_handler` reports `PermissionStatus.denied` or `permanentlyDenied` because these permissions do not exist in the Android OS.
   - As a result:
     - `ensurePermissions()` returns `false` 100% of the time.
     - `areGranted()` returns `false` 100% of the time.
   - Impact in `lib/screens/bluetooth_screen.dart:90-108, 351-374`:
     - `_permissionsReady` is set to `false`.
     - `_statusMessage` is set to `'Bluetooth permissions were denied.'`
     - Action buttons ("Start Listening", "Send Files", etc.) are disabled.
     - Bluetooth file transfer is 100% non-functional on Android ≤ 11.
   - Impact in `lib/screens/lan_screen.dart:273-284`:
     - Bluetooth tab shows `'Bluetooth permissions denied.'`

---

## 2. Logic Chain

```
[Observation 1.1.1: Missing requestLegacyExternalStorage]
       ↓
[Logic: Android 10 API 29 enforces scoped storage sandbox by default]
       ↓
[Result: Direct file writes on /storage/emulated/0/... throw EACCES / Permission Denied]

[Observation 1.1.2: WRITE_EXTERNAL_STORAGE has maxSdkVersion="28"]
       ↓
[Logic: Android 10 ignores WRITE_EXTERNAL_STORAGE if maxSdkVersion < 29]
       ↓
[Result: Even with requestLegacyExternalStorage="true", write access on API 29 fails without WRITE_EXTERNAL_STORAGE]

[Observation 1.2.1: allFilesAccessGranted() returns true on API <= 29]
       ↓
[Logic: Runtime storage permissions (READ/WRITE) can be denied or revoked on API 23-29]
       ↓
[Result: App assumes full access is granted, skips permission rationale dialogs, and hits EACCES crashes]

[Observation 1.3.1: bt_permissions.dart only checks BLUETOOTH_SCAN/CONNECT/ADVERTISE]
       ↓
[Logic: API <= 30 does not support those runtime permissions; requires ACCESS_FINE_LOCATION for BT discovery]
       ↓
[Result: Permission checks return false 100% of the time on Android 9, 10, and 11, permanently locking the UI]
```

---

## 3. Caveats

1. **Android 11+ (API 30+) Scoped Storage**:
   `requestLegacyExternalStorage="true"` is strictly an Android 10 (API 29) compatibility flag. On Android 11+ (API 30+), it is ignored for apps targeting API 30+. On API 30+, SwordFM must continue using `MANAGE_EXTERNAL_STORAGE` (All files access) or the Storage Access Framework (SAF), both of which are already implemented.
2. **Asynchronous Device SDK Retrieval in Dart**:
   `DeviceInfoPlugin().androidInfo` is asynchronous. Fortunately, all methods in `BtPermissions` (`ensurePermissions()`, `areGranted()`, `requestAll()`) are already asynchronous (`Future<bool>`, `Future<Map<...>>`), meaning no caller signatures or call sites need modification.
3. **Location Services (GPS Toggle) on Pre-Android 12 Devices**:
   On some Android 9/10/11 devices, discovering Bluetooth devices requires that the system Location service (GPS/network location) is turned on in addition to the runtime `ACCESS_FINE_LOCATION` permission. Requesting `Permission.location` in Dart prompts for the runtime permission.
4. **Android 12+ Scan Flag**:
   Declaring `android:usesPermissionFlags="neverForLocation"` on `BLUETOOTH_SCAN` confirms that Bluetooth scans are not used for deriving physical location, avoiding unnecessary location permission requests on Android 12+.

---

## 4. Conclusion & Recommended Fix Strategy

### 4.1 Fix for `android/app/src/main/AndroidManifest.xml`

#### Change 1: Add `android:requestLegacyExternalStorage="true"` to `<application>`
```xml
    <application
        android:label="SwordFM"
        android:name="${applicationName}"
        android:icon="@mipmap/ic_launcher"
        android:requestLegacyExternalStorage="true">
```

#### Change 2: Update `WRITE_EXTERNAL_STORAGE` `maxSdkVersion` from `28` to `29`
```xml
    <!-- Write external storage (API ≤ 29) for Android 10 legacy compatibility -->
    <uses-permission android:name="android.permission.WRITE_EXTERNAL_STORAGE"
        android:maxSdkVersion="29" />
```

#### Change 3: Add `ACCESS_COARSE_LOCATION` alongside `ACCESS_FINE_LOCATION`
```xml
    <uses-permission android:name="android.permission.ACCESS_FINE_LOCATION" />
    <uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION" />
```

#### Change 4: Add `neverForLocation` flag to `BLUETOOTH_SCAN`
```xml
    <!-- Android 12+ permissions -->
    <uses-permission
        android:name="android.permission.BLUETOOTH_SCAN"
        android:usesPermissionFlags="neverForLocation" />
    <uses-permission android:name="android.permission.BLUETOOTH_CONNECT" />
    <uses-permission android:name="android.permission.BLUETOOTH_ADVERTISE" />
```

---

### 4.2 Fix for `android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt`

#### Change 1: Fix `allFilesAccessGranted()` to check runtime permissions on API ≤ 29
Replace lines 767-775:
```kotlin
    /** True when the app has full storage access:
     *  - Android 11+ (API 30+): MANAGE_EXTERNAL_STORAGE ("All files access").
     *  - Android 10 and below (API ≤ 29): both READ_EXTERNAL_STORAGE and WRITE_EXTERNAL_STORAGE runtime permissions.
     */
    private fun allFilesAccessGranted(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            Environment.isExternalStorageManager()
        } else {
            val readGranted = androidx.core.content.ContextCompat.checkSelfPermission(
                this,
                android.Manifest.permission.READ_EXTERNAL_STORAGE
            ) == android.content.pm.PackageManager.PERMISSION_GRANTED
            val writeGranted = androidx.core.content.ContextCompat.checkSelfPermission(
                this,
                android.Manifest.permission.WRITE_EXTERNAL_STORAGE
            ) == android.content.pm.PackageManager.PERMISSION_GRANTED
            readGranted && writeGranted
        }
    }
```

#### Change 2: Update `requestAllFilesAccess()` for API ≤ 29
On API ≤ 29, `ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION` does not exist. Direct the user to the app details settings screen so they can grant storage permissions:
```kotlin
    private fun requestAllFilesAccess(): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                val intent = Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION).apply {
                    data = Uri.parse("package:$packageName")
                }
                startActivity(intent)
                true
            } else {
                val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                    data = Uri.parse("package:$packageName")
                }
                startActivity(intent)
                true
            }
        } catch (_: Exception) {
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    startActivity(Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION))
                    true
                } else {
                    false
                }
            } catch (_: Exception) {
                false
            }
        }
    }
```

#### Change 3: Guard `cancelDiscovery()` and `device.name` in `MainActivity.kt`
- Line 855:
  ```kotlin
  try {
      bluetoothAdapter?.cancelDiscovery()
  } catch (_: SecurityException) {}
  ```
- Line 863:
  ```kotlin
  val deviceDisplayName = try {
      device.name ?: "Device"
  } catch (_: SecurityException) {
      device.address ?: "Device"
  }
  ```
- Line 921:
  ```kotlin
  val deviceName = try {
      socket.remoteDevice.name ?: "Unknown"
  } catch (_: SecurityException) {
      socket.remoteDevice.address ?: "Unknown"
  }
  ```

---

### 4.3 Fix for `lib/services/bt_permissions.dart`

Refactor `BtPermissions` to branch based on `device_info_plus` Android SDK version:
```dart
import 'dart:io';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:permission_handler/permission_handler.dart';

/// Handles runtime Bluetooth permissions across Android versions:
/// - Android 12+ (API 31+): BLUETOOTH_SCAN, BLUETOOTH_CONNECT, BLUETOOTH_ADVERTISE.
/// - Android 9, 10, 11 (API ≤ 30): ACCESS_FINE_LOCATION / ACCESS_COARSE_LOCATION
///   (required for Bluetooth discovery; BLUETOOTH & BLUETOOTH_ADMIN are install-time).
class BtPermissions {
  static Future<int> _sdkInt() async {
    if (!Platform.isAndroid) return 0;
    try {
      final info = await DeviceInfoPlugin().androidInfo;
      return info.version.sdkInt;
    } catch (_) {
      return 0;
    }
  }

  /// Requests all required BT permissions and returns true if granted.
  static Future<bool> ensurePermissions() async {
    if (!Platform.isAndroid) return true;
    final sdk = await _sdkInt();
    try {
      if (sdk >= 31) {
        final scanStatus = await Permission.bluetoothScan.request();
        final connectStatus = await Permission.bluetoothConnect.request();
        final advertiseStatus = await Permission.bluetoothAdvertise.request();
        return scanStatus.isGranted &&
            connectStatus.isGranted &&
            advertiseStatus.isGranted;
      } else {
        // Android <= 11 (API <= 30):
        // Bluetooth discovery/scanning requires runtime location permission.
        final locStatus = await Permission.location.request();
        return locStatus.isGranted ||
            await Permission.locationWhenInUse.isGranted;
      }
    } catch (_) {
      return false;
    }
  }

  /// Returns whether all Bluetooth permissions are currently granted.
  static Future<bool> areGranted() async {
    if (!Platform.isAndroid) return true;
    final sdk = await _sdkInt();
    if (sdk >= 31) {
      final scan = await Permission.bluetoothScan.status;
      final connect = await Permission.bluetoothConnect.status;
      final advertise = await Permission.bluetoothAdvertise.status;
      return scan.isGranted && connect.isGranted && advertise.isGranted;
    } else {
      return await Permission.location.isGranted ||
          await Permission.locationWhenInUse.isGranted;
    }
  }

  /// Requests each permission individually and reports which are granted.
  static Future<Map<Permission, PermissionStatus>> requestAll() async {
    final sdk = await _sdkInt();
    if (sdk >= 31) {
      return {
        Permission.bluetoothScan: await Permission.bluetoothScan.request(),
        Permission.bluetoothConnect: await Permission.bluetoothConnect.request(),
        Permission.bluetoothAdvertise:
            await Permission.bluetoothAdvertise.request(),
      };
    } else {
      final locStatus = await Permission.location.request();
      return {
        Permission.location: locStatus,
      };
    }
  }

  /// Opens the system settings so the user can grant BT permissions manually.
  static Future<void> openSettings() async => openAppSettings();

  /// Human-readable reason to show the user when permissions are denied.
  static String denialMessage(String perm, PermissionStatus status) {
    if (status.isPermanentlyDenied) {
      return '$perm was permanently denied. Please enable it in Settings.';
    }
    return '$perm was denied. Please allow it to use Bluetooth sharing.';
  }
}
```

---

## 5. Verification Method

### 5.1 Static Analysis & Lint Verification
1. Verify Dart analysis passes on `bt_permissions.dart`:
   ```bash
   dart analyze lib/services/bt_permissions.dart
   ```
2. Verify full Flutter test suite passes without regressions:
   ```bash
   /home/sword/flutter/bin/flutter test
   /home/sword/flutter/bin/flutter test test/bluetooth_service_test.dart
   ```
3. Verify Android Gradle dry-run / build validation:
   ```bash
   cd android && ./gradlew :app:assembleDebug --dry-run
   ```

### 5.2 Independent Manifest Invalidation Conditions
- If `android:requestLegacyExternalStorage="true"` is missing from `<application>`, `EACCES` will occur on Android 10 (API 29).
- If `WRITE_EXTERNAL_STORAGE` retains `maxSdkVersion="28"`, write operations fail on Android 10 (API 29).
- If `allFilesAccessGranted()` does not check `ContextCompat.checkSelfPermission` on API ≤ 29, the app will report full access when storage permission is denied or revoked.
- If `BtPermissions.ensurePermissions()` does not branch on SDK level and continues to request `bluetoothScan`/`bluetoothConnect`/`bluetoothAdvertise` on API ≤ 30, Bluetooth sharing will remain permanently locked and non-functional on Android 9, 10, and 11.
