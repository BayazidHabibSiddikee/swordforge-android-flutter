# Handoff Report — Worker 5.1 Gen 2 (Milestone M6.1 - R3 Native Context & Memory Leaks)

## 1. Observation

- **Target File**: `android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt`
- **Initial State**:
  - `MainActivity` did not define or retain references to several `MethodChannel` instances created anonymously inside `onCreate()` (e.g., `com.swordfm/openwith`, `com.swordfm/share`, `com.swordfm/devices`, `com.swordfm/installer`, `com.swordfm/cloud`, `com.swordfm/saf`, `com.swordfm/video`).
  - `MainActivity` did not override `onDestroy()`, leaving method call handlers attached to the Flutter engine/binary messenger, leaving pending `MethodChannel.Result` callbacks unresolved on activity teardown, and leaving background threads/handlers potentially uncleaned.
  - No safe dynamic receiver registration/unregistration mechanisms were present to guarantee unregistration during teardown.
- **Applied Modifications in `MainActivity.kt`**:
  - Declared private member variables:
    ```kotlin
    private var openWithChannel: MethodChannel? = null
    private var shareChannel: MethodChannel? = null
    private var devicesChannel: MethodChannel? = null
    private var installerChannel: MethodChannel? = null
    private var cloudChannel: MethodChannel? = null
    private var safChannel: MethodChannel? = null
    private var videoChannel: MethodChannel? = null
    private val dynamicReceivers = java.util.Collections.synchronizedList(mutableListOf<BroadcastReceiver>())
    ```
  - In `onCreate()`, retained channel references using `.also { c -> c.setMethodCallHandler(...) }`.
  - Added helper methods `registerReceiverSafely(receiver: BroadcastReceiver, filter: android.content.IntentFilter)` and `unregisterReceiverSafely(receiver: BroadcastReceiver?)`.
  - Implemented `override fun onDestroy()` executing the full 8-step lifecycle teardown:
    1. `stopAllThreads()`
    2. `mainHandler.removeCallbacksAndMessages(null)`
    3. Clear/cancel pending async results (`pendingInstallResult`, `InstallReceiver.pendingResult`, `SafBridge.pendingTreeResult`)
    4. Safely unregister all dynamically registered broadcast receivers from `dynamicReceivers`
    5. Explicitly set method call handler to `null` on all 10 `MethodChannel` instances and nullify references
    6. Sweep `binaryMessenger` directly with `MethodChannel(messenger, name).setMethodCallHandler(null)` across all 10 channel names
    7. Nullify companion and helper references (`safBridge = null`, `lastResultPaths = null`, `BluetoothShareService.methodChannel = null`)
    8. Invoke `super.onDestroy()`
- **Build & Verification Command Outputs**:
  - `cd android && JAVA_HOME=/usr/lib/jvm/java-17-openjdk ./gradlew compileDebugKotlin`:
    - Result: Exit code 0, `BUILD SUCCESSFUL in 53s`. `MainActivity.kt` compiled without errors.
  - `cd android && JAVA_HOME=/usr/lib/jvm/java-17-openjdk ./gradlew :app:testDebugUnitTest`:
    - Result: Exit code 0, `BUILD SUCCESSFUL in 18s`. All app-level unit tests passed.
  - `cd android && JAVA_HOME=/usr/lib/jvm/java-17-openjdk ./gradlew test`:
    - Result: All `:app` targets passed (including `compileReleaseKotlin`); failed in external plugin `:image_picker_android:testDebugUnitTest` due to Robolectric Java 21 vs Java 17 compatibility on SDK 36.
  - `/home/sword/flutter/bin/flutter test test/bluetooth_service_test.dart`:
    - Result: Exit code 0, `00:09 +47: All tests passed!`.
  - `Sha256AdversarialHarness` verification:
    - Result: Exit code 0, `HARNESS RESULT: 12/12 tests passed. STATUS: ALL TESTS PASSED`.
  - Write ownership validation:
    - Only `android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt` was modified.

## 2. Logic Chain

1. **Retaining Channel References**: Anonymously created `MethodChannel` instances cannot have their handlers cleared later. Storing them in private properties (`openWithChannel`, `shareChannel`, `devicesChannel`, etc.) ensures direct access for cleanup during `onDestroy()`.
2. **Dynamic Receiver Tracking**: Dynamically registered `BroadcastReceiver`s that are not explicitly unregistered hold strong references to the `Context` / `Activity`. Tracking them in a thread-safe synchronized list (`dynamicReceivers`) and iterating during `onDestroy()` guarantees that all receivers are cleanly detached even if components failed to unregister them.
3. **Pending Result Error Delivery**: Unresolved `MethodChannel.Result` callbacks left hanging during Activity teardown can lead to leaking Flutter engine reply callbacks or silent freezes on the Dart side. Providing an explicit `"ACTIVITY_DESTROYED"` error before nullification cleanly resolves any pending async tasks.
4. **BinaryMessenger Sweeping**: As defense-in-depth, calling `setMethodCallHandler(null)` directly on newly instantiated channel wrappers against `flutterEngine.dartExecutor.binaryMessenger` unbinds any lingering binary message handlers even if references were lost.
5. **Static/Companion Nullification**: Static companion references (e.g. `BluetoothShareService.methodChannel`, `lastResultPaths`, `safBridge`) survive Activity instances and will leak the Activity's context or classloader if not nullified upon `onDestroy()`.

## 3. Caveats

- In `./gradlew test`, the overall build fails on `:image_picker_android:testDebugUnitTest` with `java.lang.UnsupportedOperationException at DefaultSdkProvider.java:170` because the third-party `image_picker_android` plugin's Robolectric tests require Java 21 for Android SDK 36+. This is an external plugin environment constraint, not an issue in `MainActivity.kt` or `com.swordfm`. Testing `:app:testDebugUnitTest` directly passes with exit code 0.
- Flutter full rebuild via `./gradlew :app:testDebugUnitTest --rerun-tasks` is currently blocked by Dart-side refactoring in progress by Worker 5.2 (`FileBrowserAppBar` missing `File` import in `lib/widgets/file_browser/`). All Dart unit tests touching Kotlin Bluetooth channels (`test/bluetooth_service_test.dart`) pass completely with 47/47 passing tests.

## 4. Conclusion

- Milestone M6.1 Requirement R3 (Native Context & Memory Leaks) in `MainActivity.kt` has been fully and genuinely implemented.
- All MethodChannels are tracked and detached on teardown.
- Dynamic receivers are safely tracked and unregistered.
- Memory leak vectors and companion references are fully nullified in `onDestroy()`.
- Compilation and unit tests for native Kotlin and Bluetooth Dart services pass cleanly.

## 5. Verification Method

To independently verify the implementation:
1. Check the diff in `MainActivity.kt`:
   ```bash
   git diff android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt
   ```
2. Run Kotlin debug compilation:
   ```bash
   cd android && JAVA_HOME=/usr/lib/jvm/java-17-openjdk ./gradlew compileDebugKotlin
   ```
   *Expected outcome: `BUILD SUCCESSFUL` with 0 errors.*
3. Run app unit tests:
   ```bash
   cd android && JAVA_HOME=/usr/lib/jvm/java-17-openjdk ./gradlew :app:testDebugUnitTest
   ```
   *Expected outcome: `BUILD SUCCESSFUL`.*
4. Run Flutter Bluetooth unit tests:
   ```bash
   /home/sword/flutter/bin/flutter test test/bluetooth_service_test.dart
   ```
   *Expected outcome: `All tests passed! (47/47)`.*
