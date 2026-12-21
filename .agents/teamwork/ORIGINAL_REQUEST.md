# Original User Request

## Initial Request — 2026-09-25T03:34:44Z

# Teamwork Project Prompt — Draft

> Status: Launched
> Goal: Craft prompt → get user approval → delegate to teamwork_preview
> Requested team: Full team (deep, multi-perspective audit)

Conduct a comprehensive code review of the SwordFM_Android_V1 codebase, focusing on functional correctness, code quality, and secure file handling.

Working directory: /home/sword/Documents/android/SwordFM_Android_V1
Integrity mode: development

## Requirements

### R1. Functional Correctness & Edge Cases
Audit the application for logic bugs, unhandled edge cases, and crash potential. Pay special attention to the newly fixed components (video player dragging, document conversion output locations, and UI layouts). 

### R2. Code Quality & Architecture
Review the overall architecture, state management, and code cleanliness. Identify refactoring opportunities, dead code, and maintainability issues.

### R3. Security, Permissions & Safe File Handling
Verify that storage permissions and fallback mechanisms are securely implemented. Ensure the application handles file I/O safely across different Android versions (including scoped storage constraints).

## Acceptance Criteria

### Review Deliverable
- [ ] Produce a markdown report categorizing findings into Functional Bugs, Architecture/Quality, and Security/Permissions.
- [ ] Each finding must include the specific file path, a clear description of the flaw, and a concrete recommendation for fixing it.
- [ ] Programmatic or logical proof for any identified edge case or crash vector must be documented.

## Follow-up — 2026-09-25T09:24:01Z

# Teamwork Project Prompt — Draft

> Status: Launched
> Goal: Craft prompt → get user approval → delegate to teamwork_preview
> Requested team: Small, focused team (contained remediation pass)

Fix the critical security and functional regressions identified in the recent code audit, prioritizing path traversals, deep link data leaks, OCR text extraction regressions, and Android 14 service crashes. Additionally, remove any legacy "premium user" checks, as all monetization is now purely points-based.

Working directory: /home/sword/Documents/android/SwordFM_Android_V1
Integrity mode: development

## Requirements

### R1. Prevent Arbitrary File Writes (SEC-01 & SEC-02)
In `MainActivity.kt` and `BluetoothShareService.kt`, sanitize incoming filenames from Intent URIs and Bluetooth JSON metadata to strictly prevent directory traversal (e.g., strip path separators). Ensure written files are strictly confined to the intended cache or download directories.

### R2. Restore Digital PDF Extraction (BUG-D03)
In `DocConverter.dart`, revert the unconditional OCR text extraction. The app must attempt pure-Dart digital text extraction first. Only if digital extraction fails (returns null or empty) should it fallback to the `pdfx`/Tesseract OCR path.

### R3. Secure Deep Link File Disclosure (SEC-03)
In `main.dart`, update the `swordfm://` deep link handler. In addition to blocking `..`, explicitly verify that the resolved file path resides within safe, user-facing shared storage directories. Reject any attempt to open internal app sandbox files (like `shared_prefs`).

### R4. Fix Android 14 Crashes & OAuth (PERM-04 & ARCH-01)
Remove the `shortService` tag from `BluetoothShareService` in the `AndroidManifest.xml` to prevent Android 14 from force-killing background transfers after 3 minutes. Move the Dropbox intent filter into `.MainActivity` to eliminate the missing `AuthActivity` crash.

### R5. Deprecate Premium User Logic
Remove any explicit logic checking for a "premium user" subscription status across the app. Since users get ample points for donating, access to features should exclusively rely on the existing points deduction system.

## Acceptance Criteria

### Security Verification
- [ ] Passing malicious filenames like `../../secrets.xml` via Bluetooth or Intents results in the file being saved securely as `secrets.xml` inside the sandbox, not traversing directories.
- [ ] `swordfm://` deep links targeting `/data/user/0/com.bayazidhabibsiddikee.swordfm/` (or similar internal directories) are rejected.

### Functional Verification
- [ ] Converting a text-based digital PDF successfully extracts text without invoking the slow OCR fallback.
- [ ] The `AndroidManifest.xml` compiles successfully without `shortService` and without the missing Dropbox `AuthActivity`.
- [ ] No "isPremium" boolean checks govern feature access; only the points system is used.

## Follow-up — 2026-09-25T15:18:52Z

# Teamwork Project Prompt — Draft

> Status: Launched
> Goal: Craft prompt → get user approval → delegate to teamwork_preview
> Requested team: Small, focused team (contained remediation pass)

Fix the remaining Tier 3 Android permission breakdowns, scoped storage regressions, and memory exhaustion crashes identified in the previous code audit. 

Working directory: /home/sword/Documents/android/SwordFM_Android_V1
Integrity mode: development

## Requirements

### R1. Android 13+ Granular Media Permissions (PERM-01)
Update the permission handling logic in Dart (`app_paths.dart`) to explicitly request granular media permissions (`Permission.photos`, `Permission.videos`, `Permission.audio`) on API level 33 and above, as generic storage permissions are ignored on newer devices.

### R2. Legacy Scoped Storage & Bluetooth (PERM-02 & PERM-03)
Fix permission breakdowns on older devices:
- Add `android:requestLegacyExternalStorage="true"` to the `<application>` tag in `AndroidManifest.xml` to prevent `EACCES` crashes on Android 10.
- Correct `allFilesAccessGranted()` in Kotlin to properly check runtime permissions on API <= 29 instead of always returning true.
- Fix Bluetooth permissions to correctly request `ACCESS_FINE_LOCATION` on Android 9/10/11, as Android 12+ Bluetooth permissions do not exist on older APIs.

