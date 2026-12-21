# Execution Plan: Security & Functional Regressions Remediation

## Phase 1: Exploration & Impact Analysis
- [ ] Dispatch Explorer 1: Native Android Security & Manifest (R1 & R4)
  - Inspect `MainActivity.kt` (lines 280-330 for intent caching, 940-965 for BT transfer)
  - Inspect `BluetoothShareService.kt` (lines 175-195 for BT transfer)
  - Inspect `AndroidManifest.xml` (foreground service type for BluetoothShareService, Dropbox AuthActivity)
  - Verify exact line numbers, existing behavior, and exact fix patch requirements.
- [ ] Dispatch Explorer 2: Flutter PDF Extraction & Deep Links (R2 & R3)
  - Inspect `lib/services/doc_converter.dart` (`fromPdf`, `_extractPdfTextSync`, `_extractPdfMarkdownSync`, OCR fallback logic)
  - Inspect `lib/main.dart` (`_openFileFromIntent`, deep link parsing, canonical containment checks)
  - Identify existing unit tests in `test/doc_converter_test.dart` and `test/real_pdf_test.dart`.
- [ ] Dispatch Explorer 3: Deprecate Premium User Logic (R5)
  - Search codebase for all references to `isPremium`, `premium`, `subscription`, `PremiumGate`, `PurchaseService`
  - Enumerate every location where `isPremium` gates features and determine how to decouple it so points deduction is exclusively used.

## Phase 2: Implementation & Verification (Worker)
- [ ] Dispatch Worker to implement remediation across R1-R5:
  - R1: Sanitize filenames in `MainActivity.kt` and `BluetoothShareService.kt`. Strip directory traversal sequences and enforce canonical containment.
  - R2: Restore pure-Dart digital PDF extraction in `DocConverter.dart`. Fallback to OCR only if digital extraction returns null/empty.
  - R3: In `lib/main.dart`, strictly restrict deep link path opening to user-accessible shared storage; reject private app sandbox (`/data/user/0/...`, `/data/data/...`, etc.).
  - R4: Remove `shortService` tag from `BluetoothShareService` in `AndroidManifest.xml`. Move Dropbox OAuth intent filter to `.MainActivity`.
  - R5: Remove explicit `isPremium` subscription checks gating feature access across all screens/widgets, ensuring access relies on points deduction.
- [ ] Worker runs `flutter test` and verifies build integrity and unit test passes.

## Phase 3: Review, Challenge & Forensic Audit
- [ ] Dispatch Reviewer(s) to verify code correctness, style, and interface contracts.
- [ ] Dispatch Challenger(s) to execute adversarial tests on path traversal payloads (`../../`, `..\..\`, URL encoded `%2e%2e`, null bytes, etc.), deep link internal storage bypasses, and PDF digital extraction.
- [ ] Dispatch Forensic Auditor (`teamwork_preview_auditor`) to verify zero integrity violations, no dummy or hardcoded facades.

## Phase 4: Gate Evaluation & Final Delivery
- [ ] Evaluate Gate Status: Reviewers APPROVE + Challengers PASS + Auditor CLEAN.
- [ ] Update `progress.md`, compile final handoff report, and send completion message to Sentinel.
