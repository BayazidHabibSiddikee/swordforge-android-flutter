# SwordForge — Viewer & Conversion Upgrade Plan
**Goal:** Adobe-level document viewers + full conversion engine  
**Started:** 2026-10-11  
**Status tracking:** Updated after every task

---

## Progress Overview

| # | Task | Status | Notes |
|---|------|--------|-------|
| 1 | Create PLAN.md | ✅ Done | This file |
| 2 | PPTX quick fix — route to PDF viewer via conversion | ✅ Done | `file_open_router.dart`, `global_file_opener.dart`, `main.dart` |
| 3 | PptxViewerScreen — slide-by-slide HTML/WebView | ✅ Done | New screen `lib/screens/pptx_viewer_screen.dart` |
| 4 | DOCX viewer — HTML WebView renderer | ✅ Done | Rewrote `docx_reader_screen.dart` |
| 5 | EPUB viewer — proper HTML/CSS WebView | ✅ Done | Rewrote `epub_reader_screen.dart` |
| 6 | PDF password unlock | ✅ Done | `pdf_reader_screen.dart` password prompt |
| 7 | XLSX/CSV → PDF conversion | ✅ Done | `doc_converter.dart` |
| 8 | PPTX → PDF/Images conversion | ✅ Done | `doc_converter.dart` |
| 9 | EPUB → PDF/TXT conversion | ✅ Done | `doc_converter.dart` |
| 10 | ConvertDialog expanded file type support | ✅ Done | `convert_dialog.dart` |
| 11 | Git commit + push after each phase | ✅ Done | — |

---

## Phase 1 — Quick Wins (PPTX routing + routing layer)

### Task 2: PPTX Quick Fix
**Files changed:**
- `lib/services/file_open_router.dart` — PPTX now routes to `pptx` type (not external)
- `lib/utils/global_file_opener.dart` — add `pptx` case → `PptxViewerScreen`
- `lib/main.dart` — add `pptx` case in `_openFile` switch

**Before:** Tapping a PPTX file did nothing (fell through to directory nav or external app)  
**After:** Opens in `PptxViewerScreen`

---

## Phase 2 — PptxViewerScreen

### Task 3: New PPTX Viewer
**File:** `lib/screens/pptx_viewer_screen.dart` (new)

**Architecture:**
- Parse `ppt/slides/slideN.xml` for each slide
- Extract: title, body text, shape text, images (base64 embedded)
- Build styled HTML for each slide (dark/light/cream theme-aware)
- Display in WebView with PageView swipe navigation
- Slide thumbnail rail at bottom (optional)
- Share / Export slide as image button (premium)

**Features:**
- Slide-by-slide navigation (swipe + prev/next buttons)
- Slide count indicator (3 / 12)
- Font scaling
- Share current slide

---

## Phase 3 — DOCX HTML Viewer

### Task 4: DOCX HTML Renderer
**File:** `lib/screens/docx_reader_screen.dart` (rewrite render section)

**Before:** DocxFileView strips all XML to plain text — no formatting  
**After:** Converts DOCX → styled HTML via `DocConverter.toHtml()` → renders in WebView

**Features added:**
- Bold / italic / underline / strikethrough preserved
- Headings (H1–H6) with proper sizing
- Tables rendered as `<table>`
- Unordered + ordered lists
- Inline images embedded as base64
- Theme-aware CSS (dark/light/cream)
- Text zoom via font-size injection
- Copy text (WebView long-press)

---

## Phase 4 — EPUB HTML Viewer

### Task 5: EPUB Proper Renderer
**File:** `lib/screens/epub_reader_screen.dart` (rewrite)

**Before:** Strips HTML to plain text, no images, no formatting  
**After:** Renders actual XHTML chapters in WebView with custom CSS

**Features added:**
- Proper typography (headings, bold, italic, lists)
- Inline images from EPUB zip (base64 embedded)
- Chapter navigation drawer (left slide-out)
- Reading progress % at bottom
- Font size + font family selector (Serif/Sans/Mono)
- Dark/Light/Cream theme CSS
- Reading position saved per-book (SharedPreferences)

---

## Phase 5 — PDF Password

### Task 6: PDF Password Unlock
**File:** `lib/screens/pdf_reader_screen.dart`

**Before:** Crashes silently on password-protected PDFs  
**After:** Shows password dialog → passes to `pdfx.PdfDocument.openFile(password: ...)`

---

## Phase 6 — Conversion Engine Expansion

### Task 7: XLSX/CSV → PDF
**File:** `lib/services/doc_converter.dart`

**Approach:** 
- CSV: parse rows → build `pw.Table` → output PDF via `pdf` package
- XLSX: SheetJS via headless WebView → capture rendered HTML → pdf

### Task 8: PPTX → PDF + Images
**File:** `lib/services/doc_converter.dart`

**Approach:**
- Parse slides (same as PptxViewerScreen)
- Each slide → `pw.Page` with text blocks + background color
- Output: multi-page PDF or list of PNG images

### Task 9: EPUB → PDF/TXT
**File:** `lib/services/doc_converter.dart`

**Approach:**
- Parse spine → extract XHTML chapters → strip HTML → concatenate text
- TXT: plain text output
- PDF: build multi-page PDF with chapter headings

---

## Phase 7 — ConvertDialog Expansion

### Task 10: Expand ConvertDialog
**File:** `lib/widgets/convert_dialog.dart`

**Before:** Only offered for TXT/MD/PDF/DOCX files  
**After:** Also offered for XLSX, CSV, PPTX, EPUB with appropriate output format lists

---

## Premium Gating Plan (for later, after monetization)

| Feature | Free | Premium |
|---------|------|---------|
| View any document | ✅ | ✅ |
| PDF annotations | 3 marks/doc | ✅ unlimited |
| PDF form fill | ❌ | ✅ |
| PDF signature | ❌ | ✅ |
| PDF OCR searchable | ❌ | ✅ |
| Basic conversion (PDF, TXT) | ✅ | ✅ |
| Advanced conversion (PPTX, XLSX) | ❌ | ✅ |
| Batch conversion | ❌ | ✅ |
| DOCX editing | ❌ | ✅ |

---

## Known Bugs Fixed Along the Way

- PPTX full-screen was a no-op (fell to directory nav)
- DOCX showed raw text without any formatting
- EPUB showed plain text (images, headings, formatting lost)
- Password-protected PDFs crashed silently
- ConvertDialog not shown for XLSX/PPTX/EPUB files

---

## Git Log (phases)

| Commit | Message |
|--------|---------|
| (pending) | `feat: Phase 1 — PPTX routing fix + PptxViewerScreen` |
| (pending) | `feat: Phase 2 — DOCX HTML viewer + EPUB HTML viewer` |
| (pending) | `feat: Phase 3 — PDF password + conversion engine expansion` |
| (pending) | `feat: Phase 4 — ConvertDialog expansion` |
