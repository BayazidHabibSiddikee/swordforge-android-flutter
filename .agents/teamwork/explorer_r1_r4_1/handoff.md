# Handoff Report: Native Android Security (R1) & Manifest/Crash (R4) Analysis

- **Agent**: `explorer_r1_r4_1` (Native Android Security & Manifest Explorer)
- **Date**: 2026-09-25T09:36:00Z
- **Target Files**:
  - `android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt`
  - `android/app/src/main/kotlin/com/swordfm/swordfm/BluetoothShareService.kt`
  - `android/app/src/main/AndroidManifest.xml`

---

## 1. Observation

### 1.1 SEC-01: Intent Caching Path Traversal in `MainActivity.kt`
In `android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt`, lines 284–313:
```kotlin
284:         // Copy to app-internal cache so Flutter can read it by path
285:         thread {
286:             try {
287:                 val inputStream = contentResolver.openInputStream(uri) ?: return@thread
288:                 val fileName = getFileName(uri) ?: "opened_file"
289:                 val cacheFile = File(cacheDir, "opened/$fileName")
290:                 cacheFile.parentFile?.mkdirs()
291:                 inputStream.use { input ->
292:                     cacheFile.outputStream().use { output ->
293:                         input.copyTo(output)
294:                     }
295:                 }
296:                 val path = cacheFile.absolutePath
297:                 runOnMain {
298:                     fileIntentsChannel?.invokeMethod("onFileOpened", mapOf(
299:                         "path" to path,
300:                         "mimeType" to (contentResolver.getType(uri) ?: ""),
301:                         "fileName" to fileName,
302:                     ))
303:                 }
```
And `getFileName(uri)` at lines 315–328:
```kotlin
315:     private fun getFileName(uri: Uri): String? {
316:         var name: String? = null
317:         if (uri.scheme == "content") {
318:             val cursor = contentResolver.query(uri, null, null, null, null)
319:             cursor?.use {
320:                 if (it.moveToFirst()) {
321:                     val idx = it.getColumnIndex(android.provider.OpenableColumns.DISPLAY_NAME)
322:                     if (idx >= 0) name = it.getString(idx)
323:                 }
324:             }
325:         }
326:         if (name == null) name = uri.lastPathSegment
327:         return name
328:     }
```
- Line 288 retrieves `fileName` directly from `OpenableColumns.DISPLAY_NAME` or `uri.lastPathSegment`.
- Line 289 constructs `File(cacheDir, "opened/$fileName")` without sanitization.
- No directory separators (`/`, `\`) or traversal elements (`..`) are stripped.
- No canonical containment check verifies that `cacheFile.canonicalPath` resides within `File(cacheDir, "opened").canonicalPath`.

### 1.2 SEC-02: Bluetooth RFCOMM Reception Path Traversal
#### A. In `MainActivity.kt` lines 930–960:
```kotlin
933:                     val metaJson = JSONObject(String(metaBuffer, Charsets.UTF_8))
934:                     val fileLength = metaJson.getLong("size")
935:                     val filename = metaJson.getString("filename")
...
944:                     // Setup saving file in Download directory
945:                     val downloadFolder = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "SwordFM")
946:                     if (!downloadFolder.exists()) {
947:                         downloadFolder.mkdirs()
948:                     }
949:                     // Handle filename collision: append (1), (2), etc.
950:                     var outputFile = File(downloadFolder, filename)
951:                     var collisionCounter = 1
952:                     while (outputFile.exists()) {
953:                         val baseName = filename.substringBeforeLast('.')
954:                         val ext = filename.substringAfterLast('.', "")
955:                         val newFilename = if (ext.isEmpty()) "$filename ($collisionCounter)" else "$baseName ($collisionCounter).$ext"
956:                         outputFile = File(downloadFolder, newFilename)
957:                         collisionCounter++
958:                     }
959:                     val fileOutputStream = FileOutputStream(outputFile)
```

#### B. In `BluetoothShareService.kt` lines 166–191:
```kotlin
166:             val metaJson = JSONObject(String(metaBuf, Charsets.UTF_8))
167:             val filename = metaJson.getString("filename")
168:             val fileSize = metaJson.getLong("size")
...
176:             val downloadDir = File(
177:                 android.os.Environment.getExternalStoragePublicDirectory(android.os.Environment.DIRECTORY_DOWNLOADS),
178:                 "SwordFM"
179:             )
180:             if (!downloadDir.exists()) downloadDir.mkdirs()
181:             var outFile = File(downloadDir, filename)
182:             var counter = 1
183:             while (outFile.exists()) {
184:                 val base = filename.substringBeforeLast('.')
185:                 val ext = filename.substringAfterLast('.', "")
186:                 val newFilename = if (ext.isEmpty()) "$filename ($counter)" else "$base ($counter).$ext"
187:                 outFile = File(downloadDir, newFilename)
188:                 counter++
189:             }
190: 
191:             val fos = FileOutputStream(outFile)
```
- In both files, `filename` is parsed directly from incoming untrusted JSON: `metaJson.getString("filename")`.
- `outputFile` / `outFile` is instantiated as `File(downloadFolder, filename)`.
- If `filename` contains `../../secrets.xml`, the collision handling preserves the traversal prefix, and `FileOutputStream` writes directly outside `Download/SwordFM`.
- Neither file validates that the target file's canonical path begins with the canonical directory path.

### 1.3 PERM-04: Android 14 `shortService` Force-Kill in `AndroidManifest.xml`
In `android/app/src/main/AndroidManifest.xml` lines 191–196:
```xml
191:         <!-- Foreground service for Bluetooth file receiving -->
192:         <service
193:             android:name=".BluetoothShareService"
194:             android:enabled="true"
195:             android:exported="false"
196:             android:foregroundServiceType="connectedDevice|shortService" />
```
- Android 14 (API 34) enforces a hard 3-minute timeout on `shortService`. If the service is not stopped within 3 minutes, Android throws a runtime `ForegroundServiceTimeoutException` / kills the service.
- Permission `FOREGROUND_SERVICE_CONNECTED_DEVICE` is already declared at line 39 of `AndroidManifest.xml`:
```xml
39:     <uses-permission android:name="android.permission.FOREGROUND_SERVICE_CONNECTED_DEVICE" />
```

### 1.4 ARCH-01: Non-Existent `AuthActivity` in `AndroidManifest.xml`
In `android/app/src/main/AndroidManifest.xml` lines 228–240:
```xml
228:         <!-- Dropbox OAuth callback -->
229:         <activity
230:             android:name="com.dropbox.core.android.AuthActivity"
231:             android:configChanges="orientation|keyboard"
232:             android:launchMode="singleTask"
233:             android:exported="true">
234:             <intent-filter>
235:                 <action android:name="android.intent.action.VIEW" />
236:                 <category android:name="android.intent.category.DEFAULT" />
237:                 <category android:name="android.intent.category.BROWSABLE" />
238:                 <data android:scheme="storagesfm" android:host="dropbox-callback" />
239:             </intent-filter>
240:         </activity>
```
- Class `com.dropbox.core.android.AuthActivity` does not exist in the project or dependencies (SwordFM implements custom REST OAuth via `Dio` in `lib/services/dropbox_service.dart`).
- An incoming redirect to `storagesfm://dropbox-callback` crashes the application with `ClassNotFoundException` / `ActivityNotFoundException`.
- `MainActivity.kt` lines 570–581 already implements the handler for `storagesfm://dropbox-callback` via `onNewIntent`:
```kotlin
570:     override fun onNewIntent(intent: Intent) {
571:         super.onNewIntent(intent)
572:         // Handle file-open intents (PDF, DOCX, etc.) forwarded while app is running
573:         handleOpenIntent(intent)
574:         val uri = intent.data ?: return
575:         if (uri.scheme == "storagesfm" && (uri.host == "dropbox-callback" || uri.host == "opendrive-callback")) {
576:             // Use the dedicated cloud channel so MainActivity keeps its
577:             // existing bluetooth-channel focus for file-picker calls.
578:             MethodChannel(flutterEngine!!.dartExecutor.binaryMessenger, "com.swordfm/cloud")
579:                 .invokeMethod("onOAuthRedirect", mapOf("uri" to uri.toString()))
580:         }
581:     }
```
- In `MainActivity.kt` line 269–288, `handleOpenIntent` attempts to open `intent.data` with `contentResolver.openInputStream(uri)`, which throws an error if given `storagesfm://` scheme URIs.

