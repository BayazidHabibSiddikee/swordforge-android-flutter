# R2 Code Quality & Architecture Audit: SwordFM_Android_V1

**Explorer:** Explorer 2 (Architecture & Quality Explorer)  
**Date:** 2026-09-25  
**Scope:** Architecture pattern, state management, concurrency, lifecycle handling, code cleanliness, God classes, dead code, unused resources, deprecated Android APIs, maintainability bottlenecks, and refactoring designs across SwordFM_Android_V1 (Dart & Android Kotlin layers).

---

## Executive Summary

SwordFM_Android_V1 comprises **40,916 lines of code** across Flutter (Dart) and Android native (Kotlin). The audit uncovered critical structural flaws that threaten long-term maintainability, lifecycle stability, and performance:

1. **Monolithic God Classes**: The codebase is dominated by massive monoliths, led by `FileBrowser` (4,351 lines), `DocConverter` (2,612 lines), `PdfReaderScreen` (1,806 lines), `PreviewPanel` (1,630 lines), `MainScreen` (1,450 lines), `LANSharingScreen` (1,283 lines), `CloudBrowserScreen` (1,236 lines), and `MainActivity.kt` (1,179 lines).
2. **Missing Architectural Layers**: The project has completely empty `lib/models/` and `lib/providers/` directories. Domain models (`FileItem`, `NetworkProfile`, `CloudFile`, `SafTree`) are misplaced in utility and service files. There is no Repository layer or Dependency Injection container; UI widgets execute raw I/O, process executions, network requests, and database transactions directly.
3. **Fragile State Management & Lifecycle Violations**:
   - **54 async `setState()` calls lack `mounted` guards**, causing unhandled `FlutterError: setState() called after dispose()` exceptions on navigation.
   - Kotlin native code completely avoids modern Android concurrency (no Coroutines, LiveData, or StateFlow), instead spawning unmanaged Java `Thread`s.
   - `MainActivity.kt` never overrides `onDestroy()`, leaking active socket threads, binary messenger handlers, and static `MethodChannel` instances across configuration changes.
4. **Dead Code & Phantom Implementations**:
   - `BluetoothShareService.kt` (260 lines) is a dead Android Service whose static `methodChannel` is never initialized (`null`), causing all transfer callbacks to silently drop.
   - `BluetoothScreen` (`lib/screens/bluetooth_screen.dart`, 536 lines) is completely unreferenced and unimported.
   - `PdfEngine` (`lib/services/pdf_engine.dart`, 135 lines) relies on Linux CLI tools (`pdftoppm`) and is never imported in `lib/`.
   - `PremiumGate` (`lib/widgets/premium_gate.dart`, 192 lines) is unimported and inactive.
   - ~18 MB of unreferenced compiled JAR binaries (`default-armeabi-v7a.jar`, `default-x86.jar`, `default-x86_64.jar`) sit abandoned in the project root.
5. **Pervasive Code Duplication**:
   - Navigation dispatching via `FileOpenRouter` is duplicated 6 times across screens with conflicting destination screens (`NotepadScreen` vs `TextReaderScreen`).
   - File size formatting (`_formatBytes`/`_formatSize`) is independently re-implemented in 8 separate files.
   - Hardcoded path `/storage/emulated/0` is copy-pasted across 6 files rather than resolved via `AppPaths`.
   - Over 1,000 static references bypass Flutter's `Theme.of(context)` using a global mutable `OneDarkColors` class.

---

## 1. Overall Architecture Pattern & Separation of Concerns

### 1.1 Abandoned Architectural Folders & Model Misplacement
* **File Locations:**
  - `lib/models/` (Empty directory, 0 bytes)
  - `lib/providers/` (Empty directory, 0 bytes)
  - `lib/utils/file_utils.dart:148-185` (`class FileItem`)
  - `lib/services/network_service.dart:15-84` (`class NetworkProfile`, `class RemoteEntry`, `class TransferJob`)
  - `lib/services/google_drive_service.dart:10-38` (`class CloudFile`)
  - `lib/services/saf_service.dart:12-54` (`class SafTree`, `class SafEntry`)
  - `lib/services/archive_service.dart:845-867` (`class ArchiveEntryInfo`, `class ArchiveIntegrityResult`)
* **Flaw Description:**
  The project structure anticipated Clean Architecture by creating `models/` and `providers/` packages, but both were completely abandoned. Core domain entities were instead defined inside procedural utility classes (`FileUtils`) and transport services (`NetworkService`, `GoogleDriveService`). In fact, `DropboxService` (`dropbox_service.dart:8`) and `OpenDriveService` (`opendrive_service.dart:8`) both import `google_drive_service.dart` strictly to access `CloudFile`, introducing bizarre cross-service coupling between unrelated cloud vendors.
