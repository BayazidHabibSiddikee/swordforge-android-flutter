# BRIEFING — 2026-09-25T09:35:00Z

## Mission
Investigate native Android security vulnerabilities (R1: SEC-01 & SEC-02) and manifest/runtime crash issues (R4: PERM-04 & ARCH-01).

## 🔒 My Identity
- Archetype: explorer
- Roles: Native Android Security & Manifest Explorer
- Working directory: /home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/explorer_r1_r4_1
- Original parent: 7f0e6c51-c2f9-4335-b895-af195eb6a488
- Milestone: Investigation R1 & R4

## 🔒 Key Constraints
- Read-only investigation — do NOT implement
- Inspect MainActivity.kt, BluetoothShareService.kt, AndroidManifest.xml
- Trace arbitrary file writes and directory traversal vulnerabilities (SEC-01 & SEC-02)
- Trace Android 14 foregroundServiceType shortService timeout and missing Dropbox AuthActivity (PERM-04 & ARCH-01)

## Current Parent
- Conversation ID: 7f0e6c51-c2f9-4335-b895-af195eb6a488
- Updated: 2026-09-25T09:35:00Z

## Investigation State
- **Explored paths**:
  - `android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt` (lines 120-145, 215-330, 560-590, 895-1025)
  - `android/app/src/main/kotlin/com/swordfm/swordfm/BluetoothShareService.kt` (lines 1-250)
  - `android/app/src/main/AndroidManifest.xml` (lines 1-260)
  - `lib/services/dropbox_service.dart`, `lib/screens/cloud_browser_screen.dart`, `lib/main.dart`
- **Key findings**:
  - SEC-01: `MainActivity.kt` `handleOpenIntent` directly concatenates unsanitized `getFileName(uri)` into `File(cacheDir, "opened/$fileName")`, allowing path traversal (e.g. `../../secrets.xml`) to overwrite arbitrary app sandbox files.
  - SEC-02: `MainActivity.kt` line 950 and `BluetoothShareService.kt` line 181 take `metaJson.getString("filename")` and write to `File(downloadFolder, filename)` with collision handling that perpetuates traversal paths.
  - PERM-04: `BluetoothShareService` has `android:foregroundServiceType="connectedDevice|shortService"`. On Android 14+, `shortService` enforces a strict 3-minute hard timeout which terminates Bluetooth transfers.
  - ARCH-01: `AndroidManifest.xml` declares `com.dropbox.core.android.AuthActivity`, which does not exist (project uses custom REST Dio implementation). Relocating the `storagesfm://dropbox-callback` filter to `.MainActivity` routes callbacks to `MainActivity.onNewIntent()` where handling already exists.
- **Unexplored areas**: None within R1 & R4 scope.

## Key Decisions Made
- Formulated exact `sanitizeFileName` logic stripping path separators (`/`, `\`), null characters, and resolving `File.name` with fallback, plus canonical containment checks (`canonicalPath.startsWith(...)`).
- Defined manifest remediation: remove `shortService`, remove `AuthActivity`, add `storagesfm://dropbox-callback` (and `opendrive-callback`) intent filters into `.MainActivity`.

## Artifact Index
- DISPATCH.md — incoming dispatch instructions
- BRIEFING.md — persistent working memory
- progress.md — liveness and progress tracking
- handoff.md — comprehensive 5-component handoff report for implementer