### R3. Prevent JVM Heap Exhaustion / OOM (STOR-03)
Refactor `MainActivity.computeFileSha256` in Kotlin. Currently, it loads the entire file into RAM via `file.readBytes()`, causing `OutOfMemoryError` on large video files. Rewrite it to stream the file using a `FileInputStream` with a fixed-size byte buffer (e.g., 64KB). Ensure it gracefully catches out-of-memory exceptions.

### R4. Remove Hardcoded Storage Paths (STOR-04)
Replace hardcoded `/storage/emulated/0` paths in the codebase (Kotlin and Dart) with dynamic queries (e.g., `Environment.getExternalStorageDirectory().absolutePath`) to ensure compatibility with secondary user profiles and work profiles.

## Acceptance Criteria

### Verification
- [ ] Static analysis confirms that `FileInputStream` and a buffer are used for SHA-256 hashing, completely eliminating `file.readBytes()`.
- [ ] `AndroidManifest.xml` compiles successfully with the legacy external storage attribute.
- [ ] The Dart permission handling code explicitly contains branches evaluating the Android SDK version to request API 33+ granular permissions.
- [ ] The Kotlin `allFilesAccessGranted` method explicitly checks `ContextCompat.checkSelfPermission` for API levels 29 and below.

## 2026-09-25T19:35:23Z

# Teamwork Project Prompt — Draft

> Status: Launched
> Goal: Craft prompt → get user approval → delegate to teamwork_preview
> Requested team: Large refactoring team (Architecture & Code Quality)

Execute the Tier 2 architectural cleanup and refactoring pass as identified in the original codebase audit. The primary focus is breaking down the massive 4,300-line God class, eliminating state management leaks, and cleaning up native Android context leaks.

Working directory: /home/sword/Documents/android/SwordFM_Android_V1
Integrity mode: development

## Requirements

### R1. Dismantle the `FileBrowser` God Class (ARCH-Q04)
The `lib/widgets/file_browser.dart` file is currently a monolithic ~4,300-line God class that handles UI rendering, file I/O business logic, state management, and animations all at once. 
- Refactor this file by extracting smaller, cohesive, single-responsibility widgets (e.g., `FileListView`, `FileGridItem`, `FileBrowserAppBar`, `FileActionBottomBar`).
- Extract complex business logic (sorting, filtering, selection state) into dedicated state controllers or service classes.
- Ensure the structural refactor does not change the user-facing behavior or UI layout.

### R2. Eliminate Unmounted `setState` Crashes
Audit all asynchronous operations (Future/Stream callbacks) across the Flutter codebase, particularly inside the newly refactored `FileBrowser` components and dialogs.
- Enforce the `if (!mounted) return;` check before every `setState` call to prevent memory leaks and exceptions when navigating away from long-running tasks.

### R3. Native Context and Memory Leaks
Fix memory management on the Native Android side.
- Ensure `MainActivity.onDestroy()` correctly unregisters all dynamic `BroadcastReceiver`s and nullifies plugin MethodChannels to prevent context leaks when the app is backgrounded or destroyed.

## Acceptance Criteria

### Verification
- [ ] Static analysis confirms `lib/widgets/file_browser.dart` has been significantly reduced in size (target < 1000 lines).
- [ ] No async `setState` calls exist in the Flutter codebase without a preceding `mounted` check.
- [ ] The app compiles cleanly, and the complete test suite (now 473+ tests) continues to pass with 0 failures, proving that the aggressive refactoring did not break existing file operations (copy/move/delete/share) or UI behavior.



## 2026-10-01T20:59:02Z

# Teamwork Project Prompt — Draft

> Status: Step 9 — Ready for launch (awaiting user approval)
> Goal: Craft prompt → get user approval → delegate to teamwork_preview
> Requested team: Full team

Use a full team of agents.

Verify the recent UI and navigation changes in the SwordFM Flutter codebase, specifically checking for RenderFlex overflows in the FileBrowserAppBar, correct routing for Cloud and Network screens, and proper Drawer accessibility across all tabs.

Working directory: /home/sword/Documents/android/SwordFM_Android_V1
Integrity mode: development

## Requirements

### R1. Verify FileBrowserAppBar UI
Ensure that the top bar in the Files tab handles the action icons correctly without causing a RenderFlex overflow, especially during selection mode (where up to 9 icons are shown). Write a Flutter Widget Test to programmatically verify this layout on small screen dimensions.

### R2. Verify Navigation and Routing
Confirm that the "Cloud" tab strictly routes to `CloudBrowserScreen` and that the "Network & Servers" option in the `MoreScreen` correctly routes to a tabbed screen for LAN and Servers without containing Cloud options. Verify this both via code review and programmatic tests.

### R3. Verify Drawer Accessibility
Confirm that the top-level full-screen tabs (Cloud, Tools, More) correctly display a hamburger menu icon and successfully open the root Scaffold drawer. Verify that the Scaffold context resolves correctly.

### R4. Test Execution Constraints
Since the `flutter` command may not be directly available in the agent's system PATH, the team must locate the Flutter SDK executable (if present on the system) or fallback to `dart test` or pure static analysis if execution is impossible.

## Acceptance Criteria

### Objective Verification
- [ ] Flutter Widget tests are written for the UI and navigation changes and placed in the `test/` directory.
- [ ] The agent team attempts to execute the tests. If execution succeeds, the tests must pass. If the environment blocks execution, the team must provide the test code.
- [ ] A final Markdown report is produced detailing the code review findings and test execution results.

---
*Next: when approved → delegate via invoke_subagent (see Delegation Protocol)*
