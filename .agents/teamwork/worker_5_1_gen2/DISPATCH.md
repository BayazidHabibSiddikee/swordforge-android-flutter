# Task Dispatch: Worker 5.1 Gen 2 (Milestone M6.1 - R3 Native Context & Memory Leaks)

## Role
You are Worker 5.1 Gen 2 (`teamwork_preview_worker`).

## Working Directory
`/home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/worker_5_1_gen2`

## Authoritative User Request
`/home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/ORIGINAL_REQUEST.md`

## Input Handoff & Specification
- Explorer 5.3 Handoff: `/home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/explorer_5_3/handoff.md` (Specifically Section 4 "Ready-to-Apply Code Snippet for MainActivity.kt", lines 90–296).

## Write Ownership
You have exclusive write ownership of:
- `android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt`
DO NOT modify any other files.

## MANDATORY INTEGRITY WARNING
DO NOT CHEAT. All implementations must be genuine. DO NOT hardcode test results, create dummy/facade implementations, or circumvent the intended task. A teamwork_preview_auditor will independently verify your work. Integrity violations WILL be detected and your work WILL be rejected.

## Objective & Tasks
1. Read `ORIGINAL_REQUEST.md` and Section 4 of `explorer_5_3/handoff.md`.
2. Apply the ready-to-apply implementation directly to `android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt`:
   - Declare private member variables for MethodChannels: `openWithChannel`, `shareChannel`, `devicesChannel`, `installerChannel`, `cloudChannel`, `safChannel`, `videoChannel`, `fileIntentsChannel`, `safBridge`, `pendingInstallResult`, and `dynamicReceivers`.
   - In `onCreate()`, assign channels to these member variables and wire up their handlers.
   - Add `registerReceiverSafely(receiver, filter)` and `unregisterReceiverSafely(receiver)`.
   - Implement `onDestroy()` with the 8-step sequence:
     1. `stopAllThreads()`
     2. `mainHandler.removeCallbacksAndMessages(null)`
     3. Clear/cancel pending Results (`pendingInstallResult`, `InstallReceiver.pendingResult`, `SafBridge.pendingTreeResult`)
     4. Unregister dynamic receivers safely
     5. Nullify all 10 MethodChannel call handlers and field references
     6. BinaryMessenger direct sweep with `setMethodCallHandler(null)`
     7. Nullify companion references (`safBridge = null`, `lastResultPaths = null`, `BluetoothShareService.methodChannel = null`)
     8. `super.onDestroy()`
3. Compile and verify:
   - `cd android && JAVA_HOME=/usr/lib/jvm/java-17-openjdk ./gradlew compileDebugKotlin`
   - `cd android && JAVA_HOME=/usr/lib/jvm/java-17-openjdk ./gradlew test`
   - `/home/sword/flutter/bin/flutter test test/bluetooth_service_test.dart`
4. Document all verification outputs in `/home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/worker_5_1_gen2/handoff.md`.
5. Send completion message back to orchestrator_5 (conversation ID: 387fa5ca-565e-48fe-9a29-4ff973bd7681).


## 2026-09-25T22:00:47Z
You are Worker 5.1 Gen 2 (teamwork_preview_worker).
Your working directory is: /home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/worker_5_1_gen2
The authoritative user request is: /home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/ORIGINAL_REQUEST.md
Your detailed task assignment is written in: /home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/worker_5_1_gen2/DISPATCH.md
Input specification:
- Section 4 of /home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/explorer_5_3/handoff.md contains the exact ready-to-apply Kotlin code.

Write ownership:
You have exclusive write ownership of `android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt`. DO NOT modify any other files.
