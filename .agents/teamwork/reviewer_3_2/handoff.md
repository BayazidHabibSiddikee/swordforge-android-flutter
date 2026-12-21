# Review Report & Handoff: Requirements R2, R3, and R5 Remediation

**Reviewer**: `reviewer_3_2` (Independent Reviewer & Adversarial Critic)  
**Date**: 2026-09-25T13:56:30Z  
**Target Scope**: R2 (Digital PDF Extraction BUG-D03), R3 (Deep Link Security SEC-03), R5 (Deprecate Premium User Logic)  
**Project Root**: `/home/sword/Documents/android/SwordFM_Android_V1`  

**Verdict: APPROVE**

---

## 1. Observation

### 1.1 Integrity & Non-Bypass Assessment
Direct inspection of the implementation files and test files showed:
- No hardcoded test responses, fake mock facades, or shortcuts bypassing core logic.
- Source code in `lib/services/doc_converter.dart`, `lib/main.dart`, and `lib/widgets/premium_gate.dart` implements genuine parsing, verification, and UI functionality.
- Tests in `test/remediation_audit_test.dart`, `test/doc_converter_test.dart`, `test/real_pdf_test.dart`, and `test/real_ruet_markdown_test.dart` execute real assertions against generated and real-world PDF files (`ME 3256 Lab Guideline Manual.pdf`).

### 1.2 R2: Restore Digital PDF Extraction (`lib/services/doc_converter.dart`)
- **`fromPdf`** (lines 484–509):
  ```dart
  static Future<String?> fromPdf(String sourcePath) async {
    // 1. Fast pure-Dart text-stream extraction (works for text-layer / digital PDFs)
    try {
      final text = _extractPdfTextSync(sourcePath);
      if (text != null && text.trim().isNotEmpty) {
        final outPath = _resolveOutputPath(sourcePath, '.txt');
        await _writeOutput(outPath, utf8.encode(text));
        return outPath;
      }
    } catch (e) {
      debugPrint('fromPdf digital extraction failed: $e');
    }

    // 2. OCR fallback for scanned / image-only PDFs
    try {
      final ocrText = await _ocrPdf(sourcePath);
      if (ocrText != null && ocrText.trim().isNotEmpty) {
        final outPath = _resolveOutputPath(sourcePath, '.txt');
        await _writeOutput(outPath, utf8.encode(ocrText));
        return outPath;
      }
    } catch (e) {
      debugPrint('fromPdf OCR fallback failed: $e');
    }
    return null;
  }
  ```
  `_extractPdfTextSync(sourcePath)` is called first. Fallback to `_ocrPdf` occurs strictly when digital text extraction returns null, is empty/whitespace, or throws an exception.
- **`toMarkdown`** (lines 1357–1366):
  ```dart
  if (ext == '.pdf') {
    md = _extractPdfMarkdownSync(sourcePath);
    // Fallback: if digital text extraction yielded nothing (scanned/image PDF),
    // use OCR to get text then treat it as plain markdown.
    if (md.trim().isEmpty) {
      final ocrText = await _ocrPdf(sourcePath, onProgress: onProgress);
      md = ocrText ?? '';
    }
  }
  ```
  `_extractPdfMarkdownSync(sourcePath)` is invoked first, falling back to `_ocrPdf` only if `md.trim().isEmpty`.
- **`pdfToText`** (line 988):
  ```dart
  static Future<String?> pdfToText(String pdfPath) => fromPdf(pdfPath);
  ```
  `pdfToText` delegates directly to `fromPdf(pdfPath)` instead of unconditionally calling OCR.