* **Impact:**
  Violates package-by-feature and Clean Architecture separation. Increases compilation coupling and makes unit testing entities in isolation difficult.
* **Recommendation:**
  Extract all domain models into dedicated files under `lib/models/`:
  - `lib/models/file_item.dart`
  - `lib/models/network_profile.dart`
  - `lib/models/cloud_file.dart`
  - `lib/models/saf_tree.dart`
  - `lib/models/archive_entry.dart`

```
BEFORE:
lib/models/ (empty)
lib/utils/file_utils.dart  ──> defines FileItem
lib/services/google_drive_service.dart ──> defines CloudFile
lib/services/dropbox_service.dart ──> imports google_drive_service.dart to get CloudFile!

AFTER:
lib/models/
├── file_item.dart
├── cloud_file.dart
├── network_profile.dart
└── saf_tree.dart
```

---

### 1.2 Inverted Filename & Responsibility Coupling
* **File Locations:**
  - `lib/utils/app_paths.dart:7-104` (defines `class StoragePermissions`)
  - `lib/utils/constants.dart:6-60` (defines `class AppPaths`)
* **Flaw Description:**
  The file naming is inverted: `app_paths.dart` does not contain `AppPaths`; it contains Android permission-checking logic (`StoragePermissions`). Conversely, `constants.dart` defines `AppPaths` rather than general constants.
* **Impact:**
  Developer confusion, poor discoverability, and maintenance friction.
* **Recommendation:**
  Rename `lib/utils/app_paths.dart` to `lib/utils/storage_permissions.dart` and move `AppPaths` from `constants.dart` to `lib/utils/app_paths.dart`.

---

### 1.3 Total Lack of Repository Layer & Dependency Injection
* **File Locations:**
  - `lib/widgets/file_browser.dart:180-260`
  - `lib/screens/cloud_browser_screen.dart:40-70`
  - `lib/screens/lan_screen.dart:30-55`
  - `lib/screens/settings_screen.dart:120-140`
* **Flaw Description:**
  There is no Repository layer or Dependency Injection (DI) mechanism (`get_it`, `injectable`, `riverpod`, or Provider locator). Every screen directly instantiates concrete singletons or creates new service instances:
  ```dart
  // lib/screens/bluetooth_screen.dart:18
  final _service = BluetoothShareService();
  // lib/screens/lan_screen.dart:46
  final BluetoothShareService _btService = BluetoothShareService();
  // lib/screens/cloud_browser_screen.dart:40-42
  final GoogleDriveService _gDrive = GoogleDriveService();
  final DropboxService _dropbox = DropboxService();
  final OpenDriveService _openDrive = OpenDriveService();
  ```
  UI widgets perform raw filesystem traversal, execute system processes (`Process.run('df', ...)` in `storage_analysis_screen.dart:46`), and issue REST API calls directly inside widget methods.
* **Impact:**
  Screens cannot be widget-tested without interacting with real local filesystems, network interfaces, and cloud endpoints. Business logic is inextricably intertwined with UI rendering code.
* **Recommendation:**
  Introduce a Repository layer and a centralized service locator (`get_it` or constructor-based DI via Provider):
  - `FileRepository` (abstracts POSIX and SAF operations)
  - `CloudRepository` (abstracts Drive, Dropbox, OpenDrive under a uniform `ICloudService` interface)
  - `SharingRepository` (abstracts HTTP, FTP, and Bluetooth)

---

## 2. State Management, Coroutines, Concurrency & Lifecycle Handling

### 2.1 Unprotected Async `setState()` Calls (54 Identified Instances)
* **File Locations:**
  - `lib/screens/folder_graph_screen.dart:78, 120, 126`
  - `lib/screens/cloud_browser_screen.dart:436, 559`
  - `lib/screens/settings_screen.dart:130, 306, 337`
  - `lib/main.dart:1313`
  - `lib/screens/network_screen.dart:145`
  - `lib/screens/bluetooth_screen.dart:85`
  *(54 total instances detected codebase-wide)*
* **Flaw Description:**
  Widgets perform asynchronous work (`await dir.exists()`, `await for (...)`, `await _gDrive.delete()`, `await AuthService().signOut()`) and subsequently invoke `setState()` without verifying `if (!mounted) return;`.
  For example, in `lib/screens/folder_graph_screen.dart`:
  ```dart
  // Line 117-124
  await walk(startDir, 0);
  _layoutNodes(nodes, edges);

  setState(() {
    _nodes = nodes;
    _edges = edges;
    _isLoading = false;
  });
  ```
