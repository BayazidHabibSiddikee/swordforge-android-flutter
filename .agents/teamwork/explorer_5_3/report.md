# Native Android Memory & Context Leak Audit Report

**Author**: Explorer 5.3 (`teamwork_preview_explorer`)  
**Target**: `android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt` and associated native components  
**Date**: 2026-09-25  
**Milestone**: Tier 2 Architectural Cleanup & Refactoring (R3 — Native Context & Memory Leaks)

---

## 1. Executive Summary

An exhaustive investigation was conducted on `MainActivity.kt`, `SafBridge.kt`, `InstallReceiver`, `VideoActionReceiver`, and `BluetoothShareService.kt` to identify native Android memory leaks, context leaks, and missing lifecycle cleanup.

### Primary Finding
`MainActivity.kt` contains **zero lifecycle cleanup**. The class did not override `onDestroy()`. Consequently:
1. **10 MethodChannels** registered with the Flutter binary messenger retain `MainActivity` (or closures referencing `MainActivity`) indefinitely.
2. **Static companion object properties** (`MainActivity.Companion.videoActionChannel`, `InstallReceiver.Companion.pendingResult`, `SafBridge.Companion.pendingTreeResult`) permanently anchor Activity instances and Flutter engine result callbacks to JVM static storage across configuration changes (e.g. screen rotation, split-screen, or process reuse).
3. **Active Bluetooth background threads** (`ServerThread`, `ConnectThread`, `TransferThread`) are declared as Kotlin `inner class`es, retaining implicit outer references to `MainActivity`. When active during activity destruction, these threads continue running, hold open RFCOMM sockets, and leak the entire Activity context tree.
4. **Main looper callbacks** posted via `Handler(Looper.getMainLooper())` remain in the Android message queue without cancellation.
5. **Dynamic BroadcastReceivers** lack a safe unregistration mechanism protected against `IllegalArgumentException`.

---

## 2. Comprehensive Inventory of Native Channels & Receivers

### 2.1 Native MethodChannels & EventChannels

No `EventChannel` instances are currently defined in the native Android code or Flutter Dart code.
The following **10 `MethodChannel`s** are created and registered in `MainActivity.kt`:

| Channel Name | Initialization Location | Handler Target | Lifetime / Leak Impact |
|---|---|---|---|
| `com.swordfm/bluetooth` | `MainActivity.kt:195` | `this` (`MainActivity`) | High: retained by field `methodChannel` and engine messenger; handler captures `MainActivity`. |
| `com.swordfm/video_actions` | `MainActivity.kt:198` | Lambda capturing `this` | **Critical**: stored in `companion object { var videoActionChannel: MethodChannel? }` (static). The handler closure captures `this` (`MainActivity`), permanently leaking the Activity across recreations. |
| `com.swordfm/openwith` | `MainActivity.kt:227` | `this` (`MainActivity`) | High: anonymous instantiation; handler registered on engine messenger capturing `MainActivity`. Cannot be unregistered without a field reference. |
| `com.swordfm/share` | `MainActivity.kt:229` | `this` (`MainActivity`) | High: anonymous instantiation; handler registered on engine messenger capturing `MainActivity`. Cannot be unregistered without a field reference. |
| `com.swordfm/devices` | `MainActivity.kt:232` | `this` (`MainActivity`) | High: anonymous instantiation; handler registered on engine messenger capturing `MainActivity`. Cannot be unregistered without a field reference. |
| `com.swordfm/installer` | `MainActivity.kt:235` | `this` (`MainActivity`) | High: anonymous instantiation; handler registered on engine messenger capturing `MainActivity`. Cannot be unregistered without a field reference. |
| `com.swordfm/cloud` | `MainActivity.kt:238` | Lambda | Moderate: anonymous instantiation; handler registered on engine messenger. Also invoked in `onNewIntent`. |
| `com.swordfm/file_intents` | `MainActivity.kt:247` | None (outbound only) | Low: retained by field `fileIntentsChannel`; needs nullification. |
| `com.swordfm/saf` | `MainActivity.kt:252` | `safBridge` (captures `Activity`) | High: anonymous instantiation; handler is `SafBridge`, which holds `private val activity: Activity` (`MainActivity`). |
| `com.swordfm/video` | `MainActivity.kt:256` | Lambda capturing `this` | High: anonymous instantiation; lambda calls `pipAvailable()` and `enterPip()` on `MainActivity`. |