---

## 2. Logic Chain

1. **Arbitrary File Overwrite Mechanism (SEC-01)**:
   - When an external app sends an Intent (`ACTION_VIEW` or `ACTION_SEND`), `MainActivity.handleOpenIntent` extracts the display name from the ContentResolver cursor without validating or sanitizing it.
   - The string is directly interpolated into `File(cacheDir, "opened/$fileName")`.
   - By supplying a malicious name like `../../secrets.xml` or `../../../../data/data/com.swordfm.swordfm/shared_prefs/prefs.xml`, the relative path ascends out of the `cache/opened/` directory.
   - The subsequent `inputStream.copyTo(output)` writes caller-controlled data into whatever destination file was traversed to within the app sandbox.
   - **Remediation**:
     - Extract the base name via `File(normalized).name`, stripping all `/` and `\` separators and `\u0000` null bytes.
     - Reject empty, blank, `.`, and `..` names, falling back to a safe default name (`opened_file`).
     - Resolve the canonical paths of both the target folder (`targetDir = File(cacheDir, "opened").canonicalFile`) and the destination file (`cacheFile = File(targetDir, safeFileName).canonicalFile`).
     - Enforce `cacheFile.path.startsWith(targetDir.path + File.separator)`. If not satisfied, throw `SecurityException`.
     - Pass the sanitized name to Flutter so the UI reflects the safe file name.

2. **Bluetooth Arbitrary File Write (SEC-02)**:
   - Untrusted remote Bluetooth peers craft a JSON header with arbitrary `"filename"` values (e.g. `../../secrets.xml`).
   - Both `MainActivity.kt` (lines 950–958) and `BluetoothShareService.kt` (lines 181–189) instantiate `File(downloadFolder, filename)` and stream raw bytes from the RFCOMM socket into this file.
   - The collision loop appends `(1)` to `baseName`, which still includes `../../`, retaining traversal.
   - The remote peer can overwrite arbitrary files on external storage or user shared storage.
   - **Remediation**:
     - Apply identical sanitization to `filename`: strip separators, extract base name, fallback on empty/dot-dot to a timestamped default name.
     - Enforce canonical containment within `downloadFolder.canonicalFile`.
     - Run collision checks exclusively on the sanitized filename (`safeFilename (counter).ext`).
     - Invalidate/delete any file and abort transfer if a path traversal attempt is detected.

3. **Android 14 Bluetooth Transfer Crash (PERM-04)**:
   - Android 14 enforces a 180-second hard limit on foreground services with `foregroundServiceType="shortService"`.
   - `BluetoothShareService` declared both `connectedDevice` and `shortService`.
   - The service receives file streams over Bluetooth RFCOMM, which regularly takes longer than 3 minutes for media files or batch transfers.
   - Android 14 terminates the service, interrupting transfers and corrupting files.
   - Removing `shortService` leaves `foregroundServiceType="connectedDevice"`, which is permitted for long-running Bluetooth device operations and avoids the 3-minute hard kill.

4. **Missing Activity & OAuth Callback Delivery (ARCH-01)**:
   - `AndroidManifest.xml` declares `com.dropbox.core.android.AuthActivity` to catch `storagesfm://dropbox-callback`.
   - Because no such class is packaged in the APK, invoking the callback URL triggers a fatal `ClassNotFoundException`.
   - Moving the `<intent-filter>` for `storagesfm://dropbox-callback` (and `storagesfm://opendrive-callback`) under `.MainActivity` ensures Android delivers the callback to `.MainActivity.onNewIntent()`.
   - `MainActivity.kt` already contains the code to relay the redirect URI to Dart via `MethodChannel("com.swordfm/cloud").invokeMethod("onOAuthRedirect", ...)`.
   - Adding a guard in `handleOpenIntent` (`if (uri.scheme == "storagesfm") return`) ensures `handleOpenIntent` does not attempt to read the OAuth URI as a content stream.