* **Impact:**
  If the user exits `FolderGraphScreen` or pops `CloudBrowserScreen` before the async operation completes, Flutter throws:
  `Unhandled Exception: FlutterError (setState() called after dispose(): _FolderGraphScreenState#... was already disposed.)`
  This crashes test suites, litters crash logs in production, and causes state anomalies.
* **Recommendation:**
  Wrap all state mutations following asynchronous gaps with `if (!mounted) return;` or migrate screen state into `ChangeNotifier` / `Cubit` ViewModels that discard events when detached.

---

### 2.2 Synchronous Main-Thread Physics Simulation Freeze
* **File Location:** `lib/screens/folder_graph_screen.dart:150-190`
* **Flaw Description:**
  The `_layoutNodes` method runs a force-directed graph physics simulation directly on the Flutter UI isolate:
  ```dart
  void _layoutNodes(List<GraphNode> nodes, List<GraphEdge> edges) {
    const iterations = 60;
    for (var iter = 0; iter < iterations; iter++) {
      for (var i = 0; i < nodes.length; i++) {
        for (var j = i + 1; j < nodes.length; j++) {
          // O(N^2) repulsion calculations
        }
      }
      for (final edge in edges) {
        // O(E * N) unindexed linear scans for edge vertices
      }
    }
  }
  ```
* **Impact:**
  For a folder hierarchy with 500 folders (N=500, E=499), this executes `60 * (124,750 + 249,500) ≈ 22,455,000` operations synchronously on the UI thread. The UI freezes entirely for several seconds, triggering Android ANR dialogs.
* **Recommendation:**
  1. Offload layout calculation to an isolate via `compute(_layoutNodesAsync, ...)`.
  2. Optimize the edge lookup from O(E * N) to O(1) using a `Map<String, GraphNode>` hash lookup table.
  3. Cap max depth and node count to 100 for interactive rendering.

---

### 2.3 Absence of Coroutines & Unmanaged Threads in Android Native
* **File Location:** `android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt:779-915`
* **Flaw Description:**
  The Android native layer (`MainActivity.kt`) completely bypasses Kotlin Coroutines (`kotlinx.coroutines`), Android Jetpack `Lifecycle`, `ViewModel`, and `LiveData`/`StateFlow`. Concurrency is managed via raw Java `Thread` instances (`Thread()`, `ServerThread : Thread()`, `ConnectThread : Thread()`, `TransferThread : Thread()`, `LinkedBlockingQueue`, `CountDownLatch(1)`, and `Handler(Looper.getMainLooper())`).
  In `ConnectThread` (lines 838-850):
  ```kotlin
  val latch = CountDownLatch(1)
  var sock: BluetoothSocket? = null
  thread {
      try {
          sock = mmSocket
          sock?.connect()
          latch.countDown()
      } catch (e: Exception) {
          latch.countDown()
      }
  }
  latch.await(CONNECT_TIMEOUT_MS, TimeUnit.MILLISECONDS)
  ```
  A thread spawns another unmanaged thread and blocks using a countdown latch inside an activity!
* **Impact:**
  No structured concurrency, no cooperative cancellation, and severe risk of thread exhaustion.

---

### 2.4 Lifecycle Violation: Leaked Threads on Configuration Change
* **File Location:** `android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt:72-1179`
* **Flaw Description:**
  `MainActivity` manages background Bluetooth server and transfer threads (`serverThread`, `connectThread`, `transferThread`), but **`MainActivity` does NOT override `onDestroy()`**!
  The cleanup method `stopAllThreads()` (`MainActivity.kt:765`) is only called when a transfer finishes or errors out; it is never called when the Activity is destroyed by the Android OS.
* **Impact:**
  When the user rotates the device or the OS recreates the activity under memory pressure:
  1. Running threads continue executing in the background.
  2. Inner classes retain implicit references to the destroyed `MainActivity` instance, causing severe Activity Context memory leaks.
  3. Sockets remain open and bound, causing `java.io.IOException: Address already in use` or RFCOMM connection collisions on recreation.
* **Recommendation:**
  1. Override `onDestroy()` in `MainActivity`:
     ```kotlin
     override fun onDestroy() {
         stopAllThreads()
         safBridge = null
         videoActionChannel = null
         super.onDestroy()
     }
     ```
  2. Migrate thread management out of the Activity into a dedicated foreground service or lifecycle-aware CoroutineScope (`lifecycleScope`).

---

