# BRIEFING — 2026-09-25T15:28:00Z

## Mission
Investigate and propose exact fix strategies for R2 (Legacy Scoped Storage & Bluetooth PERM-02 & PERM-03) across AndroidManifest.xml, MainActivity.kt, BluetoothShareService.kt, and Dart permission services.

## 🔒 My Identity
- Archetype: Explorer
- Roles: Investigation, Synthesis
- Working directory: /home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/explorer_4_2
- Original parent: b15392cc-88ca-4956-a5b6-690f24ebcf22
- Milestone: Investigation and fix proposal for PERM-02 and PERM-03

## 🔒 Key Constraints
- Read-only investigation — do NOT implement
- Produce 5-component handoff report (Observation, Logic Chain, Caveats, Conclusion, Verification Method) in handoff.md
- Use send_message to report results back to parent

## Current Parent
- Conversation ID: b15392cc-88ca-4956-a5b6-690f24ebcf22
- Updated: not yet

## Investigation State
- **Explored paths**:
  - `android/app/src/main/AndroidManifest.xml` (application tag, storage, location, and bluetooth permissions)
  - `android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt` (allFilesAccessGranted, requestAllFilesAccess, Bluetooth method channel and thread handling)
  - `android/app/src/main/kotlin/com/swordfm/swordfm/BluetoothShareService.kt` (foreground service, RFCOMM server)
  - `lib/services/bt_permissions.dart` (ensurePermissions, areGranted, requestAll)
  - `lib/screens/bluetooth_screen.dart`, `lib/screens/lan_screen.dart`, `lib/main.dart`, `lib/screens/duplicates_screen.dart`
- **Key findings**:
  - `AndroidManifest.xml`: `<application>` lacks `android:requestLegacyExternalStorage="true"`; `WRITE_EXTERNAL_STORAGE` has `maxSdkVersion="28"` which blocks writes on API 29; `ACCESS_COARSE_LOCATION` is missing; `BLUETOOTH_SCAN` lacks `neverForLocation`.
  - `MainActivity.kt`: `allFilesAccessGranted()` unconditionally returns `true` on API <= 29; `requestAllFilesAccess()` is a no-op on API <= 29; several Bluetooth calls lack `SecurityException` guards on API 31+.
  - `bt_permissions.dart`: Only checks Android 12+ permissions (`BLUETOOTH_SCAN/CONNECT/ADVERTISE`), breaking Bluetooth 100% on Android 9, 10, and 11. Must branch by SDK version to request `Permission.location` on API <= 30.
- **Unexplored areas**: None within the scope of PERM-02 and PERM-03.

## Key Decisions Made
- Fully documented root cause mechanisms and provided drop-in Kotlin, Dart, and Manifest code snippets in `handoff.md`.
- Confirmed that public Dart method signatures in `bt_permissions.dart` remain unchanged (`Future<bool>`).

## Artifact Index
- DISPATCH.md — Dispatch log
- BRIEFING.md — Situational awareness
- progress.md — Liveness heartbeat
- handoff.md — Final investigation and recommendation report
