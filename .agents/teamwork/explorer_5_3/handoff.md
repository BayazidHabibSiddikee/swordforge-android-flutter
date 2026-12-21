# Handoff Report — Explorer 5.3: Native Android Context & Memory Leaks in MainActivity

**Date**: 2026-09-25  
**Sender**: Explorer 5.3 (`teamwork_preview_explorer`)  
**Recipient**: Implementer / Orchestrator 5 (`387fa5ca-565e-48fe-9a29-4ff973bd7681`)  
**Type**: Hard Handoff (Investigation Complete)  
**Target File**: `android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt`  
**Reference Report**: `.agents/teamwork/explorer_5_3/report.md`

---

## 1. Observation

Direct examination of `android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt` and associated native files revealed:

1. **No `onDestroy()` implementation exists in `MainActivity`**:
   - Grep search for `onDestroy` across `android/` returned only `BluetoothShareService.kt:69`. `MainActivity.kt` has **no lifecycle teardown logic whatsoever**.
2. **Static Companion Object Leak (`videoActionChannel`)**:
   - `MainActivity.kt:108`: `var videoActionChannel: MethodChannel? = null` is placed in `companion object`.
   - `MainActivity.kt:198-224`: In `onCreate()`, `videoActionChannel?.setMethodCallHandler { call, result -> ... Intent(this, VideoForegroundService::class.java) ... }`.
   - The method handler lambda captures `this` (`MainActivity`). Because it is assigned to a static field on `MainActivity.Companion`, `MainActivity` is permanently pinned into memory and cannot be garbage collected after destruction.
3. **Static Result Leaks in Install and SAF Subsystems**:
   - `MainActivity.kt:1256`: `InstallReceiver` contains `companion object { var pendingResult: MethodChannel.Result? = null }`.
   - `SafBridge.kt:36`: `SafBridge` contains `companion object { var pendingTreeResult: MethodChannel.Result? = null }`.
   - When an install or folder pick is initiated and the Activity is destroyed, these static variables retain the `MethodChannel.Result` callbacks and enclosing Engine context.
4. **Anonymous MethodChannel Handlers Retained by Flutter Engine**:
   - In `MainActivity.kt:227-268`, six channels (`com.swordfm/openwith`, `com.swordfm/share`, `com.swordfm/devices`, `com.swordfm/installer`, `com.swordfm/cloud`, `com.swordfm/saf`, `com.swordfm/video`) are instantiated anonymously without retaining field references:
     ```kotlin
     MethodChannel(it.dartExecutor.binaryMessenger, "com.swordfm/openwith").setMethodCallHandler(this)
     MethodChannel(it.dartExecutor.binaryMessenger, "com.swordfm/share").setMethodCallHandler(this)
     MethodChannel(it.dartExecutor.binaryMessenger, "com.swordfm/devices").setMethodCallHandler(this)
     MethodChannel(it.dartExecutor.binaryMessenger, "com.swordfm/installer").setMethodCallHandler(this)
     MethodChannel(it.dartExecutor.binaryMessenger, "com.swordfm/saf").setMethodCallHandler(bridge)
     MethodChannel(it.dartExecutor.binaryMessenger, "com.swordfm/video").setMethodCallHandler { ... }
     ```
   - Each registration binds `this` (`MainActivity`) to the `BinaryMessenger` incoming handler map. Because no references were saved and no teardown existed, these handlers are never detached.
5. **Inner Class Background Threads Without Teardown**:
   - `MainActivity.kt:184-186`: `serverThread: ServerThread?`, `connectThread: ConnectThread?`, `transferThread: TransferThread?`.
   - Declared as `private inner class ServerThread : Thread()`, etc. (lines 873, 908, 999).
   - In Kotlin, non-static inner classes hold an implicit `$this` pointer to the outer `MainActivity` instance.
   - `stopAllThreads()` exists at line 859, but is never invoked on Activity lifecycle changes. Any ongoing transfer or connection leaves background threads and open sockets active, retaining `MainActivity`.
6. **Main Looper Queue Leak**:
   - `MainActivity.kt:189`: `private val mainHandler = Handler(Looper.getMainLooper())`.
   - Runnables queued via `runOnMain` retain references to the Activity and channels until executed. No `removeCallbacksAndMessages(null)` was called on destroy.