### 2.5 Static Leaks of Flutter Engine and BinaryMessenger
* **File Locations:**
  - `android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt:93` (`companion object { var videoActionChannel: MethodChannel? = null }`)
  - `android/app/src/main/kotlin/com/swordfm/swordfm/SafBridge.kt:36` (`companion object { var pendingTreeResult: MethodChannel.Result? = null }`)
  - `android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt:1142` (`class InstallReceiver : BroadcastReceiver() { companion object { var pendingResult: MethodChannel.Result? = null } }`)
  - `android/app/src/main/kotlin/com/swordfm/swordfm/BluetoothShareService.kt:44` (`companion object { @JvmStatic var methodChannel: MethodChannel? = null }`)
* **Flaw Description:**
  `MethodChannel` and `MethodChannel.Result` references are stored as `var`s on static `companion object`s. These objects hold references to Flutter's `DartExecutor`, `BinaryMessenger`, and JNI bindings.
* **Impact:**
  Static variables survive Activity lifecycle transitions. When `MainActivity` is destroyed and recreated, the static references hold onto the old destroyed Flutter engine instance, leaking memory and causing callbacks (`pendingResult?.success()`) to be sent to dead messengers.
* **Recommendation:**
  Eliminate static channel references. Pass channel instances via dependency injection or register them cleanly with `FlutterPlugin` / `ActivityAware` bindings.

---

### 2.6 Synchronous Disk & IPC Streaming on Android UI Thread
* **File Location:** `android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt:614-631`
* **Flaw Description:**
  In `installApks`, `MainActivity` creates a `PackageInstaller.Session` and streams APK files into the session directly on the main UI thread:
  ```kotlin
  val stream = session.openWrite(file.name, 0, file.length())
  FileInputStream(file).use { input ->
      val buffer = ByteArray(65536)
      var n: Int
      while (input.read(buffer).also { n = it } != -1) {
          stream.write(buffer, 0, n)
      }
  }
  session.fsync(stream)
  stream.close()
  ```
* **Impact:**
  For large APKs or multi-hundred-megabyte XAPK bundles, reading from disk and writing to the package installer session blocks the main thread for multiple seconds, triggering an ANR (Application Not Responding) dialog.
* **Recommendation:**
  Execute package streaming inside a background coroutine (`withContext(Dispatchers.IO)`) or `AsyncTask`/`WorkManager` worker.

---

## 3. Code Cleanliness, Anti-patterns, God Classes & Duplicated Logic

### 3.1 The 8 Massive Monoliths (God Classes)

| File Path | LOC | Anti-Pattern | Responsibilities Conflated |
|---|---|---|---|
| `lib/widgets/file_browser.dart` | 4,351 | **God Widget / Monster State** | Filesystem listing, recursive sizing, sorting, navigation stack, multi-select, in-place rename, copy/cut/paste, delete, archive extraction, batch conversion, permissions, context menus, drag-and-drop, media launcher, bookmarks. |
| `lib/services/doc_converter.dart` | 2,612 | **Procedural God Class** | PDF parsing, PDF rendering, DOCX parsing, DOCX generation, Markdown rendering, OCR bridge, image conversions, XLSX extraction, OOXML template strings, test fixtures (`_TestBlobs:2609`). |
| `lib/screens/pdf_reader_screen.dart` | 1,806 | **Monolithic Screen** | PDF rendering, memory cache, pen/highlighter annotation, drawing serialization, bookmarks, regex full-text search, OCR fallback, PDF generation. |
| `lib/widgets/preview_panel.dart` | 1,630 | **Monster Multi-Previewer** | Image preview, video preview, audio preview, document preview, OCR text runner, archive inspection, video controllers. |
| `lib/main.dart` | 1,450 | **Bloated Entrypoint** | App setup, theme provider, navigation drawer, navigation rail, split-screen management, bottom mini-player bar, file intent routing, bookmark management. |
| `lib/screens/lan_screen.dart` | 1,283 | **God Screen** | Web share HTTP server, FTP server, Bluetooth client/server, share root directory picker (`ShareRootPickerScreen`), PIN security, access logs. |
| `lib/screens/cloud_browser_screen.dart` | 1,236 | **Multi-Vendor Monolith** | Google Drive, Dropbox, OpenDrive, point billing, OAuth web redirection, multi-provider breadcrumb navigation. |
| `android/.../MainActivity.kt` | 1,179 | **God Activity** | 6 platform channels, Bluetooth RFCOMM server/client threads, PackageInstaller streaming, SAF bridge, PiP, StorageManager. |

---

### 3.2 Duplicated Logic Audit

