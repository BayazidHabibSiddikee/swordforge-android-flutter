# Orchestrator 3 Execution Plan

## Objective
Verify the remediation of requirements R1 through R5 in SwordFM Android V1 with high confidence through independent review, adversarial testing, and forensic integrity auditing, then deliver the final package to the Sentinel for the independent Victory Audit.

## Phases

### Phase 1: Review & Verification Dispatch (Reviewers)
- [ ] Dispatch Reviewer 1 (`reviewer_3_1`): Native Android & Manifest Verification (R1 & R4)
  - Inspect `MainActivity.kt`, `BluetoothShareService.kt`, `AndroidManifest.xml`.
  - Validate sanitization, canonical prefix checks, `shortService` removal, and Dropbox intent routing.
  - Run Gradle dry-run build (`JAVA_HOME=/usr/lib/jvm/java-17-openjdk ./android/gradlew -p android assembleDebug --dry-run`).
- [ ] Dispatch Reviewer 2 (`reviewer_3_2`): Flutter Core & Monetization Verification (R2, R3, R5)
  - Inspect `DocConverter.dart`, `main.dart`, `premium_gate.dart`, `settings_screen.dart`, `donation_service.dart`, `entitlement_service.dart`.
  - Validate pure-Dart digital extraction fallback, deep link sandbox path protection, and points-based economy transition.
  - Run full Flutter test suite (`/home/sword/flutter/bin/flutter test`).

### Phase 2: Adversarial Stress Testing (Challengers)
- [ ] Dispatch Challenger 1 (`challenger_3_1`): Security Payloads Challenge
  - Stress test `sanitizeFileName` and path resolution against complex traversal payloads:
    - `../../`, `..\\..\\`, `%2e%2e%2f`, null bytes (`\u0000`), double encoding, absolute paths, empty/blank names.
  - Stress test `_openFileFromIntent` against private sandbox paths (`/data/user/0/...`, `/data/data/...`, symlinks to `shared_prefs`).
- [ ] Dispatch Challenger 2 (`challenger_3_2`): Functional Robustness Challenge
  - Stress test digital PDF extraction vs scanned/malformed PDFs.
  - Verify `PremiumGate` transparency and ensure no UI features are blocked by legacy `isPremium`.

### Phase 3: Forensic Integrity Audit (Auditor)
- [ ] Dispatch Forensic Auditor (`auditor_3_1`):
  - Execute static analysis and AST checks on changed files.
  - Verify zero hardcoded test strings, dummy functions, mocked return values, or shortcuts.
  - Confirm genuine implementations of path sanitization, stream extraction, and OAuth routing.

### Phase 4: Gate Evaluation & Delivery
- [ ] Aggregate reports and populate `GATE_STATUS.md`.
- [ ] Verify Gate passing criteria:
  - All test commands pass.
  - All Reviewers report APPROVE.
  - All Challengers confirm robustness.
  - Forensic Auditor reports CLEAN.
- [ ] Compile final completion deliverable (`handoff.md` and project summary).
- [ ] Notify the Sentinel (`88269abf-57b8-4ba1-8e5b-db1949aaccfb`) via `send_message` so the Victory Audit can proceed.
