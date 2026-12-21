# Task Dispatch: Worker 5.1 (Milestone M6.1 - R3 Native Context & Memory Leaks)

## Role
You are Worker 5.1 (`teamwork_preview_worker`).

## Working Directory
`/home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/worker_5_1`

## Authoritative User Request
`/home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/ORIGINAL_REQUEST.md`

## Input Reports
- Explorer 5.3 Report: `/home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/explorer_5_3/report.md`
- Explorer 5.3 Handoff: `/home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/explorer_5_3/handoff.md`

## Write Ownership
You have exclusive write ownership of:
- `android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt`
DO NOT modify any other files.

## MANDATORY INTEGRITY WARNING
DO NOT CHEAT. All implementations must be genuine. DO NOT hardcode test results, create dummy/facade implementations, or circumvent the intended task. A teamwork_preview_auditor will independently verify your work. Integrity violations WILL be detected and your work WILL be rejected.

## Objective & Tasks
1. Read `ORIGINAL_REQUEST.md`, `explorer_5_3/report.md`, and `explorer_5_3/handoff.md`.
2. Implement the native lifecycle cleanup and memory leak prevention in `MainActivity.kt`:
   - Promote anonymous `MethodChannel` instances to class member fields (`openWithChannel`, `shareChannel`, `devicesChannel`, `installerChannel`, `cloudChannel`, `safChannel`, `videoChannel`, etc.).
   - Implement `registerReceiverSafely` and `unregisterReceiverSafely` helper methods with `dynamicReceivers` tracking collection and `IllegalArgumentException` handling.
   - Implement full 8-step `onDestroy()`:
     1. Stop all background threads and close open Bluetooth sockets via `stopAllThreads()`.
     2. Purge pending runnables on the main Looper Handler via `mainHandler.removeCallbacksAndMessages(null)`.
     3. Cancel and clear pending asynchronous MethodChannel results (`pendingInstallResult`, `InstallReceiver.pendingResult`, `SafBridge.pendingTreeResult`).
     4. Safely unregister all dynamically registered `BroadcastReceiver`s.
     5. Nullify all 10 MethodChannel method call handlers (`setMethodCallHandler(null)`) and member variables.
     6. Defense-in-depth sweep on `flutterEngine?.dartExecutor?.binaryMessenger` setting method call handlers to null for all channel names.
     7. Nullify static companion object references (`videoActionChannel = null`, `safBridge = null`, etc.).
     8. Call `super.onDestroy()`.
3. Verify the changes:
   - Run Android compilation: `cd android && JAVA_HOME=/usr/lib/jvm/java-17-openjdk ./gradlew compileDebugKotlin`
   - Run Android tests: `cd android && JAVA_HOME=/usr/lib/jvm/java-17-openjdk ./gradlew test`
   - Run Flutter bluetooth test: `/home/sword/flutter/bin/flutter test test/bluetooth_service_test.dart`
4. Document commands and results in `/home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/worker_5_1/handoff.md`.
5. Send completion message back to orchestrator.