---

## 3. Caveats

- **No Caveats** regarding the core vulnerabilities: both SEC-01 and SEC-02 represent verified path traversal vectors, PERM-04 is a known Android 14 foreground service constraint, and ARCH-01 is a verified missing class reference.
- **Dart OAuth Listener**: `onOAuthRedirect` is dispatched by native Kotlin over `"com.swordfm/cloud"`. The Flutter side (`lib/services/dropbox_service.dart`) handles OAuth tokens via direct REST callbacks (`handleRedirect`). Relocating the intent filter into `.MainActivity` delivers the intent to the running app.

---

## 4. Conclusion & Concrete Implementation Specification

The Worker agent should apply the following precise modifications:

### 4.1 Fix SEC-01 & SEC-02 in `android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt`

#### Add Sanitization Utility Function:
Add this private helper method to `MainActivity`:
```kotlin
    /**
     * Sanitizes an incoming raw filename to prevent directory traversal attacks (SEC-01 & SEC-02).
     * Strips directory separators, normalizes backslashes, removes null bytes, and ensures
     * only the pure terminal filename is retained.
     */
    private fun sanitizeFileName(rawName: String?, fallback: String = "file"): String {
        if (rawName.isNullOrBlank()) return fallback
        // Normalize backslashes to forward slashes and strip null bytes
        val normalized = rawName.replace('\\', '/').replace("\u0000", "")
        // Extract terminal file name component
        val baseName = File(normalized).name.trim()
        return if (baseName.isEmpty() || baseName == "." || baseName == "..") {
            fallback
        } else {
            baseName
        }
    }
```

