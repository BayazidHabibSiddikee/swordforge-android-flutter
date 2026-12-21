# BRIEFING — 2026-09-25T09:39:00Z

## Mission
Investigate R2 (Restore Digital PDF Extraction, BUG-D03) and R3 (Secure Deep Link File Disclosure, SEC-03) in SwordFM Android, providing exact evidence and implementation designs.

## 🔒 My Identity
- Archetype: explorer
- Roles: investigator, synthesizer
- Working directory: /home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/explorer_r2_r3_1
- Original parent: 7f0e6c51-c2f9-4335-b895-af195eb6a488
- Milestone: M2 - Phase 1 Exploration (R2 & R3)

## 🔒 Key Constraints
- Read-only investigation — do NOT implement changes in source code
- Files for content delivery, Messages for coordination
- Keep handoff self-contained following 5-component handoff report protocol

## Current Parent
- Conversation ID: 7f0e6c51-c2f9-4335-b895-af195eb6a488
- Updated: 2026-09-25T09:39:00Z

## Investigation State
- **Explored paths**:
  - `lib/services/doc_converter.dart` (lines 80-110, 190-210, 245-275, 480-530, 975-1035, 1080-1170, 1330-1370, 1440-1650, 2480-2560)
  - `lib/services/ocr_service.dart` (lines 1-236)
  - `lib/main.dart` (lines 200-240, 265-370, 495-535)
  - `android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt` (lines 210-320, 480-520)
  - `android/app/src/main/AndroidManifest.xml` (lines 170-195)
  - `test/doc_converter_test.dart` and `test/real_pdf_test.dart`
- **Key findings**:
  - BUG-D03: `fromPdf`, `toMarkdown`, and `pdfToText` unconditionally invoked OCR via `pdfx` and Tesseract, bypassing `_extractPdfTextSync` and `_extractPdfMarkdownSync`. This triggers `PlatformNotSupportedException` during `flutter test` and causes 5+ minute delays on real devices.
  - SEC-03: `_openFileFromIntent` only blocked `..` and null bytes, failing to enforce storage root containment. Browsable deep links `swordfm://open?path=...` can read private internal app storage (`/data/user/0/.../shared_prefs/...`).
- **Unexplored areas**: None in R2 & R3 scope.

## Key Decisions Made
- Confirmed test failure reproductions via `/home/sword/flutter/bin/flutter test test/doc_converter_test.dart` and `test/real_pdf_test.dart`.
- Designed three-point restoration for R2 (`fromPdf`, `toMarkdown`, `pdfToText`).
- Designed defensive canonical containment check for R3 with exception handling and multi-user/SD card support.

## Artifact Index
- DISPATCH.md — Dispatch log
- progress.md — Liveness heartbeat and milestone tracking
- handoff.md — Final investigation report