#### Finding 3.2.1: 6-Way Duplicated `FileOpenRouter` Navigation Dispatcher
* **File Locations:**
  - `lib/main.dart:305-340`
  - `lib/widgets/file_browser.dart:600-660`
  - `lib/widgets/preview_panel.dart:100-160`
  - `lib/screens/saf_browser_screen.dart:183-240`
  - `lib/screens/search_screen.dart:146-210`
  - `lib/screens/recent_files_screen.dart:316-380`
* **Flaw Description:**
  `FileOpenRouter.resolve(...)` parses file extensions into `FileOpenTargetType`, but each caller implements its own imperative 50-line `switch (target.type)` statement to push screens. 
  Crucially, the duplicated implementations **diverge in behavior**:
  - `file_browser.dart:608`: `case FileOpenTargetType.text:` pushes `NotepadScreen(filePath: item.path)` (editable editor).
  - `preview_panel.dart:146`: `case FileOpenTargetType.text:` pushes `TextReaderScreen(filePath: item.path)` (read-only reader).
  - `main.dart:332`: `case FileOpenTargetType.text:` pushes `TextReaderScreen(filePath: path)`.
* **Impact:**
  Inconsistent UX. Adding a new file type requires updating 6 disparate switch statements across the app.
* **Recommendation:**
  Add a centralized `FileOpenRouter.open(BuildContext context, String path)` method that executes navigation consistently.

---

#### Finding 3.2.2: 8-Way Duplicated Byte Size Formatter
* **File Locations:**
  - `lib/widgets/file_browser.dart:2083` (`_formatBytes`)
  - `lib/screens/cloud_browser_screen.dart:750` (`_formatSize`)
  - `lib/services/web_share_server.dart:1066` (`_formatSize`)
  - `lib/screens/recent_files_screen.dart:412` (`_formatSize`)
  - `lib/screens/storage_analysis_screen.dart:9` (`_formatBytes`)
  - `lib/screens/duplicates_screen.dart:386` (`_formatBytes`)
  - `lib/screens/image_viewer_screen.dart:219` (`_formatSize`)
  - `lib/screens/archive_browser_screen.dart:71` (`_formatBytes`)
* **Flaw Description:**
  The logic for formatting file byte sizes into B, KB, MB, GB, and TB is copied and pasted as private methods in 8 separate files, with subtle differences in decimal formatting.
* **Recommendation:**
  Consolidate into a single utility method: `FileUtils.formatFileSize(int bytes)`.

---

#### Finding 3.2.3: Hardcoded Storage Root `/storage/emulated/0`
* **File Locations:**
  - `lib/widgets/file_browser.dart:2436, 4251`
  - `lib/widgets/convert_dialog.dart:56`
  - `lib/main.dart:1007`
  - `lib/screens/storage_analysis_screen.dart:20, 46`
  - `lib/services/ftp_server_service.dart:18`
* **Flaw Description:**
  The path string `'/storage/emulated/0'` is hardcoded as string literals rather than resolved dynamically via `AppPaths.home`.
* **Impact:**
  Breaks on multi-user Android systems (secondary profiles have `/storage/emulated/10`), work profiles, devices with custom mount points, and desktop Linux/macOS environments.

---

#### Finding 3.2.4: Broken Theme Architecture Bypassing Flutter Theme System
* **File Location:** `lib/theme/theme.dart:12-87`
* **Flaw Description:**
  The application bypasses Flutter's standard `Theme.of(context)` and `ColorScheme` mechanism:
  - Over 1,000 call sites across the codebase directly reference static getters on `OneDarkColors` (`OneDarkColors.bg`, `OneDarkColors.fg`, etc.).
  - `OneDarkColors` internally evaluates a top-level mutable global string `_currentThemeMode` (`theme.dart:45, 84`).
  - To notify widgets of a theme change, `theme.dart:87` exposes an integer counter: `final ValueNotifier<int> themeNotifier = ValueNotifier<int>(0);`, requiring widgets to listen to `themeNotifier.value++`.
* **Impact:**
  Material Design 3 theming is bypassed. System dark mode detection and Material You dynamic color accents (`dynamic_color: ^1.7.0` in `pubspec.yaml`) cannot function properly. Widgets do not automatically update on theme switches unless manually wired to `themeNotifier`.

---

## 4. Dead Code, Unused Resources & Deprecated APIs

### 4.1 Dead Dart Code

#### Finding 4.1.1: Dead `BluetoothScreen` (`lib/screens/bluetooth_screen.dart`)
* **File:** `lib/screens/bluetooth_screen.dart` (536 lines)
* **Evidence:**
  `grep -rn "BluetoothScreen" lib/` yields zero usages outside of its own declaration.
  Per `problems.txt:12`, Bluetooth transfer functionality was copied into `LANSharingScreen` (`lan_screen.dart`), leaving `bluetooth_screen.dart` orphaned.