#### Update `handleOpenIntent` (lines ~264–313):
```kotlin
    private fun handleOpenIntent(intent: Intent?) {
        if (intent == null) return
        val action = intent.action
        val uri = intent.data ?: intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)?.data
        if (uri == null) return
        if (action != Intent.ACTION_VIEW && action != Intent.ACTION_SEND) return

        // Ignore cloud OAuth redirects (handled in onNewIntent / cloud channel)
        if (uri.scheme == "storagesfm") return

        // swordfm://open?path=<encoded-path> — deep link from QR code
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

        // Copy to app-internal cache so Flutter can read it by path
        thread {
            try {
                val inputStream = contentResolver.openInputStream(uri) ?: return@thread
                val rawFileName = getFileName(uri) ?: "opened_file"
                val safeFileName = sanitizeFileName(rawFileName, fallback = "opened_file")

                val targetDir = File(cacheDir, "opened").canonicalFile
                if (!targetDir.exists()) {
                    targetDir.mkdirs()
                }

                val cacheFile = File(targetDir, safeFileName).canonicalFile

                // Enforce canonical containment strictly within cacheDir/opened
                val targetPath = targetDir.path
                val targetPrefix = if (targetPath.endsWith(File.separator)) targetPath else targetPath + File.separator
                if (!cacheFile.path.startsWith(targetPrefix)) {
                    throw SecurityException("Path traversal attempt detected in filename: $rawFileName")
                }

                inputStream.use { input ->
                    cacheFile.outputStream().use { output ->
                        input.copyTo(output)
                    }
                }
                val path = cacheFile.absolutePath
                runOnMain {
                    fileIntentsChannel?.invokeMethod("onFileOpened", mapOf(
                        "path" to path,
                        "mimeType" to (contentResolver.getType(uri) ?: ""),
                        "fileName" to safeFileName,
                    ))
                }
            } catch (e: Exception) {
                runOnMain {
                    fileIntentsChannel?.invokeMethod("onFileOpened", mapOf(
                        "path" to "",
                        "error" to e.message,
                    ))
                }
            }
        }
    }
```