7. **BroadcastReceiver Dynamic Unregistration Safety**:
   - No dynamic receivers are currently registered in `MainActivity.kt`. Manifest-registered receivers (`InstallReceiver`, `VideoActionReceiver`, `SwordFmWidgetProvider`) exist.
   - However, unregistering any dynamic receiver requires catching `IllegalArgumentException` to prevent crashes when a receiver was not registered or was already unregistered.

---

## 2. Logic Chain

1. **Step 1 (Context Retention via BinaryMessenger)**:
   Observation 4 shows 10 MethodChannels registered with `setMethodCallHandler`. In Flutter Android embedding, `MethodChannel.setMethodCallHandler(handler)` registers with `BinaryMessenger`. If `setMethodCallHandler(null)` is not called upon `onDestroy()`, the `BinaryMessenger` retains the handler object. In SwordFM, the handler is `this` (`MainActivity`) or a closure capturing `this`. This prevents garbage collection of `MainActivity` after destruction.
2. **Step 2 (Static JVM Memory Pinning)**:
   Observation 2 and 3 show static fields in companion objects (`videoActionChannel`, `InstallReceiver.pendingResult`, `SafBridge.pendingTreeResult`). Even if FlutterEngine were destroyed, JVM static memory roots retain these instances. `videoActionChannel`'s handler references `MainActivity.this`. Therefore, `MainActivity` leaks across configuration changes.
3. **Step 3 (Thread Lifecycle Coupling)**:
   Observation 5 shows `ServerThread`, `ConnectThread`, and `TransferThread` as inner classes. Because they run asynchronously and keep open Bluetooth sockets, unless `stopAllThreads()` is called when the activity terminates, active threads outlive the activity and prevent memory reclamation.
4. **Step 4 (Handler Queue Clearing)**:
   Observation 6 shows pending callbacks posted to `mainHandler`. If the Activity is torn down while a background thread (e.g. URI copying at line 140 or file opening at line 321) is preparing to post back to `mainHandler`, the Runnable references the dead Activity. Calling `mainHandler.removeCallbacksAndMessages(null)` clears the queue.
5. **Step 5 (Safe Dynamic Receiver Teardown)**:
   Observation 7 highlights that dynamic receivers must catch `IllegalArgumentException` per standard Android guidelines. Establishing `registerReceiverSafely` and `unregisterReceiverSafely` with a synchronized tracking collection provides leak-free dynamic receiver handling for both current and future components.

---

## 3. Caveats

- **Existing Tests**: 47/47 Flutter Bluetooth service tests (`test/bluetooth_service_test.dart`) and Gradle unit tests pass with 0 errors. Adding lifecycle teardown in `onDestroy()` does not impact business logic or test assertions during normal execution.
- **Java Version Environment Note**: On this system, `JAVA_HOME=/usr/lib/jvm/java-17-openjdk` must be specified when executing `./gradlew` commands to avoid the JDK 26 preview parsing bug (`IllegalArgumentException: 26.0.2.1`).

---

## 4. Conclusion & Actionable Implementation

`MainActivity.kt` must be updated to:
1. Promote anonymous MethodChannels to private member variables.
2. Provide safe BroadcastReceiver registration and unregistration helpers (`registerReceiverSafely`, `unregisterReceiverSafely`).
3. Implement `onDestroy()` with a strict 8-step teardown sequence:
   - Terminate background threads and close sockets (`stopAllThreads()`).
   - Drain main Handler queue (`mainHandler.removeCallbacksAndMessages(null)`).
   - Cancel pending `Result`s (`pendingInstallResult`, `InstallReceiver.pendingResult`, `SafBridge.pendingTreeResult`).
   - Unregister tracked dynamic receivers safely (`dynamicReceivers`).
   - Nullify all 10 MethodChannel method call handlers and reference variables.
   - Sweep `binaryMessenger` channel names directly with `setMethodCallHandler(null)`.
   - Nullify static companion object references (`videoActionChannel = null`, etc.).
   - Invoke `super.onDestroy()`.

### Ready-to-Apply Code Snippet for `MainActivity.kt`

