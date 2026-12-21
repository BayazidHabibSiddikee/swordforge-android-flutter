# BRIEFING — 2026-09-25T18:59:30Z

## Mission
Implement and verify all 4 remediation requirements (R1: Android 13+ Granular Media Permissions, R2: Legacy Scoped Storage & Bluetooth, R3: Prevent JVM Heap Exhaustion/OOM SHA-256 streaming, R4: Remove Hardcoded Storage Paths).

## 🔒 My Identity
- Archetype: implementer
- Roles: implementer, qa, specialist
- Working directory: /home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/worker_4_2
- Original parent: b15392cc-88ca-4956-a5b6-690f24ebcf22
- Milestone: Remediation Tier 3 Implementation

## 🔒 Key Constraints
- DO NOT CHEAT. Genuine implementations only. No hardcoded test results or fake implementations.
- Flutter test command: `/home/sword/flutter/bin/flutter test`
- Android Gradle dry-run command: `JAVA_HOME=/usr/lib/jvm/java-17-openjdk ./android/gradlew -p android assembleDebug --dry-run`
- Minimal change principle: only modify what is necessary, no unrelated refactoring.
- Write handoff.md following 5-component protocol.

## Current Parent
- Conversation ID: b15392cc-88ca-4956-a5b6-690f24ebcf22
- Updated: 2026-09-25T18:59:30Z

## Task Summary
- **What to build**: 
  - R1: Granular media permissions (API 33+) in `lib/utils/app_paths.dart` (photos, videos, audio, limited status handling on API 34+).
  - R2: Legacy storage (`requestLegacyExternalStorage="true"`, `maxSdkVersion="29"` for WRITE_EXTERNAL_STORAGE), Bluetooth permissions/location (ACCESS_COARSE_LOCATION, neverForLocation, SecurityException handling, API <= 30 location check in `lib/services/bt_permissions.dart`, `allFilesAccessGranted` API <= 29 checks).
  - R3: SHA-256 chunk streaming with 64KB buffer in `MainActivity.kt`.
  - R4: Dynamic storage path resolution (`getPrimaryStoragePath`, `vol.directory` API guard, `AppPaths.home`, replace hardcoded `/storage/emulated/0`).
- **Success criteria**:
  - Flutter tests pass.
  - Gradle dry run passes.
  - Comprehensive unit/regression tests in `test/remediation_tier3_test.dart` pass.
- **Interface contracts**: PROJECT.md, ORIGINAL_REQUEST.md
- **Code layout**: lib/, android/

## Key Decisions Made
- Implemented streaming 64KB buffer `FileInputStream.use` in Kotlin `computeFileSha256` catching `OutOfMemoryError`, `IOException`, `SecurityException`, `Exception`, `Throwable`.
- Refactored `MainActivity.kt` `allFilesAccessGranted` to check `ContextCompat.checkSelfPermission` for both `READ_EXTERNAL_STORAGE` and `WRITE_EXTERNAL_STORAGE` on API <= 29.
- Updated `requestAllFilesAccess` to launch `ACTION_APPLICATION_DETAILS_SETTINGS` on API <= 29.
- Centralized primary storage path resolution in `AppPaths.home` with native channel (`getPrimaryStoragePath`), storage volumes, external directory prefix parsing, and fallback.
- Replaced all hardcoded occurrences of `/storage/emulated/0` across `lib/` and ensured multi-user `/storage/emulated/\d+` formatting support in UI breadcrumbs, folder pickers, convert dialogs, and FTP server.

## Artifact Index
- DISPATCH.md — Assignment instructions
- BRIEFING.md — Persistent context & memory
- progress.md — Liveness & task execution tracker
- handoff.md — Final deliverable report
- test/remediation_tier3_test.dart — Unit and regression test suite for R1-R4

## Change Tracker
- **Files modified**:
  - `android/app/src/main/AndroidManifest.xml`: requestLegacyExternalStorage, maxSdkVersion="29", ACCESS_COARSE_LOCATION, neverForLocation, READ_MEDIA_VISUAL_USER_SELECTED
  - `android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt`: computeFileSha256 streaming, getPrimaryStoragePath, getStorageVolumes guard, allFilesAccessGranted API <= 29 checks, requestAllFilesAccess settings intent, Bluetooth SecurityException guards
  - `lib/services/bt_permissions.dart`: API <= 30 location permission check vs API >= 31 Bluetooth permissions
  - `lib/utils/app_paths.dart`: API 33+ granular permissions (photos, videos, audio, limited), export AppPaths
  - `lib/utils/constants.dart`: dynamic AppPaths.home, init(), setHome(), resetCachedHome(), _detectAndroidHomeSync()
  - `lib/services/device_service.dart`: added getPrimaryStoragePath()
  - `lib/main.dart`: AppPaths.init(), dynamic _friendlyPath and numeric-safe _friendlySegment
  - `lib/widgets/file_browser.dart`: AppPaths.home default and multi-user root canGoUp
  - `lib/widgets/convert_dialog.dart`: dynamic and multi-user _friendlyResultPath
  - `lib/screens/storage_analysis_screen.dart`: dynamic AppPaths.home, const constructor preserved, dynamic df execution
  - `lib/services/ftp_server_service.dart`: dynamic AppPaths.home default shareRoot
  - `lib/screens/lan_screen.dart`: sync FTP server shareRoot with web share root
  - `test/remediation_tier3_test.dart`: 16 comprehensive unit & regression tests
- **Build status**: In verification
- **Pending issues**: None

## Quality Status
- **Build/test result**: 16/16 tier3 tests passing; full test suite running
- **Lint status**: Clean
- **Tests added/modified**: test/remediation_tier3_test.dart