* **Recommendation:**
  Delete `lib/screens/bluetooth_screen.dart` (-536 lines).

---

#### Finding 4.1.2: Dead Desktop `PdfEngine` (`lib/services/pdf_engine.dart`)
* **File:** `lib/services/pdf_engine.dart` (135 lines)
* **Evidence:**
  `grep -rn "pdf_engine" lib/` yields zero imports across `lib/`.
  The class relies on Linux CLI tools (`_which('pdftoppm')`) which do not exist on Android. It was tested in `test/pdf_engine_render_test.dart` but never wired into `PdfReaderScreen`.
* **Recommendation:**
  Delete `lib/services/pdf_engine.dart` or integrate it conditionally only for desktop targets.

---

#### Finding 4.1.3: Dead `PremiumGate` Widget (`lib/widgets/premium_gate.dart`)
* **File:** `lib/widgets/premium_gate.dart` (192 lines)
* **Evidence:**
  `grep -rn "PremiumGate" lib/` yields zero usages outside `premium_gate.dart`.
  Per `plan.md:103`, premium monetization gating was deferred.
* **Recommendation:**
  Remove or document as an unintegrated stub.

---

#### Finding 4.1.4: Dead Transfer Queue in `NetworkService`
* **File Location:** `lib/services/network_service.dart:629-687`
* **Evidence:**
  Methods `enqueueTransfer(...)`, `cancelTransfer(...)`, `processNext()`, and stream `transferStream` are never called or consumed anywhere in `lib/`.
* **Recommendation:**
  Remove the unused queue methods or implement transfer queue UI.

---

### 4.2 Dead Android Native Code: Phantom `BluetoothShareService.kt`
* **File:** `android/app/src/main/kotlin/com/swordfm/swordfm/BluetoothShareService.kt` (260 lines)
* **Evidence:**
  - `BluetoothShareService.kt:44` declares `@JvmStatic var methodChannel: MethodChannel? = null`.
  - A global grep across `android/` reveals `BluetoothShareService.methodChannel` is **NEVER ASSIGNED**.
  - `MainActivity.kt` never starts `BluetoothShareService` (`startForegroundService` is only called for `VideoForegroundService`).
  - Instead, `MainActivity.kt:779-1050` implements its own duplicate `ServerThread` and `TransferThread` directly inside the Activity!
  - Consequently, `BluetoothShareService.kt` is a 260-line dead Android Service registered in `AndroidManifest.xml` that does nothing. If it were ever started, all event callbacks (`onTransferStarted`, `onTransferProgress`, `onTransferComplete`) would throw `NullPointerException` or be silently dropped because `methodChannel` is `null`.
* **Recommendation:**
  Either delete `BluetoothShareService.kt` and rely on a refactored plugin, or properly move all Bluetooth transfer logic out of `MainActivity.kt` into `BluetoothShareService.kt` and initialize the method channel during service startup.

---

### 4.3 Abandoned Binaries & Scratch Files in Repository Root
* **Prebuilt JAR Binaries (17.8 MB wasted):**
  - `/home/sword/Documents/android/SwordFM_Android_V1/default-armeabi-v7a.jar` (5.5 MB)
  - `/home/sword/Documents/android/SwordFM_Android_V1/default-x86.jar` (5.8 MB)
  - `/home/sword/Documents/android/SwordFM_Android_V1/default-x86_64.jar` (6.5 MB)
  *Zero references in any Gradle or Dart file.*
* **Scratch & Debug Files:**
  - `fix_bottom_nav.sh` (one-off sed script)
  - `help.txt` (CLI resume token)
  - `path.md` (scratch dev notes)
* **Recommendation:**
  Delete the 3 JAR files and scratch files from the repository root (-18 MB).

---

### 4.4 Deprecated Android APIs & Manifest Inconsistencies

1. **`BluetoothAdapter.getDefaultAdapter()`**
   - **Locations:** `MainActivity.kt:352`, `BluetoothShareService.kt:100`
   - **Deprecation:** Deprecated in Android 12 (API 31). Should use `(context.getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager).adapter`.
2. **`Environment.getExternalStoragePublicDirectory(...)`**
   - **Location:** `MainActivity.kt:945`
   - **Deprecation:** Deprecated since Android 10 (API 29). On Android 10+, apps should use scoped storage media collections or `Context.getExternalFilesDir()`.