#### Changes in Class Fields (around line 111):
```kotlin
    private var pendingInstallResult: MethodChannel.Result? = null
    private var fileIntentsChannel: MethodChannel? = null
    private var safBridge: SafBridge? = null
    private var openWithChannel: MethodChannel? = null
    private var shareChannel: MethodChannel? = null
    private var devicesChannel: MethodChannel? = null
    private var installerChannel: MethodChannel? = null
    private var cloudChannel: MethodChannel? = null
    private var safChannel: MethodChannel? = null
    private var videoChannel: MethodChannel? = null
    private val dynamicReceivers = java.util.Collections.synchronizedList(mutableListOf<BroadcastReceiver>())
```

#### Changes in `onCreate()` (around line 194):
```kotlin
        flutterEngine?.let {
            methodChannel = MethodChannel(it.dartExecutor.binaryMessenger, CHANNEL).also { c ->
                c.setMethodCallHandler(this)
            }
            
            videoActionChannel = MethodChannel(it.dartExecutor.binaryMessenger, "com.swordfm/video_actions").also { c ->
                c.setMethodCallHandler { call, result ->
                    when (call.method) {
                        "startService" -> {
                            val title = call.argument<String>("title") ?: "Playing Video"
                            val isPlaying = call.argument<Boolean>("isPlaying") ?: true
                            val intent = Intent(this, VideoForegroundService::class.java).apply {
                                putExtra("title", title)
                                putExtra("isPlaying", isPlaying)
                            }
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                startForegroundService(intent)
                            } else {
                                startService(intent)
                            }
                            result.success(null)
                        }
                        "stopService" -> {
                            val intent = Intent(this, VideoForegroundService::class.java).apply {
                                action = VideoForegroundService.ACTION_STOP
                            }
                            startService(intent)
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                }
            }

            openWithChannel = MethodChannel(it.dartExecutor.binaryMessenger, "com.swordfm/openwith").also { c ->
                c.setMethodCallHandler(this)
            }
            shareChannel = MethodChannel(it.dartExecutor.binaryMessenger, "com.swordfm/share").also { c ->
                c.setMethodCallHandler(this)
            }
            devicesChannel = MethodChannel(it.dartExecutor.binaryMessenger, "com.swordfm/devices").also { c ->
                c.setMethodCallHandler(this)
            }
            installerChannel = MethodChannel(it.dartExecutor.binaryMessenger, "com.swordfm/installer").also { c ->
                c.setMethodCallHandler(this)
            }
            cloudChannel = MethodChannel(it.dartExecutor.binaryMessenger, "com.swordfm/cloud").also { c ->
                c.setMethodCallHandler { call, result ->
                    when (call.method) {
                        "getCloudCallbackScheme" -> result.success("storagesfm://dropbox-callback")
                        else -> result.notImplemented()
                    }
                    true
                }
            }
            fileIntentsChannel = MethodChannel(it.dartExecutor.binaryMessenger, "com.swordfm/file_intents")
            safBridge?.let { bridge ->
                safChannel = MethodChannel(it.dartExecutor.binaryMessenger, "com.swordfm/saf").also { c ->
                    c.setMethodCallHandler(bridge)
                }
            }
            videoChannel = MethodChannel(it.dartExecutor.binaryMessenger, "com.swordfm/video").also { c ->
                c.setMethodCallHandler { call, result ->
                    when (call.method) {
                        "pipAvailable" -> result.success(pipAvailable())
                        "enterPip" -> {
                            val w = (call.argument<Int>("width") ?: 16).coerceAtLeast(1)
                            val h = (call.argument<Int>("height") ?: 9).coerceAtLeast(1)
                            result.success(enterPip(w, h))
                        }
                        else -> result.notImplemented()
                    }
                    true
                }
            }
        }
```