### 1.3 R3: Secure Deep Link File Disclosure (`lib/main.dart`)
- **`_openFileFromIntent`** (lines 287–342):
  - **Input Sanitization & Basic Sanity** (lines 288–292):
    ```dart
    if (path.isEmpty || path.contains('..') || path.contains(String.fromCharCode(0))) {
      debugPrint('Blocked intent: invalid path characters');
      return;
    }
    final file = File(path);
    if (!file.existsSync()) return;
    ```
  - **Safe Symlink Resolution & Sensitive Directory Denial** (lines 298–308):
    ```dart
    try {
      final canonical = file.resolveSymbolicLinksSync();
      final lowerCanonical = canonical.toLowerCase();

      // Unconditionally reject internal private app storage targets
      if (lowerCanonical.contains('/shared_prefs') ||
          lowerCanonical.contains('/databases') ||
          lowerCanonical.contains('/no_backup')) {
        debugPrint('Blocked intent: targeting sensitive internal app storage');
        return;
      }
    ```
  - **Android Sandbox Boundary & Whitelist Validation** (lines 310–342):
    ```dart
      if (Platform.isAndroid) {
        if (lowerCanonical.startsWith('/data/user/') ||
            lowerCanonical.startsWith('/data/data/')) {
          // Only permit the legitimate opened intent cache folder created by MainActivity
          if (!lowerCanonical.contains('/cache/opened/')) {
            debugPrint('Blocked intent: unauthorized internal sandbox target: $canonical');
            return;
          }
        } else {
          // Verify target resides within safe, user-facing shared storage roots
          final allowedRoots = <String>{
            '/storage/emulated/',
            '/sdcard/',
            '/storage/',
            AppPaths.home,
            ...?_volumes?.map((v) => v.path),
          };
          final isAllowed = allowedRoots.any((root) {
            if (root.isEmpty) return false;
            final normalized = root.endsWith('/') ? root : '$root/';
            return canonical.startsWith(normalized) || canonical == root;
          });
          if (!isAllowed) {
            debugPrint('Blocked intent: outside allowed shared storage roots: $canonical');
            return;
          }
        }
      }
    } catch (e) {
      debugPrint('Failed to resolve intent canonical path: $e');
      return;
    }
    ```
  Private app storage directories (`/data/user/`, `/data/data/`, `/shared_prefs`, `/databases`, `/no_backup`) are strictly rejected unless legitimately residing in `/cache/opened/`. External paths must reside within the whitelisted storage roots (`/storage/emulated/`, `/sdcard/`, `/storage/`, `AppPaths.home`, or active volume roots).

### 1.4 R5: Deprecate Premium User Logic
- **`lib/widgets/premium_gate.dart`** (lines 21–26):
  ```dart
  @override
  Widget build(BuildContext context) {
    // Deprecated: Feature access is governed by PointsService points deduction.
    // Subscription/premium checks no longer gate features (R5).
    return child;
  }
  ```
  `PremiumGate` is annotated with `@deprecated` and unconditionally returns `child` without absorbing pointer events or intercepting user clicks.
- **`lib/services/entitlement_service.dart`** (lines 6, 21–22):
  ```dart
  @deprecated
  class EntitlementService extends ChangeNotifier {
  ...
    @deprecated
    bool get isPremium => _entitlement == Entitlement.premium;
  ```
  `isPremium` and `EntitlementService` are annotated `@deprecated`. A codebase-wide search across `lib/` revealed zero other occurrences of `isPremium`—no feature gating or subscription checks remain.
- **`lib/screens/settings_screen.dart`**:
  - Removed `_isPremium` state variable, `_isPremium` gating logic, and the "Premium" badge.
  - Profile avatar background color set unconditionally to `OneDarkColors.cyan`.
  - Added dedicated section "Support & Points" providing "Support Development" and "Points — X pts", wiring directly to `DonationService.showDonateDialog(context)` and `EarnPointsScreen`.
  - Account dialog button "Support / Donate" is always visible and functional.
- **`lib/services/donation_service.dart`** (lines 97–100):
  Dialog explicitly states:
  `"After donating, email your UID/email to support@swordfm.app with your transaction ID. We'll credit +10,000 points to your account within 24 hours."`
  Replaced legacy references to "activate your premium" with the points economy reward (+10,000 pts).
- **`lib/screens/auth_screen.dart` & `lib/screens/help_screen.dart`**:
  Replaced mentions of "premium features" and "premium entitlements" with "cloud sync and backup features".

### 1.5 Independent Test Execution Results
1. `test/remediation_audit_test.dart`:
   - Command: `/home/sword/flutter/bin/flutter test test/remediation_audit_test.dart`
   - Output: `00:02 +7: All tests passed!`