3. **`Environment.getExternalStorageDirectory()`**
   - **Location:** `MainActivity.kt:502`
   - **Deprecation:** Deprecated since Android 10 (API 29).
4. **`stopForeground(true)`**
   - **Location:** `VideoForegroundService.kt:35`
   - **Deprecation:** Deprecated since Android 13 (API 33). Should use `stopForeground(STOP_FOREGROUND_REMOVE)`.
5. **`intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)`**
   - **Location:** `MainActivity.kt:1149`
   - **Deprecation:** Deprecated in Android 13 (API 33). Should use `intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)`.
6. **Nonexistent Manifest Permission**
   - **Location:** `AndroidManifest.xml:40`
   - `<uses-permission android:name="android.permission.FOREGROUND_SERVICE_BLUETOOTH" />`
   - `FOREGROUND_SERVICE_BLUETOOTH` does not exist in the Android SDK. The official Android 14 type for Bluetooth is `android.permission.FOREGROUND_SERVICE_CONNECTED_DEVICE`.

---

## 5. Maintainability Bottlenecks & Concrete Refactoring Proposals

### 5.1 Refactoring Proposal 1: Decompose `FileBrowser` (4,351 LOC)

#### Current Architecture (Anti-pattern)
`_FileBrowserState` manages UI rendering, async directory traversal, recursive folder size calculations, selection states, marking, in-place editing, clipboard copy/cut, file deletion, and direct navigation.

#### Proposed Target Architecture
Decompose into 4 focused, single-responsibility modules:
1. **`FileBrowserViewModel` (`ChangeNotifier`)**: Holds current path, file list, selection set, clipboard info, and view mode.
2. **`FileOperationsCoordinator`**: Handles copy, move, rename, delete, and permission mutations via `FileRepository`.
3. **`FileListView` / `FileGridView`**: Pure presentation widgets rendering items.
4. **`FileContextMenu`**: Pure widget building context action sheets.

```dart
// PROPOSED ARCHITECTURE: lib/widgets/file_browser/file_browser_view_model.dart
class FileBrowserViewModel extends ChangeNotifier {
  final FileRepository _repository;
  
  String _currentPath = AppPaths.home;
  List<FileItem> _items = [];
  final Set<String> _selectedPaths = {};
  bool _isLoading = false;
  
  String get currentPath => _currentPath;
  List<FileItem> get items => List.unmodifiable(_items);
  bool get isLoading => _isLoading;
  Set<String> get selectedPaths => Set.unmodifiable(_selectedPaths);

  FileBrowserViewModel(this._repository);

  Future<void> loadDirectory(String path) async {
    _isLoading = true;
    _currentPath = path;
    notifyListeners();
    try {
      _items = await _repository.listDirectory(path);
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  void toggleSelection(String path) {
    if (_selectedPaths.contains(path)) {
      _selectedPaths.remove(path);
    } else {
      _selectedPaths.add(path);
    }
    notifyListeners();
  }
}
```

---

### 5.2 Refactoring Proposal 2: Decompose `MainActivity.kt` (1,179 LOC)

#### Current Architecture (Anti-pattern)
`MainActivity` implements `MethodChannel.MethodCallHandler` directly and hosts all platform channel handlers, thread pools, PackageInstaller I/O, and SAF bridge logic.

#### Proposed Target Architecture
`MainActivity` retains only Flutter engine configuration and delegates each domain to a dedicated Plugin/Bridge handler:
- `MainActivity.kt` (<100 LOC) — Activity lifecycle and plugin registration.
- `BluetoothChannelHandler.kt` — RFCOMM connection and transfer coroutines.
- `PackageInstallerChannelHandler.kt` — Package installation via background coroutines.
- `SafBridge.kt` — Storage Access Framework tree picker.
- `StorageVolumesChannelHandler.kt` — Storage volume queries.

```kotlin
// PROPOSED ARCHITECTURE: android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt
class MainActivity : AudioServiceActivity() {
    private var bluetoothHandler: BluetoothChannelHandler? = null
    private var installerHandler: PackageInstallerChannelHandler? = null
    private var safBridge: SafBridge? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        bluetoothHandler = BluetoothChannelHandler(this, messenger)
        installerHandler = PackageInstallerChannelHandler(this, messenger)
        safBridge = SafBridge(this, messenger)
    }

    override fun onDestroy() {
        bluetoothHandler?.dispose()
        installerHandler?.dispose()
        safBridge?.dispose()
        super.onDestroy()
    }
}
```

---

### 5.3 Refactoring Proposal 3: Centralized Navigation via `FileOpenRouter`

#### Current Architecture (Anti-pattern)
6 files duplicate the 50-line `switch (target.type)` navigation block with conflicting behaviors.