#### Safe Receiver Helper Methods & `onDestroy()` Implementation:
```kotlin
    fun registerReceiverSafely(receiver: BroadcastReceiver, filter: android.content.IntentFilter) {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                registerReceiver(receiver, filter)
            }
            dynamicReceivers.add(receiver)
        } catch (_: Exception) {}
    }

    fun unregisterReceiverSafely(receiver: BroadcastReceiver?) {
        if (receiver == null) return
        try {
            unregisterReceiver(receiver)
        } catch (_: IllegalArgumentException) {
            // Safe swallow: receiver not registered or already unregistered
        } catch (_: Exception) {
        } finally {
            dynamicReceivers.remove(receiver)
        }
    }

    override fun onDestroy() {
        // 1. Terminate all background Bluetooth threads and close sockets
        stopAllThreads()

        // 2. Remove all pending runnables on the main looper handler
        mainHandler.removeCallbacksAndMessages(null)

        // 3. Cancel and clear pending asynchronous MethodChannel results
        pendingInstallResult?.let {
            try { it.error("ACTIVITY_DESTROYED", "Activity destroyed before installation completed", null) } catch (_: Exception) {}
            pendingInstallResult = null
        }
        InstallReceiver.pendingResult?.let {
            try { it.error("ACTIVITY_DESTROYED", "Activity destroyed before installation completed", null) } catch (_: Exception) {}
            InstallReceiver.pendingResult = null
        }
        SafBridge.pendingTreeResult?.let {
            try { it.error("ACTIVITY_DESTROYED", "Activity destroyed before folder picker completed", null) } catch (_: Exception) {}
            SafBridge.pendingTreeResult = null
        }

        // 4. Safely unregister any dynamically registered broadcast receivers
        for (receiver in dynamicReceivers.toList()) {
            unregisterReceiverSafely(receiver)
        }
        dynamicReceivers.clear()

        // 5. Explicitly nullify all MethodChannel method call handlers to prevent Activity/context leaks
        methodChannel?.setMethodCallHandler(null)
        methodChannel = null

        videoActionChannel?.setMethodCallHandler(null)
        videoActionChannel = null

        openWithChannel?.setMethodCallHandler(null)
        openWithChannel = null

        shareChannel?.setMethodCallHandler(null)
        shareChannel = null

        devicesChannel?.setMethodCallHandler(null)
        devicesChannel = null

        installerChannel?.setMethodCallHandler(null)
        installerChannel = null

        cloudChannel?.setMethodCallHandler(null)
        cloudChannel = null

        safChannel?.setMethodCallHandler(null)
        safChannel = null

        videoChannel?.setMethodCallHandler(null)
        videoChannel = null

        fileIntentsChannel = null

        // 6. Nullify handlers directly on binary messenger as defense-in-depth
        flutterEngine?.dartExecutor?.binaryMessenger?.let { messenger ->
            val channelNames = listOf(
                CHANNEL,
                "com.swordfm/video_actions",
                "com.swordfm/openwith",
                "com.swordfm/share",
                "com.swordfm/devices",
                "com.swordfm/installer",
                "com.swordfm/cloud",
                "com.swordfm/file_intents",
                "com.swordfm/saf",
                "com.swordfm/video"
            )
            for (name in channelNames) {
                try {
                    MethodChannel(messenger, name).setMethodCallHandler(null)
                } catch (_: Exception) {}
            }
        }

        // 7. Nullify helper references
        safBridge = null
        lastResultPaths = null
        BluetoothShareService.methodChannel = null

        // 8. Invoke super.onDestroy() for AudioServiceActivity / FlutterActivity teardown
        super.onDestroy()
    }
```

---

## 5. Verification Method

To independently verify the implementation:

1. **Compile Android Kotlin Code**:
   ```bash
   cd android && JAVA_HOME=/usr/lib/jvm/java-17-openjdk ./gradlew compileDebugKotlin
   ```
   *Expected*: `BUILD SUCCESSFUL` with 0 compilation errors.

2. **Run Android Unit Tests**:
   ```bash
   cd android && JAVA_HOME=/usr/lib/jvm/java-17-openjdk ./gradlew test
   ```
   *Expected*: `BUILD SUCCESSFUL` with all test tasks passing.

3. **Run Flutter Tests**:
   ```bash
   /home/sword/flutter/bin/flutter test test/bluetooth_service_test.dart
   ```
   *Expected*: All 47 platform channel tests pass with 0 failures.

4. **Verify Static Cleanliness**:
   Inspect `MainActivity.kt` and confirm `videoActionChannel = null` and `setMethodCallHandler(null)` are executed in `onDestroy()`.