#### Update `TransferThread.run()` in `MainActivity.kt` (lines ~935–965):
```kotlin
                    val rawFilename = metaJson.getString("filename")
                    val safeFilename = sanitizeFileName(rawFilename, fallback = "bt_received_${System.currentTimeMillis()}")
                    // Optional SHA-256 checksum (see frame-format comment at top).
                    // Absent with legacy peers → verification is skipped, file still accepted.
                    val expectedChecksum = if (metaJson.has("checksum")) metaJson.getString("checksum").lowercase() else null

                    runOnMain {
                        methodChannel?.invokeMethod("onTransferStarted", mapOf("filename" to safeFilename, "isSending" to false))
                    }

                    // Setup saving file in Download directory
                    val downloadFolder = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "SwordFM").canonicalFile
                    if (!downloadFolder.exists()) {
                        downloadFolder.mkdirs()
                    }

                    // Handle filename collision safely on the sanitized name
                    var outputFile = File(downloadFolder, safeFilename).canonicalFile
                    var collisionCounter = 1
                    while (outputFile.exists()) {
                        val baseName = safeFilename.substringBeforeLast('.')
                        val ext = safeFilename.substringAfterLast('.', "")
                        val newFilename = if (ext.isEmpty() || ext == safeFilename) "$safeFilename ($collisionCounter)" else "$baseName ($collisionCounter).$ext"
                        outputFile = File(downloadFolder, newFilename).canonicalFile
                        collisionCounter++
                    }

                    // Enforce canonical containment strictly within downloadFolder
                    val folderPath = downloadFolder.path
                    val folderPrefix = if (folderPath.endsWith(File.separator)) folderPath else folderPath + File.separator
                    if (!outputFile.path.startsWith(folderPrefix)) {
                        throw SecurityException("Path traversal attempt detected in filename: $rawFilename")
                    }

                    val fileOutputStream = FileOutputStream(outputFile)
```

Also update progress reporting and error reporting inside `TransferThread` to use `safeFilename`:
```kotlin
                            val progressArgs = mapOf(
                                "filename" to safeFilename,
                                "bytesTransferred" to totalBytesReceived,
                                "totalBytes" to fileLength,
                                "isSending" to false
                            )
```
And on checksum mismatch:
```kotlin
                                methodChannel?.invokeMethod("onTransferError", mapOf(
                                    "message" to "Checksum mismatch for $safeFilename — file deleted"
                                ))
```

---

### 4.2 Fix SEC-02 in `android/app/src/main/kotlin/com/swordfm/swordfm/BluetoothShareService.kt`

#### Add Sanitization Utility Function:
Add to `BluetoothShareService.kt` (or within `TransferWorker`):
```kotlin
    private fun sanitizeFileName(rawName: String?, fallback: String = "bt_file"): String {
        if (rawName.isNullOrBlank()) return fallback
        val normalized = rawName.replace('\\', '/').replace("\u0000", "")
        val baseName = File(normalized).name.trim()
        return if (baseName.isEmpty() || baseName == "." || baseName == "..") {
            fallback
        } else {
            baseName
        }
    }
```

#### Update `TransferWorker.run()` (lines ~166–191):
```kotlin
            val metaJson = JSONObject(String(metaBuf, Charsets.UTF_8))
            val rawFilename = metaJson.getString("filename")
            val safeFilename = sanitizeFileName(rawFilename, fallback = "bt_received_${System.currentTimeMillis()}")
            val fileSize = metaJson.getLong("size")
            // Optional SHA-256 checksum (absent with legacy peers → skip verification).
            val expectedChecksum = if (metaJson.has("checksum")) metaJson.getString("checksum").lowercase() else null

            mainHandler.post {
                BluetoothShareService.methodChannel?.invokeMethod("onTransferStarted", mapOf("filename" to safeFilename, "isSending" to false))
            }

            val downloadDir = File(
                android.os.Environment.getExternalStoragePublicDirectory(android.os.Environment.DIRECTORY_DOWNLOADS),
                "SwordFM"
            ).canonicalFile
            if (!downloadDir.exists()) downloadDir.mkdirs()

            var outFile = File(downloadDir, safeFilename).canonicalFile
            var counter = 1
            while (outFile.exists()) {
                val base = safeFilename.substringBeforeLast('.')
                val ext = safeFilename.substringAfterLast('.', "")
                val newFilename = if (ext.isEmpty() || ext == safeFilename) "$safeFilename ($counter)" else "$base ($counter).$ext"
                outFile = File(downloadDir, newFilename).canonicalFile
                counter++
            }

            // Enforce canonical containment strictly within downloadDir
            val dirPath = downloadDir.path
            val dirPrefix = if (dirPath.endsWith(File.separator)) dirPath else dirPath + File.separator
            if (!outFile.path.startsWith(dirPrefix)) {
                throw SecurityException("Path traversal attempt detected in filename: $rawFilename")
            }

            val fos = FileOutputStream(outFile)
```
And update `onTransferProgress` and error reporting:
```kotlin
                    mainHandler.post {
                        BluetoothShareService.methodChannel?.invokeMethod("onTransferProgress", mapOf(
                            "filename" to safeFilename, "bytesTransferred" to totalRead,
                            "totalBytes" to fileSize, "isSending" to false
                        ))
                    }
```
```kotlin
                    mainHandler.post {
                        BluetoothShareService.methodChannel?.invokeMethod("onTransferError", mapOf(
                            "message" to "Checksum mismatch for $safeFilename — file deleted"
                        ))
                        BluetoothShareService.methodChannel?.invokeMethod("onDisconnected", null)
                    }
```

