# SwordFM R1-R5 Victory Audit Context

## Overview
This skill captures the architectural state, context, and remediation outcomes established during the independent Victory Audit (R1 through R5) of the SwordFM Flutter/Android project. It serves as a verified baseline for the project's integrity, confirming the absence of hardcoded shortcuts, mock facades, and suppressed assertions.

## Architectural Decisions & Verified State

### Android Manifest & Native Layer
- **Deprecated Components Eliminated**: `shortService` and `AuthActivity` have been completely removed from `AndroidManifest.xml`.
- **Storage Intent Routing**: The `storagesfm` deep-link/intent filter has been explicitly mapped under `.MainActivity` in the manifest to handle incoming storage operations.
- **Verified Native Implementations**: `MainActivity.kt` and `BluetoothShareService.kt` contain genuine, fully realized implementations without testing facades.

### Flutter Layer & Entitlements
- **Premium/Donation Architecture**: The legacy `isPremium` boolean flag has been officially deprecated, with exactly one remaining legacy declaration isolated within `entitlement_service.dart`. 
- **Component Integrity**: Key components including `doc_converter.dart`, `main.dart`, `settings_screen.dart`, `premium_gate.dart`, and `donation_service.dart` have undergone full forensic inspection and are structurally sound.

## Testing & Build Environment Tools
- **Test Suite**: The project relies on a comprehensive Flutter test suite containing over 440 tests.
- **Adversarial & Audit Tests**: To prevent regression, the project employs specialized testing files:
  - `test/remediation_audit_test.dart`
  - `test/adversarial_remediation_test.dart`
  - `test/adversarial_challenge_test.dart`
- **Build Requirements**: Android Gradle dry-runs and builds explicitly require Java 17, invoked via `JAVA_HOME=/usr/lib/jvm/java-17-openjdk ./android/gradlew`.