---

### 2.2 BroadcastReceivers

The application utilizes three BroadcastReceivers:

1. **`com.swordfm.swordfm.InstallReceiver`** (`MainActivity.kt:1254-1292`)
   - **Type**: Manifest-registered (`AndroidManifest.xml:247-250`, exported=false).
   - **Leak Vector**: Contains `companion object { var pendingResult: MethodChannel.Result? = null }`. When `installApks()` is called (`MainActivity.kt:710`), `pendingInstallResult` is copied to this static field. If `MainActivity` is destroyed while an installation is pending, `InstallReceiver.pendingResult` holds a stale `MethodChannel.Result` referencing the dead Activity/Engine context.
   - **Mitigation**: In `onDestroy()`, if `pendingResult` or `pendingInstallResult` is non-null, complete it with an error (`"ACTIVITY_DESTROYED"`) and reset both references to `null`.

2. **`com.swordfm.swordfm.VideoActionReceiver`** (`VideoActionReceiver.kt:7-21`)
   - **Type**: Manifest-registered (`AndroidManifest.xml:221`, exported=false).
   - **Leak Vector**: Invoked by notification action buttons (Play/Pause/Stop) during background video playback. It references `MainActivity.videoActionChannel?.invokeMethod("onVideoAction", action)`.
   - **Leak Root**: Because `videoActionChannel` was static and had a handler capturing `MainActivity`, `MainActivity` leaked.
   - **Mitigation**: In `onDestroy()`, invoke `videoActionChannel?.setMethodCallHandler(null)` and set `videoActionChannel = null`. When null, the receiver's safe-call `MainActivity.videoActionChannel?.invokeMethod(...)` evaluates cleanly to null without throwing exceptions.

3. **`com.swordfm.swordfm.SwordFmWidgetProvider`** (`SwordFmWidgetProvider.kt:10-64`)
   - **Type**: Manifest-registered `AppWidgetProvider` (`AndroidManifest.xml:252-261`, exported=true).
   - **Evaluation**: Stateless; interacts with `SharedPreferences` and launches `MainActivity` via `PendingIntent`. No context leak.

4. **Dynamic BroadcastReceiver Safety Architecture**:
   - Currently, no dynamic broadcast receivers are registered in `MainActivity.kt`.
   - However, to comply with Android best practices and requirement R3, a safe registration and unregistration helper must be implemented:
     - Android 13+ (API 33+) requires specifying `Context.RECEIVER_NOT_EXPORTED` or `Context.RECEIVER_EXPORTED` when dynamically registering receivers.
     - Unregistering an already-unregistered or un-registered receiver throws `java.lang.IllegalArgumentException: Receiver not registered`. Safe unregistration must wrap `unregisterReceiver` in a `try / catch (e: IllegalArgumentException)` block.
     - A tracked registry list `dynamicReceivers` ensures any receiver registered dynamically during the Activity lifecycle is guaranteed to be cleaned up in `onDestroy()`.

---

## 3. Detailed Root Cause Analysis of Memory & Context Leak Vectors

### Leak Vector 1: Unmanaged MethodChannel Handlers
- **Location**: `MainActivity.kt:195-268`
- **Cause**: In Flutter's Android embedding, `MethodChannel.setMethodCallHandler(handler)` passes the handler to `DartExecutor.getBinaryMessenger().setMessageHandler(name, incomingHandler)`. The `BinaryMessenger` retains a persistent dictionary of channel handlers.
- **Impact**: Seven channels register `this` (`MainActivity`) or closures containing `this`. Since `MainActivity.onDestroy()` did not clear these handlers, the `FlutterEngine` or static instances holding the messenger retain the entire `MainActivity` hierarchy (including view hierarchy, resources, and window tokens).