---

### 4.3 Fix PERM-04 & ARCH-01 in `android/app/src/main/AndroidManifest.xml`

#### 1. Fix `BluetoothShareService` declaration (lines ~191–196):
Remove `|shortService`:
```xml
        <!-- Foreground service for Bluetooth file receiving -->
        <service
            android:name=".BluetoothShareService"
            android:enabled="true"
            android:exported="false"
            android:foregroundServiceType="connectedDevice" />
```

#### 2. Relocate OAuth Callback Intent Filters into `MainActivity` (inside `<activity android:name="com.swordfm.swordfm.MainActivity" ...>`):
Place after the `swordfm://` deep link intent-filter (around line 188):
```xml
            <!-- Cloud storage OAuth callback (Dropbox, OpenDrive) -->
            <intent-filter>
                <action android:name="android.intent.action.VIEW" />
                <category android:name="android.intent.category.DEFAULT" />
                <category android:name="android.intent.category.BROWSABLE" />
                <data android:scheme="storagesfm" android:host="dropbox-callback" />
            </intent-filter>
            <intent-filter>
                <action android:name="android.intent.action.VIEW" />
                <category android:name="android.intent.category.DEFAULT" />
                <category android:name="android.intent.category.BROWSABLE" />
                <data android:scheme="storagesfm" android:host="opendrive-callback" />
            </intent-filter>
```

#### 3. Remove non-existent `com.dropbox.core.android.AuthActivity`:
Delete lines 228–240:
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

---

## 5. Verification Method

### 5.1 Verification Commands
1. **Manifest & Android Build Verification**:
   ```bash
   JAVA_HOME=/usr/lib/jvm/java-17-openjdk ./android/gradlew -p android assembleDebug --dry-run
   ```
   *Expected result*: `BUILD SUCCESSFUL` without manifest merge errors or missing activity warnings.
2. **Flutter Test Suite**:
   ```bash
   /home/sword/flutter/bin/flutter test
   ```
   *Expected result*: Dart unit and widget tests run cleanly.

### 5.2 Adversarial Verification of Security Fixes
1. **Payload Test for SEC-01 & SEC-02**:
   - Provide raw filenames:
     - `../../secrets.xml`
     - `..\\..\\secrets.xml`
     - `/data/user/0/com.swordfm.swordfm/shared_prefs/vulnerable.xml`
     - `..`
     - `.`
     - `opened/../../../evil.dex`
   - Invalidation condition: If any file is created outside `cacheDir/opened/` (for SEC-01) or outside `Download/SwordFM/` (for SEC-02), the test FAILS.
   - Acceptance condition: The payload `../../secrets.xml` is sanitized to `secrets.xml` and saved strictly inside `Download/SwordFM/secrets.xml` or `cacheDir/opened/secrets.xml`.

2. **Android 14 Manifest Verification (PERM-04)**:
   - Check `grep -n "shortService" android/app/src/main/AndroidManifest.xml`
   - Invalidation condition: Any match for `shortService` fails verification.
   - Match condition: `foregroundServiceType="connectedDevice"` is present.

3. **Dropbox Activity Verification (ARCH-01)**:
   - Check `grep -n "AuthActivity" android/app/src/main/AndroidManifest.xml`
   - Invalidation condition: Any match for `AuthActivity` fails verification.
   - Check `grep -n "storagesfm" android/app/src/main/AndroidManifest.xml`
   - Match condition: Intent filters are located inside `.MainActivity`.