2. `test/doc_converter_test.dart test/real_pdf_test.dart test/real_ruet_markdown_test.dart`:
   - Command: `/home/sword/flutter/bin/flutter test test/doc_converter_test.dart test/real_pdf_test.dart test/real_ruet_markdown_test.dart`
   - Output: `00:02 +44: All tests passed!`
3. Full test suite:
   - Command: `/home/sword/flutter/bin/flutter test`
   - Output: `00:22 +423 ~1: All other tests passed!` (423 passed, 1 skipped fixture test, 0 failures).

---

## 2. Logic Chain

1. **R2 Verification Logic**:
   - The prior regression (BUG-D03) unconditionally redirected all PDF extractions to `_ocrPdf`, causing `PlatformNotSupportedException` on headless platforms and unnecessary latency on text-layer PDFs.
   - Code inspection of `fromPdf`, `toMarkdown`, and `pdfToText` shows that the pure-Dart extraction methods (`_extractPdfTextSync`, `_extractPdfMarkdownSync`) are placed as the primary path.
   - Fallback to OCR only occurs if the extracted text is empty or an exception is thrown.
   - The test suite verified this with both synthetic digital PDFs (`remediation_audit_test.dart`) and real-world multi-page PDFs (`real_pdf_test.dart`, `real_ruet_markdown_test.dart`), extracting content instantly without invoking native OCR plugins.

2. **R3 Verification Logic**:
   - The vulnerability (SEC-03) allowed intent URIs (`swordfm://open?path=...`) to target internal sandbox files such as `/data/user/0/.../shared_prefs/FlutterSharedPreferences.xml`.
   - In `lib/main.dart` `_openFileFromIntent`, paths are checked for `..` and null bytes, then resolved to canonical form via `resolveSymbolicLinksSync()`.
   - The canonical path is tested against sensitive substrings (`/shared_prefs`, `/databases`, `/no_backup`).
   - For Android, `/data/user/` and `/data/data/` paths are blocked unless they reside within the legitimate `/cache/opened/` staging folder created by `MainActivity`. All other paths must match an allowed root prefix (`/storage/emulated/`, `/sdcard/`, `/storage/`, `AppPaths.home`, or mounted volume roots).
   - This prevents internal sandbox leakage while preserving legitimate file opening workflows.

3. **R5 Verification Logic**:
   - The monetization strategy transitioned completely from a binary "premium vs free" gate to an economy managed by `PointsService`.
   - `PremiumGate.build()` unconditionally returns its child widget, verified by widget test `PremiumGate unconditionally returns child without absorbing taps`.
   - `isPremium` has zero functional call sites across `lib/`.
   - Settings, Auth, Help, and Donation screens accurately communicate the +10,000 points reward for donations and direct users to the points balance and earning mechanics.

---

## 3. Caveats

- **No caveats**: The implementations directly address the requirements without regressions, compromises, or mock workarounds.
- **Physical Device OCR**: OCR fallback relies on native platform channels (`pdfx` / Tesseract), which operate on physical devices / emulators; in headless CI / test runners, pure-Dart extraction ensures robust execution without platform errors.

---

## 4. Conclusion

The implementation of Requirements R2, R3, and R5 has been verified through comprehensive code inspection, adversarial analysis, and test suite execution. No integrity violations, facade implementations, or remaining premium gating checks exist. 

**Verdict: APPROVE**

---

## 5. Verification Method

To independently verify this review:

1. **Verify R2, R3, R5 Audit Test**:
   ```bash
   /home/sword/flutter/bin/flutter test test/remediation_audit_test.dart
   ```
   *Expected*: 7 tests pass.

2. **Verify PDF Conversion and Real PDF Extraction**:
   ```bash
   /home/sword/flutter/bin/flutter test test/doc_converter_test.dart test/real_pdf_test.dart test/real_ruet_markdown_test.dart
   ```
   *Expected*: 44 tests pass.

3. **Verify Full Application Test Suite**:
   ```bash
   /home/sword/flutter/bin/flutter test
   ```
   *Expected*: 423 passed, 1 skipped, 0 failures.

4. **Verify Zero Functional `isPremium` Gating**:
   ```bash
   grep -rn "isPremium" lib/
   ```
   *Expected*: Only 1 match in `lib/services/entitlement_service.dart` (deprecated getter).