#### Proposed Target Architecture
Add a static `openFile` coordinator to `FileOpenRouter`:

```dart
// PROPOSED ARCHITECTURE: lib/services/file_open_router.dart
class FileOpenRouter {
  // ... existing resolution logic ...

  static Future<void> openFile(BuildContext context, String path) async {
    final target = resolve(path);
    WidgetService.addRecentFile(path);

    switch (target.type) {
      case FileOpenTargetType.video:
        Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => VideoPlayerScreen(filePath: path),
        ));
        break;
      case FileOpenTargetType.audio:
        Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => MusicPlayerScreen(filePath: path),
        ));
        break;
      case FileOpenTargetType.pdf:
        Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => PdfReaderScreen(filePath: path),
        ));
        break;
      case FileOpenTargetType.docx:
        Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => DocxReaderScreen(filePath: path),
        ));
        break;
      case FileOpenTargetType.text:
        Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => NotepadScreen(filePath: path),
        ));
        break;
      case FileOpenTargetType.image:
        Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => ImageViewerScreen(filePath: path),
        ));
        break;
      case FileOpenTargetType.epub:
        Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => EpubReaderScreen(filePath: path),
        ));
        break;
      case FileOpenTargetType.comicBook:
        Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => CbzReaderScreen(filePath: path),
        ));
        break;
      case FileOpenTargetType.spreadsheet:
        Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => SpreadsheetViewerScreen(filePath: path),
        ));
        break;
      case FileOpenTargetType.pptxOutline:
        Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => PptxViewerScreen(filePath: path),
        ));
        break;
      case FileOpenTargetType.archive:
      case FileOpenTargetType.external:
      case FileOpenTargetType.unsupported:
        await OpenFile.open(path);
        break;
    }
  }
}
```

---

## 6. Actionable Refactoring Roadmap

| Phase | Priority | Action Items | Impact / Savings |
|---|---|---|---|
| **Phase 1: Cleanup & Dead Code Removal** | **P0** | 1. Delete `lib/screens/bluetooth_screen.dart` (-536 LOC)<br>2. Delete `lib/services/pdf_engine.dart` (-135 LOC)<br>3. Delete `lib/widgets/premium_gate.dart` (-192 LOC)<br>4. Delete 3 unused JAR files in root (-17.8 MB disk)<br>5. Delete `fix_bottom_nav.sh`, `help.txt`, `path.md`<br>6. Remove unused permissions in `AndroidManifest.xml` | Immediate cleanup of ~1,000 LOC dead code and 18 MB repo bloat. |
| **Phase 2: Lifecycle & Crash Hardening** | **P0** | 1. Add `if (!mounted) return;` to all 54 async `setState()` sites<br>2. Add `onDestroy()` in `MainActivity.kt` and call `stopAllThreads()`<br>3. Move `PackageInstaller` byte streaming to background thread (`Dispatchers.IO`)<br>4. Offload `FolderGraphScreen` layout algorithm to `compute()` | Eliminates runtime crash vectors, ANRs, and memory leaks. |
| **Phase 3: Domain Entity & Model Realignment** | **P1** | 1. Move `FileItem` from `utils/file_utils.dart` to `models/file_item.dart`<br>2. Move `NetworkProfile` from `services/network_service.dart` to `models/network_profile.dart`<br>3. Move `CloudFile` from `services/google_drive_service.dart` to `models/cloud_file.dart`<br>4. Rename `utils/app_paths.dart` to `utils/storage_permissions.dart` | Populates empty `lib/models/` and eliminates circular service imports. |
| **Phase 4: Navigation & Utility Deduplication** | **P1** | 1. Unify `FileOpenRouter.open(context, path)` across all 6 call sites<br>2. Consolidate 8 copies of `_formatBytes` into `FileUtils.formatFileSize`<br>3. Replace all hardcoded `'/storage/emulated/0'` with `AppPaths.home`<br>4. Consolidate `MainActivity.kt` Bluetooth server vs `BluetoothShareService.kt` | Eliminates ~500 lines of duplicated code and fixes behavioral divergence. |
| **Phase 5: God Class Decomposition** | **P2** | 1. Extract `FileBrowserViewModel` out of `file_browser.dart`<br>2. Decompose `MainActivity.kt` into modular channel handlers<br>3. Decompose `preview_panel.dart` into modular preview tiles<br>4. Migrate `OneDarkColors` to standard `ThemeData` / `ColorScheme` | Dramatic improvement in maintainability, testability, and modularity. |

---

*Report compiled by Explorer 2 (Architecture & Quality Explorer).*