### Leak Vector 2: Static Companion Reference in `videoActionChannel`
- **Location**: `MainActivity.kt:108` and `198-224`
- **Code**:
  ```kotlin
  companion object {
      ...
      var videoActionChannel: MethodChannel? = null
  }
  ```
  ```kotlin
  videoActionChannel = MethodChannel(it.dartExecutor.binaryMessenger, "com.swordfm/video_actions")
  videoActionChannel?.setMethodCallHandler { call, result ->
      when (call.method) {
          "startService" -> {
              ...
              val intent = Intent(this, VideoForegroundService::class.java)...
  ```
- **Impact**: The method call handler lambda captures `this` (`MainActivity`). Because `videoActionChannel` is a static property of `MainActivity.Companion`, the lambda closure and the captured `MainActivity` instance are permanently retained on the JVM heap for the entire lifetime of the OS application process.

### Leak Vector 3: Static Companion Reference in `InstallReceiver.pendingResult`
- **Location**: `MainActivity.kt:1256` and `710`
- **Code**:
  ```kotlin
  class InstallReceiver : BroadcastReceiver() {
      companion object {
          var pendingResult: MethodChannel.Result? = null
      }
  ...
  ```
- **Impact**: If the user backgrounds or navigates away from the app during package installation, or the activity is destroyed, `InstallReceiver.pendingResult` retains the `MethodChannel.Result` object. `MethodChannel.Result` retains the binary messenger reply callback, which holds engine and activity references.

### Leak Vector 4: Static Companion Reference in `SafBridge.pendingTreeResult`
- **Location**: `SafBridge.kt:36` and `89`
- **Code**:
  ```kotlin
  companion object {
      const val REQUEST_OPEN_TREE = 1002
      var pendingTreeResult: MethodChannel.Result? = null
  }
  ```
- **Impact**: If the user opens the system SAF tree picker and dismisses or backgrounds the app such that `MainActivity` is destroyed, the static `pendingTreeResult` holds the `MethodChannel.Result` indefinitely.

### Leak Vector 5: Thread Lifecycle Mismatch in Bluetooth Subsystem
- **Location**: `MainActivity.kt:184-186` and `873-1236`
- **Classes**:
  - `private inner class ServerThread : Thread()`
  - `private inner class ConnectThread(val device: BluetoothDevice) : Thread()`
  - `private inner class TransferThread(val socket: BluetoothSocket) : Thread()`
- **Impact**: Because these are declared as `inner class`, each thread instance retains a hidden `$this` reference to the enclosing `MainActivity`. In addition, `TransferThread` starts an internal daemon thread `senderThread`.
  When a transfer or connection is underway, `MainActivity` has no `onDestroy()` to call `stopAllThreads()`. The threads continue running in the background, keeping `MainActivity` un-garbage-collectable and leaving Bluetooth sockets unclosed.

### Leak Vector 6: Uncancelled Handler Messages on Main Looper
- **Location**: `MainActivity.kt:189` (`private val mainHandler = Handler(Looper.getMainLooper())`)
- **Impact**: Methods like `runOnMain { methodChannel?.invokeMethod(...) }` post Runnables to `mainHandler`. If the Activity is destroyed, any delayed or queued messages in the MessageQueue keep the Activity alive until the message queue is fully drained.

---

## 4. Teardown Architecture & Solution Design

### 4.1 Channel Retention Refactoring
Instead of instantiating channels anonymously, promote all 10 channels to private member variables in `MainActivity`:

```kotlin
private var methodChannel: MethodChannel? = null
private var openWithChannel: MethodChannel? = null
private var shareChannel: MethodChannel? = null
private var devicesChannel: MethodChannel? = null
private var installerChannel: MethodChannel? = null
private var cloudChannel: MethodChannel? = null
private var fileIntentsChannel: MethodChannel? = null
private var safChannel: MethodChannel? = null
private var videoChannel: MethodChannel? = null
```

### 4.2 Dynamic Receiver Management Infrastructure
Implement helper methods and a registry list for safe dynamic BroadcastReceiver management:

```kotlin
private val dynamicReceivers = Collections.synchronizedList(mutableListOf<BroadcastReceiver>())

private fun registerReceiverSafely(receiver: BroadcastReceiver, filter: IntentFilter) {
    try {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            registerReceiver(receiver, filter)
        }
        dynamicReceivers.add(receiver)
    } catch (_: Exception) {}
}

private fun unregisterReceiverSafely(receiver: BroadcastReceiver?) {
    if (receiver == null) return
    try {
        unregisterReceiver(receiver)
    } catch (_: IllegalArgumentException) {
        // Safe swallow: receiver was never registered or already unregistered
    } catch (_: Exception) {
        // Defensive swallow against vendor framework deviations
    } finally {
        dynamicReceivers.remove(receiver)
    }
}
```

### 4.3 Complete `onDestroy()` Teardown Order
To prevent race conditions and ensure full cleanup, `onDestroy()` executes teardown in strict sequential order:

1. **Stop Background Bluetooth Threads & Close Sockets**:
   Call `stopAllThreads()`. This interrupts and cancels `ServerThread`, `ConnectThread`, and `TransferThread`, closes open `BluetoothServerSocket` and `BluetoothSocket` instances, and clears the send queue.
2. **Purge Main Looper Handler Queue**:
   Call `mainHandler.removeCallbacksAndMessages(null)` to flush all queued Runnables.
3. **Fail & Clear Pending MethodChannel Results**:
   Complete any active `pendingInstallResult`, `InstallReceiver.pendingResult`, and `SafBridge.pendingTreeResult` with `"ACTIVITY_DESTROYED"` error and nullify them.
4. **Unregister Dynamic BroadcastReceivers**:
   Iterate through `dynamicReceivers` and unregister each using `unregisterReceiverSafely`.
5. **Nullify All MethodChannel Handlers**:
   Invoke `.setMethodCallHandler(null)` on all 10 channels (`methodChannel`, `videoActionChannel`, `openWithChannel`, `shareChannel`, `devicesChannel`, `installerChannel`, `cloudChannel`, `safChannel`, `videoChannel`) and reset references to `null`.
6. **Belt-and-Suspenders Messenger Sweep**:
   Query `flutterEngine?.dartExecutor?.binaryMessenger` and explicitly set the message handler for all 10 channel name keys to `null` to guard against any orphan handler registrations.
7. **Clean Static & Helper References**:
   Nullify `safBridge`, `lastResultPaths`, and `BluetoothShareService.methodChannel`.
8. **Delegate to Superclass**:
   Call `super.onDestroy()` so `AudioServiceActivity` and `FlutterActivity` clean up their media browser and engine connections.

---

## 5. Verification & Test Plan

1. **Static Analysis & Compilation**:
   Verify compilation using Kotlin compiler targeting JVM 17:
   ```bash
   JAVA_HOME=/usr/lib/jvm/java-17-openjdk ./gradlew compileDebugKotlin
   ```
2. **Unit Test Suite**:
   Run Java/Kotlin unit tests:
   ```bash
   JAVA_HOME=/usr/lib/jvm/java-17-openjdk ./gradlew test
   ```
3. **Flutter Channel Interop Tests**:
   Run full Flutter platform channel regression tests:
   ```bash
   /home/sword/flutter/bin/flutter test test/bluetooth_service_test.dart
   ```
4. **Context Leak Verification**:
   - Trigger configuration changes (activity recreation via screen rotation simulation).
   - Verify `MainActivity.Companion.videoActionChannel` is null after destroy and re-initialized cleanly on recreate.
   - Verify `InstallReceiver` and `SafBridge` static results do not retain stale activity references.
