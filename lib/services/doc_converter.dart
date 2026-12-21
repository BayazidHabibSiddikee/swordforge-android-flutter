import 'dart:convert';
import 'package:flutter/foundation.dart' show debugPrint;
import 'dart:io';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfx/pdfx.dart' as pdfx;
import 'docx_reader.dart';
import 'pptx_parser.dart';
import 'epub_parser.dart';
import 'ocr_service.dart';
import '../utils/constants.dart' show AppPaths;
import '../utils/safe_file_writer.dart';

/// Document conversion utilities for SwordForge Android.
///
/// Provides Markdown -> HTML, Markdown -> plain text, Markdown -> PDF, and
/// Markdown -> DOCX conversion entirely in Dart (no native helpers required).
/// PDF export uses the `pdf` package; DOCX export is built as a real OOXML
/// (ZIP) document via the `archive` package.
///
/// ADDITIONAL CONVERSIONS:
/// - PDF → Images (PNG/JPEG) per page
/// - Images → PDF (combine multiple images)
/// - PDF → Text (with OCR fallback for scanned PDFs)
/// - Image → Text (OCR)
/// - Image → Image (format conversion, resize, etc.)
class DocConverter {
  /// Output formats offered by the convert dialogs (single + batch).
  static const List<String> outputFormats = [
    'PDF',
    'DOCX',
    'HTML',
    'TXT',
    'Markdown',
    'Images (PNG)',
    'Images (JPEG)',
  ];

  /// Converts one file to [format] (one of [outputFormats]).
  ///
  /// Routes through the markdown round-trip for DOCX/PDF sources exactly like
  /// the Convert dialog does, so batch and single-file conversion agree.
  /// Returns the output path, or null when the source is not convertible or
  /// the conversion produced nothing. Never throws.
  static Future<String?> convertOne(
    String sourcePath,
    String format, {
    void Function(int, int)? onProgress,
  }) async {
    try {
      if (!canConvert(sourcePath)) return null;
      final lower = sourcePath.toLowerCase();
      final isDocx = lower.endsWith('.docx');
      final isPdf = lower.endsWith('.pdf');
      final isImage = _isImageFile(sourcePath);

      switch (format) {
        case 'PDF':
          if (isDocx) {
            final md = await toMarkdown(sourcePath, onProgress: onProgress);
            return md != null ? await toPdf(md) : null;
          }
          if (isImage) {
            return await imageToPdf(sourcePath);
          }
          return await toPdf(sourcePath);
        case 'DOCX':
          if (isPdf) {
            // PDF → DOCX: render each page as PNG and embed in DOCX so that
            // images, charts, and mixed content are all preserved faithfully.
            return await pdfToDocx(sourcePath, onProgress: onProgress);
          }
          if (isDocx) {
            final md = await toMarkdown(sourcePath, onProgress: onProgress);
            return md != null ? await toDocx(md) : null;
          }
          return await toDocx(sourcePath);
        case 'HTML':
          if (isPdf || isDocx) {
            final md = await toMarkdown(sourcePath, onProgress: onProgress);
            return md != null ? await markdownFileToHtml(md) : null;
          }
          return await markdownFileToHtml(sourcePath);
        case 'Markdown':
        case 'MD':
          return await toMarkdown(sourcePath, onProgress: onProgress);
        case 'TXT':
          if (isDocx) return await fromDocx(sourcePath);
          if (isPdf) return await pdfToText(sourcePath);
          if (isImage) return await imageToText(sourcePath);
          return await toText(sourcePath);
        case 'Images (PNG)':
          if (isPdf) return (await pdfToImages(sourcePath))?.first;
          return null;
        case 'Images (JPEG)':
          if (isPdf) return (await pdfToImages(sourcePath, jpeg: true))?.first;
          return null;
        default:
          return null;
      }
    } catch (e) {
      debugPrint('convertOne failed for $sourcePath → $format: $e');
      return null;
    }
  }

  /// Check if file is an image by extension
  static bool _isImageFile(String path) {
    final ext = p.extension(path).toLowerCase();
    return [
      '.png',
      '.jpg',
      '.jpeg',
      '.gif',
      '.bmp',
      '.webp',
      '.tiff',
      '.tif',
    ].contains(ext);
  }

  /// Converts [sources] to [format] one after another, reporting progress.
  ///
  /// Sequential (not parallel): conversions are CPU-bound isolates + disk
  /// writes, and parallel runs spike memory on large PDFs. [onProgress]
  /// receives (done, total) after each file. Returns per-source results in
  /// input order.
  static Future<List<BatchConvertResult>> convertBatch(
    List<String> sources,
    String format, {
    void Function(int done, int total)? onProgress,
  }) async {
    final results = <BatchConvertResult>[];
    for (var i = 0; i < sources.length; i++) {
      final src = sources[i];
      final out = await convertOne(src, format);
      results.add(
        BatchConvertResult(
          sourcePath: src,
          outputPath: out,
          error: out == null ? 'Conversion produced no output.' : null,
        ),
      );
      onProgress?.call(i + 1, sources.length);
    }
    return results;
  }

  /// Converts a Markdown/text file to a real PDF, writing `<base>.pdf` next to
  /// the source. Returns the output path, or null if the source is not
  /// convertible or missing.
  ///
  /// Supported Markdown constructs: headings (h1-h6), paragraphs, fenced and
  /// inline code, unordered lists, ordered lists, blockquotes, and horizontal
  /// rules.
  static Future<String?> toPdf(String sourcePath) async {
    if (sourcePath.toLowerCase().endsWith('.pptx')) return await _pptxToPdf(sourcePath);
    if (!canConvert(sourcePath)) return null;
    final file = File(sourcePath);
    if (!await file.exists()) return null;
    try {
      final content = await _readSourceText(sourcePath);
      final bytes = await _buildPdfBytes(
        _preprocessForMarkdown(sourcePath, content),
      );
      final outPath = _resolveOutputPath(sourcePath, '.pdf');
      await _writeOutput(outPath, bytes);
      return outPath;
    } catch (e) {
      // Surface the real reason instead of silently returning null.
      debugPrint('toPdf failed for $sourcePath: $e');
      return null;
    }
  }

  /// Converts a Markdown/text file to a real DOCX (OOXML ZIP), writing
  /// `<base>.docx` next to the source. Returns the output path, or null if the
  /// source is not convertible or missing.
  static Future<String?> toDocx(String sourcePath) async {
    if (!canConvert(sourcePath)) return null;
    final file = File(sourcePath);
    if (!await file.exists()) return null;
    try {
      final content = await _readSourceText(sourcePath);
      final bytes = await _buildDocxBytes(
        _preprocessForMarkdown(sourcePath, content),
      );
      final outPath = _resolveOutputPath(sourcePath, '.docx');
      await _writeOutput(outPath, bytes);
      return outPath;
    } catch (e) {
      debugPrint('toDocx failed for $sourcePath: $e');
      return null;
    }
  }

  /// Converts a file to plain text (Markdown stripped). PDF sources are
  /// handled by [fromPdf] (crude text extraction from content streams).
  /// XLSX sources emit tab-separated rows per sheet (cleaner than piping a
  /// markdown table through the stripper).
  static Future<String?> toText(String sourcePath) async {
    if (sourcePath.toLowerCase().endsWith('.pdf')) return fromPdf(sourcePath);
    if (!canConvert(sourcePath)) return null;
    final file = File(sourcePath);
    if (!await file.exists()) return null;
    try {
      if (sourcePath.toLowerCase().endsWith('.xlsx')) {
        return await _xlsxToText(sourcePath);
      }
      final content = await _readSourceText(sourcePath);
      final text = markdownToText(_preprocessForMarkdown(sourcePath, content));
      final outPath = _resolveOutputPath(sourcePath, '.txt');
      await _writeOutput(outPath, utf8.encode(text));
      return outPath;
    } catch (e) {
      debugPrint('toText failed for $sourcePath: $e');
      return null;
    }
  }

  static Future<String?> _xlsxToText(String sourcePath) async {
    try {
      final bytes = await File(sourcePath).readAsBytes();
      final sheets = parseXlsxSheets(bytes);
      final buf = StringBuffer();
      for (final entry in sheets.entries) {
        final rows = entry.value
            .where((r) => r.any((c) => c.isNotEmpty))
            .toList();
        if (rows.isEmpty) continue;
        buf.writeln('## ${entry.key}');
        for (final row in rows) {
          buf.writeln(row.join('\t'));
        }
        buf.writeln();
      }
      final text = buf.toString().trim();
      if (text.isEmpty) return null;
      final outPath = _resolveOutputPath(sourcePath, '.txt');
      await _writeOutput(outPath, utf8.encode(text));
      return outPath;
    } catch (e) {
      debugPrint('_xlsxToText failed for $sourcePath: $e');
      return null;
    }
  }

  /// Reads any convertible source as text. `.docx` sources are ZIP binaries —
  /// the text is pulled from `word/document.xml`; everything else is decoded
  /// as UTF-8 with malformed bytes tolerated (previously a strict
  /// `readAsString` threw FormatException on DOCX or non-UTF-8 files, making
  /// conversion fail).
  static Future<String> _readSourceText(String sourcePath) async {
    final ext = p.extension(sourcePath).toLowerCase();
    if (ext == '.docx') {
      try {
        final doc = await DocxReader.parse(sourcePath);
        return _docxBlocksToMarkdown(doc);
      } catch (e) {
        debugPrint('_readSourceText docx failed: $e');
        return '';
      }
    }
    if (ext == '.pdf') {
      return _extractPdfTextSync(sourcePath) ?? '';
    }
    if (ext == '.epub') {
      try {
        final chapters = await EpubParser.parse(sourcePath);
        final buf = StringBuffer();
        for (final chap in chapters) {
          buf.writeln('# ${chap.title}');
          buf.writeln();
          buf.writeln(EpubParser.stripHtml(chap.html));
          buf.writeln();
        }
        return buf.toString();
      } catch (e) {
        debugPrint('_readSourceText epub failed: $e');
        return '';
      }
    }
    if (ext == '.pptx') {
      try {
        final slides = await Future(() => PptxParser.parse(sourcePath));
        final buf = StringBuffer();
        for (final slide in slides) {
          if (slide.title.isNotEmpty) {
            buf.writeln('# ${slide.title}');
            buf.writeln();
          }
          for (final l in slide.bodyLines) {
            buf.writeln(l);
          }
          buf.writeln();
        }
        return buf.toString();
      } catch (e) {
        debugPrint('_readSourceText pptx failed: $e');
        return '';
      }
    }
    if (ext == '.xlsx') {
      // Binary OOXML ZIP — parse sheets to a markdown table so every
      // downstream builder (PDF/DOCX/HTML/MD) renders real tables.
      try {
        final bytes = await File(sourcePath).readAsBytes();
        return _xlsxToMarkdown(bytes);
      } catch (e) {
      debugPrint('Warning: ignored exception $e');
        return '';
      }
    }
    final bytes = await File(sourcePath).readAsBytes();
    return utf8.decode(bytes, allowMalformed: true);
  }

  // ---------------------------------------------------------------------------
  // XLSX sheet pipeline (pure Dart, no SheetJS — conversions run headless)
  //
  // An .xlsx is a ZIP: xl/sharedStrings.xml holds dedup'd strings referenced
  // by index, xl/worksheets/sheetN.xml holds rows of cells, xl/workbook.xml
  // maps sheet names. Cell `t` kinds: s = shared-string index, str = formula
  // result string, inlineStr = inline rich text, b = boolean, e = error,
  // n (or absent) = number. Dates are serial numbers — emitted raw with the
  // limitation documented (matching the viewer's SheetJS raw-value display).
  // ---------------------------------------------------------------------------

  /// Parses XLSX [bytes] into per-sheet row grids. Returns
  /// `{sheetName: [[cell, …], …]}` with ragged rows padded to equal width.
  /// Never throws — corrupt input yields an empty map.
  static Map<String, List<List<String>>> parseXlsxSheets(List<int> bytes) {
    try {
      return _parseXlsxSheets(bytes);
    } catch (e) {
      debugPrint('Warning: ignored exception $e');
      return {};
    }
  }

  static Map<String, List<List<String>>> _parseXlsxSheets(List<int> bytes) {
    final archive = ZipDecoder().decodeBytes(bytes);

    List<int>? findBytes(String name) {
      final f = archive.files.where((e) => e.name == name).firstOrNull;
      final b = f?.readBytes();
      return b;
    }

    // --- Shared strings -----------------------------------------------------
    final sharedStrings = <String>[];
    final ssBytes = findBytes('xl/sharedStrings.xml');
    if (ssBytes != null) {
      final ssXml = utf8.decode(ssBytes, allowMalformed: true);
      // Each <si> is one shared string; concatenate its <t> runs (rich-text
      // runs split a single string across several <t> elements).
      for (final si in RegExp(r'<si>([\s\S]*?)</si>').allMatches(ssXml)) {
        final runs = RegExp(r'<t[^>]*>([^<]*)</t>')
            .allMatches(si.group(1)!)
            .map((m) => _xmlUnescape(m.group(1) ?? ''))
            .join();
        sharedStrings.add(runs);
      }
    }

    // --- Sheet names ----------------------------------------------------------
    final sheetNames = <String, String>{}; // sheetId-ish key → display name
    final wbBytes = findBytes('xl/workbook.xml');
    if (wbBytes != null) {
      final wbXml = utf8.decode(wbBytes, allowMalformed: true);
      var n = 0;
      for (final m in RegExp(r'<sheet[^>]*>').allMatches(wbXml)) {
        n++;
        final tag = m.group(0)!;
        final name = RegExp(r'name="([^"]*)"').firstMatch(tag)?.group(1);
        final sheetId = RegExp(r'sheetId="(\d+)"').firstMatch(tag)?.group(1);
        sheetNames[sheetId ?? '$n'] = _xmlUnescape(name ?? 'Sheet$n');
      }
    }

    // --- Worksheets -----------------------------------------------------------
    final sheets = <String, List<List<String>>>{};
    final sheetFiles =
        archive.files
            .where(
              (f) =>
                  f.name.startsWith('xl/worksheets/sheet') &&
                  f.name.endsWith('.xml'),
            )
            .toList()
          ..sort((a, b) => a.name.compareTo(b.name));
    var fallbackN = 0;
    for (final sheetFile in sheetFiles) {
      fallbackN++;
      final sheetBytes = sheetFile.readBytes();
      if (sheetBytes == null) continue;
      final xml = utf8.decode(sheetBytes, allowMalformed: true);
      final rows = _parseSheetRows(xml, sharedStrings);
      if (rows.isEmpty) continue;
      // Map sheetN.xml → workbook order name when available.
      final m = RegExp(r'sheet(\d+)\.xml$').firstMatch(sheetFile.name);
      final key = m?.group(1) ?? '$fallbackN';
      sheets[sheetNames[key] ?? 'Sheet$fallbackN'] = rows;
    }
    return sheets;
  }

  /// Parses one worksheet XML into a padded row grid.
  static List<List<String>> _parseSheetRows(
    String xml,
    List<String> sharedStrings,
  ) {
    // Sparse grid keyed by (row, col) — XLSX omits empty trailing cells, so
    // column index comes from the cell reference (e.g. C5 → col 2), not from
    // child order.
    final cells = <int, Map<int, String>>{};
    var maxCol = -1;
    for (final rowM in RegExp(r'<row[^>]*>([\s\S]*?)</row>').allMatches(xml)) {
      final rowTag = rowM.group(0)!;
      final rowNum = int.tryParse(
        RegExp(r'r="(\d+)"').firstMatch(rowTag)?.group(1) ?? '',
      );
      if (rowNum == null) continue;
      final rowIdx = rowNum - 1;
      for (final cM in RegExp(
        r'<c(\s[^>]*)?>([\s\S]*?)</c>',
      ).allMatches(rowM.group(1)!)) {
        final attrs = cM.group(1) ?? '';
        final body = cM.group(2) ?? '';
        final ref = RegExp(r'r="([A-Z]+)\d+"').firstMatch(attrs)?.group(1);
        if (ref == null) continue;
        final colIdx = _colLettersToIndex(ref);
        final kind = RegExp(r't="([a-zA-Z]+)"').firstMatch(attrs)?.group(1);
        final value = _xlsxCellValue(kind, body, sharedStrings);
        (cells[rowIdx] ??= {})[colIdx] = value;
        if (colIdx > maxCol) maxCol = colIdx;
      }
      // Self-closing <c …/> (empty cells) carry no value — skipped; padding
      // below fills them with ''.
    }
    if (cells.isEmpty || maxCol < 0) return [];
    final maxRow = cells.keys.reduce((a, b) => a > b ? a : b);
    return List.generate(maxRow + 1, (r) {
      final row = cells[r] ?? {};
      return List.generate(maxCol + 1, (c) => row[c] ?? '');
    });
  }

  static String _xlsxCellValue(
    String? kind,
    String body,
    List<String> sharedStrings,
  ) {
    switch (kind) {
      case 's':
        final idx = int.tryParse(
          RegExp(r'<v>([^<]*)</v>').firstMatch(body)?.group(1) ?? '',
        );
        if (idx != null && idx >= 0 && idx < sharedStrings.length) {
          return sharedStrings[idx];
        }
        return '';
      case 'inlineStr':
        return RegExp(
          r'<t[^>]*>([^<]*)</t>',
        ).allMatches(body).map((m) => _xmlUnescape(m.group(1) ?? '')).join();
      case 'str':
        // Formula-string result: <v> holds the cached text.
        return _xmlUnescape(
          RegExp(r'<v>([^<]*)</v>').firstMatch(body)?.group(1) ?? '',
        );
      case 'b':
        return (RegExp(r'<v>([^<]*)</v>').firstMatch(body)?.group(1) ?? '') ==
                '1'
            ? 'TRUE'
            : 'FALSE';
      case 'e':
        return '';
      default:
        // n or absent: numeric (or date serial — emitted raw).
        return _xmlUnescape(
          RegExp(r'<v>([^<]*)</v>').firstMatch(body)?.group(1) ?? '',
        );
    }
  }

  static int _colLettersToIndex(String letters) {
    var idx = 0;
    for (var i = 0; i < letters.length; i++) {
      idx = idx * 26 + (letters.codeUnitAt(i) - 0x40); // A=1 …
    }
    return idx - 1;
  }

  static String _xmlUnescape(String s) => s
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'");

  /// Renders parsed [sheets] as markdown (one `## name` + table per sheet).
  /// Empty grids yield '' so callers can distinguish "no data".
  static String xlsxSheetsToMarkdown(Map<String, List<List<String>>> sheets) {
    final buf = StringBuffer();
    for (final entry in sheets.entries) {
      final rows = entry.value
          .where((r) => r.any((c) => c.isNotEmpty))
          .toList();
      if (rows.isEmpty) continue;
      buf.writeln('## ${entry.key}');
      buf.writeln();
      String cell(String s) => s.trim().replaceAll('|', '\\|');
      buf.writeln('| ${rows.first.map(cell).join(' | ')} |');
      buf.writeln('|${rows.first.map((_) => '---').join('|')}|');
      for (final row in rows.skip(1)) {
        buf.writeln('| ${row.map(cell).join(' | ')} |');
      }
      buf.writeln();
    }
    return buf.toString().trim();
  }

  static String _xlsxToMarkdown(List<int> bytes) =>
      xlsxSheetsToMarkdown(parseXlsxSheets(bytes));

  /// Extracts the plain text of a `.pdf` file, writing `<base>.txt` next to
  /// the source. Text is recovered by decompressing the FlateDecode content
  /// streams and pulling the literal strings from the text-showing operators
  /// (Tj / TJ). For image-only / scanned PDFs where that yields nothing,
  /// falls back to Tesseract OCR (requires the bundled eng.traineddata).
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

  /// Converts a PDF to images (one image file per page).
  ///
  /// Returns a list of output image paths (PNG by default, or JPEG if [jpeg]
  /// is true). Each image is named `<base>_page_<n>.<ext>` in the same
  /// directory as the source (or the cache dir if the source dir is not
  /// writable). Returns null if the PDF cannot be opened.
  ///
  /// [dpi] controls render resolution (default 150, typical range 72–300).
  /// Higher DPI = better quality but larger files and slower rendering.
  static Future<List<String>?> pdfToImages(
    String pdfPath, {
    bool jpeg = false,
    int dpi = 150,
    void Function(int page, int total)? onProgress,
  }) async {
    final file = File(pdfPath);
    if (!await file.exists()) return null;

    final ext = jpeg ? 'jpg' : 'png';
    final stem = p.basenameWithoutExtension(pdfPath);
    final sourceDir = p.dirname(pdfPath);

    pdfx.PdfDocument? doc;
    try {
      doc = await pdfx.PdfDocument.openFile(pdfPath);
    } catch (e) {
      debugPrint('pdfToImages: cannot open $pdfPath: $e');
      return null;
    }

    try {
      final result = <String>[];
      final tmp = await Directory.systemTemp.createTemp('swordfm_img_');
      for (var i = 1; i <= doc.pagesCount; i++) {
        onProgress?.call(i, doc.pagesCount);
        final page = await doc.getPage(i);
        final renderDpi = dpi.toDouble();
        final pageW = (page.width * renderDpi / 72.0);
        final pageH = (page.height * renderDpi / 72.0);
        final img = await page.render(
          width: pageW,
          height: pageH,
          format: jpeg
              ? pdfx.PdfPageImageFormat.jpeg
              : pdfx.PdfPageImageFormat.png,
          quality: jpeg ? 90 : 100,
          backgroundColor: '#FFFFFF',
        );
        await page.close();
        if (img == null || img.bytes.isEmpty) continue;
        final outName = '$stem${_pageSuffix(i)}.$ext';
        final outPath = await _tryWriteNextToSource(
          sourceDir,
          outName,
          img.bytes,
        );
        if (outPath != null) {
          result.add(outPath);
        } else {
          final tmpFile = File('${tmp.path}/$outName');
          await tmpFile.writeAsBytes(img.bytes);
          result.add(tmpFile.path);
        }
      }
      return result.isEmpty ? null : result;
    } finally {
      await doc.close();
    }
  }

  /// Converts a PDF to a DOCX file where each page is embedded as a
  /// full-resolution PNG image. This preserves ALL visual content — text,
  /// images, charts, tables — exactly as they appear in the PDF.
  ///
  /// This is the correct strategy for PDFs that contain images or mixed
  /// content, because OCR can only extract text, not images. Rendering pages
  /// to PNG and embedding them in the DOCX ensures nothing is lost.
  ///
  /// Each PNG is embedded inline (one per page). The resulting DOCX opens
  /// natively in Word / LibreOffice and looks identical to the source PDF.
  static Future<String?> pdfToDocx(
    String pdfPath, {
    int dpi = 200,
    void Function(int page, int total)? onProgress,
  }) async {
    final file = File(pdfPath);
    if (!await file.exists()) return null;

    pdfx.PdfDocument? doc;
    try {
      doc = await pdfx.PdfDocument.openFile(pdfPath);
    } catch (e) {
      debugPrint('pdfToDocx: cannot open PDF: $e');
      return null;
    }

    try {
      final tmp = await Directory.systemTemp.createTemp('swordfm_pdftodocx_');
      final pageImagePaths = <String>[];

      for (var i = 1; i <= doc.pagesCount; i++) {
        onProgress?.call(i, doc.pagesCount);
        final page = await doc.getPage(i);
        final w = (page.width * dpi / 72.0).clamp(800.0, 2400.0);
        final h = (page.height * dpi / 72.0).clamp(1000.0, 3200.0);
        final img = await page.render(
          width: w,
          height: h,
          format: pdfx.PdfPageImageFormat.png,
          backgroundColor: '#FFFFFF',
        );
        await page.close();
        if (img == null || img.bytes.isEmpty) continue;
        final imgPath = '${tmp.path}/page_${i.toString().padLeft(4, '0')}.png';
        await File(imgPath).writeAsBytes(img.bytes);
        pageImagePaths.add(imgPath);
      }

      if (pageImagePaths.isEmpty) return null;

      // Build DOCX: each page image on its own paragraph.
      // A4 page width in EMU (English Metric Units) = 7,771,200 EMU ≈ 16 cm
      // We use 6,400,000 EMU (~16.8 cm) so the image fills the page width
      // with standard margins.
      const int emuWidth = 6400000;

      final xmlBuf = StringBuffer();
      xmlBuf.write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>');
      xmlBuf.write(
        '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" '
        'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
        'xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture" '
        'xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" '
        'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">',
      );
      xmlBuf.write('<w:body>');

      for (var i = 0; i < pageImagePaths.length; i++) {
        final rid = 'rIdPage${i + 1}';
        // Use A4 ratio (h/w ≈ 1.414) as height approximation.
        final emuHeight = (emuWidth * 1.414).round();

        xmlBuf.write('<w:p>');
        xmlBuf.write(
          '<w:pPr><w:jc w:val="center"/><w:spacing w:before="0" w:after="0"/></w:pPr>',
        );
        xmlBuf.write('<w:r><w:drawing>');
        xmlBuf.write('<wp:inline distT="0" distB="0" distL="0" distR="0">');
        xmlBuf.write('<wp:extent cx="$emuWidth" cy="$emuHeight"/>');
        xmlBuf.write('<wp:docPr id="${i + 1}" name="Page ${i + 1}"/>');
        xmlBuf.write('<a:graphic>');
        xmlBuf.write(
          '<a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture">',
        );
        xmlBuf.write('<pic:pic>');
        xmlBuf.write('<pic:nvPicPr>');
        xmlBuf.write('<pic:cNvPr id="${i + 1}" name="page_${i + 1}"/>');
        xmlBuf.write('<pic:cNvPicPr/>');
        xmlBuf.write('</pic:nvPicPr>');
        xmlBuf.write('<pic:blipFill>');
        xmlBuf.write('<a:blip r:embed="$rid"/>');
        xmlBuf.write('<a:stretch><a:fillRect/></a:stretch>');
        xmlBuf.write('</pic:blipFill>');
        xmlBuf.write('<pic:spPr>');
        xmlBuf.write(
          '<a:xfrm><a:off x="0" y="0"/><a:ext cx="$emuWidth" cy="$emuHeight"/></a:xfrm>',
        );
        xmlBuf.write('<a:prstGeom prst="rect"><a:avLst/></a:prstGeom>');
        xmlBuf.write('</pic:spPr>');
        xmlBuf.write('</pic:pic>');
        xmlBuf.write('</a:graphicData>');
        xmlBuf.write('</a:graphic>');
        xmlBuf.write('</wp:inline>');
        xmlBuf.write('</w:drawing></w:r></w:p>');

        // Page break between pages (except the last).
        if (i < pageImagePaths.length - 1) {
          xmlBuf.write('<w:p><w:r><w:br w:type="page"/></w:r></w:p>');
        }
      }

      xmlBuf.write('<w:sectPr/>');
      xmlBuf.write('</w:body></w:document>');

      // Build relationships.
      final relsBuf = StringBuffer();
      relsBuf.write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>');
      relsBuf.write(
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">',
      );
      for (var i = 0; i < pageImagePaths.length; i++) {
        relsBuf.write(
          '<Relationship Id="rIdPage${i + 1}" '
          'Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" '
          'Target="media/page_${i + 1}.png"/>',
        );
      }
      relsBuf.write('</Relationships>');

      // Content types.
      const contentTypes =
          '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
  <Default Extension="xml" ContentType="application/xml"/>
  <Default Extension="png" ContentType="image/png"/>
  <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
</Types>''';

      const topRels = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
</Relationships>''';

      final archive = Archive();
      archive.addFile(
        ArchiveFile.bytes('[Content_Types].xml', utf8.encode(contentTypes)),
      );
      archive.addFile(ArchiveFile.bytes('_rels/.rels', utf8.encode(topRels)));
      archive.addFile(
        ArchiveFile.bytes('word/document.xml', utf8.encode(xmlBuf.toString())),
      );
      archive.addFile(
        ArchiveFile.bytes(
          'word/_rels/document.xml.rels',
          utf8.encode(relsBuf.toString()),
        ),
      );

      for (var i = 0; i < pageImagePaths.length; i++) {
        final imgBytes = await File(pageImagePaths[i]).readAsBytes();
        archive.addFile(
          ArchiveFile.bytes('word/media/page_${i + 1}.png', imgBytes),
        );
      }

      final zipBytes = ZipEncoder().encode(archive);
      final outPath = _resolveOutputPath(pdfPath, '.docx');
      await _writeOutput(outPath, Uint8List.fromList(zipBytes));

      // Clean up temp images.
      try {
        await tmp.delete(recursive: true);
      } catch (e) {
      debugPrint('Warning: ignored exception $e');
    }

      debugPrint('pdfToDocx: wrote $outPath (${pageImagePaths.length} pages)');
      return outPath;
    } finally {
      await doc.close();
    }
  }

  /// Creates a suffix for page-numbered files (e.g., "_page_1", "_page_2").
  static String _pageSuffix(int pageNumber) =>
      '_page_${pageNumber.toString().padLeft(3, '0')}';

  /// Converts one or more images into a single PDF.
  ///
  /// [images] can be image file paths. Each image becomes one page in the
  /// output PDF, scaled to fit an A4 page while preserving aspect ratio.
  /// Returns the output PDF path, or null on failure.
  ///
  /// [title] sets the PDF metadata title.

  /// Converts a list of image paths directly into an editable Microsoft Word
  /// (.docx) document, with each image on its own A4 page.
  static Future<String?> imagesToDocx(
    List<String> imagePaths, {
    String? outputPath,
  }) async {
    if (imagePaths.isEmpty) return null;
    const int emuWidth = 6400000;

    final xmlBuf = StringBuffer();
    xmlBuf.write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>');
    xmlBuf.write(
      '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" '
      'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
      'xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture" '
      'xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" '
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">',
    );
    xmlBuf.write('<w:body>');

    for (var i = 0; i < imagePaths.length; i++) {
      final rid = 'rIdPage${i + 1}';
      final emuHeight = (emuWidth * 1.414).round();

      xmlBuf.write('<w:p>');
      xmlBuf.write(
        '<w:pPr><w:jc w:val="center"/><w:spacing w:before="0" w:after="0"/></w:pPr>',
      );
      xmlBuf.write('<w:r><w:drawing>');
      xmlBuf.write('<wp:inline distT="0" distB="0" distL="0" distR="0">');
      xmlBuf.write('<wp:extent cx="$emuWidth" cy="$emuHeight"/>');
      xmlBuf.write('<wp:docPr id="${i + 1}" name="Page ${i + 1}"/>');
      xmlBuf.write('<a:graphic>');
      xmlBuf.write(
        '<a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture">',
      );
      xmlBuf.write('<pic:pic>');
      xmlBuf.write('<pic:nvPicPr>');
      xmlBuf.write('<pic:cNvPr id="${i + 1}" name="page_${i + 1}"/>');
      xmlBuf.write('<pic:cNvPicPr/>');
      xmlBuf.write('</pic:nvPicPr>');
      xmlBuf.write('<pic:blipFill>');
      xmlBuf.write('<a:blip r:embed="$rid"/>');
      xmlBuf.write('<a:stretch><a:fillRect/></a:stretch>');
      xmlBuf.write('</pic:blipFill>');
      xmlBuf.write('<pic:spPr>');
      xmlBuf.write(
        '<a:xfrm><a:off x="0" y="0"/><a:ext cx="$emuWidth" cy="$emuHeight"/></a:xfrm>',
      );
      xmlBuf.write('<a:prstGeom prst="rect"><a:avLst/></a:prstGeom>');
      xmlBuf.write('</pic:spPr>');
      xmlBuf.write('</pic:pic>');
      xmlBuf.write('</a:graphicData>');
      xmlBuf.write('</a:graphic>');
      xmlBuf.write('</wp:inline>');
      xmlBuf.write('</w:drawing></w:r></w:p>');

      if (i < imagePaths.length - 1) {
        xmlBuf.write('<w:p><w:r><w:br w:type="page"/></w:r></w:p>');
      }
    }

    xmlBuf.write('<w:sectPr/>');
    xmlBuf.write('</w:body></w:document>');

    final relsBuf = StringBuffer();
    relsBuf.write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>');
    relsBuf.write(
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">',
    );
    for (var i = 0; i < imagePaths.length; i++) {
      final ext = p
          .extension(imagePaths[i])
          .replaceFirst('.', '')
          .toLowerCase();
      final validExt = (ext == 'jpg' || ext == 'jpeg') ? 'jpeg' : 'png';
      relsBuf.write(
        '<Relationship Id="rIdPage${i + 1}" '
        'Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" '
        'Target="media/page_${i + 1}.$validExt"/>',
      );
    }
    relsBuf.write('</Relationships>');

    const contentTypes =
        '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
  <Default Extension="xml" ContentType="application/xml"/>
  <Default Extension="png" ContentType="image/png"/>
  <Default Extension="jpeg" ContentType="image/jpeg"/>
  <Default Extension="jpg" ContentType="image/jpeg"/>
  <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
</Types>''';

    const topRels = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
</Relationships>''';

    final archive = Archive();
    archive.addFile(
      ArchiveFile.bytes('[Content_Types].xml', utf8.encode(contentTypes)),
    );
    archive.addFile(ArchiveFile.bytes('_rels/.rels', utf8.encode(topRels)));
    archive.addFile(
      ArchiveFile.bytes('word/document.xml', utf8.encode(xmlBuf.toString())),
    );
    archive.addFile(
      ArchiveFile.bytes(
        'word/_rels/document.xml.rels',
        utf8.encode(relsBuf.toString()),
      ),
    );

    for (var i = 0; i < imagePaths.length; i++) {
      final imgBytes = await File(imagePaths[i]).readAsBytes();
      final ext = p
          .extension(imagePaths[i])
          .replaceFirst('.', '')
          .toLowerCase();
      final validExt = (ext == 'jpg' || ext == 'jpeg') ? 'jpeg' : 'png';
      archive.addFile(
        ArchiveFile.bytes('word/media/page_${i + 1}.$validExt', imgBytes),
      );
    }

    final zipBytes = ZipEncoder().encode(archive);
    final outPath = (outputPath != null && outputPath.isNotEmpty)
        ? outputPath
        : _resolveOutputPath(imagePaths.first, '.docx');
    await _writeOutput(outPath, Uint8List.fromList(zipBytes));
    return outPath;
  }

  static Future<String?> imagesToPdf(
    List<String> images, {
    String? title,
    String? outputPath,
  }) async {
    if (images.isEmpty) return null;
    final doc = pw.Document(title: title ?? '');
    var pageCount = 0;
    for (final imgPath in images) {
      final file = File(imgPath);
      if (!await file.exists()) continue;
      try {
        final bytes = await file.readAsBytes();
        final mem = pw.MemoryImage(bytes);
        doc.addPage(
          pw.Page(
            pageFormat: PdfPageFormat.a4,
            build: (context) =>
                pw.Center(child: pw.Image(mem, fit: pw.BoxFit.contain)),
          ),
        );
        pageCount++;
      } catch (e) {
        debugPrint('imagesToPdf: skipping $imgPath: $e');
      }
    }
    if (pageCount == 0) return null;
    final out = (outputPath != null && outputPath.isNotEmpty)
        ? outputPath
        : _defaultOutputPath(images.first, '.pdf');
    final bytes = await doc.save();
    await File(out).writeAsBytes(bytes);
    return out;
  }

  /// Converts a single image to a PDF document.
  ///
  /// The image will be placed on a single PDF page sized to fit the image
  /// while maintaining aspect ratio. Returns the path to the created PDF
  /// or null if conversion fails.
  static Future<String?> imageToPdf(
    String imagePath, {
    String? outputPath,
  }) async {
    try {
      final imageFile = File(imagePath);
      if (!await imageFile.exists()) {
        debugPrint('imageToPdf: file not found: $imagePath');
        return null;
      }

      // Determine output path
      final outPath =
          outputPath ??
          p.join(
            p.dirname(imagePath),
            '${p.basenameWithoutExtension(imagePath)}.pdf',
          );

      // Read image bytes
      final bytes = await imageFile.readAsBytes();

      // Create PDF with image on a page
      final doc = pw.Document();
      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          build: (pw.Context context) {
            return pw.Center(
              child: pw.Image(pw.MemoryImage(bytes), fit: pw.BoxFit.contain),
            );
          },
        ),
      );

      final pdfBytes = await doc.save();
      await File(outPath).writeAsBytes(pdfBytes);

      debugPrint('imageToPdf: created $outPath');
      return outPath;
    } catch (e) {
      debugPrint('imageToPdf failed: $e');
      return null;
    }
  }

  /// Converts a PDF to plain text using OCR (Tesseract) on every page.
  ///
  /// This is the reliable path when a PDF has no text layer (scanned images,
  /// faxes, screenshots saved as PDF). Each page is rasterised at 2× scale,
  /// run through Tesseract, and the results are joined with page headers.
  ///
  /// Returns the page count of a PDF, or null if it cannot be opened.
  static Future<int?> getPdfPageCount(String pdfPath) async {
    try {
      final doc = await pdfx.PdfDocument.openFile(pdfPath);
      final count = doc.pagesCount;
      await doc.close();
      return count;
    } catch (e) {
      debugPrint('getPdfPageCount: $e');
      return null;
    }
  }

  /// Merges [sources] (list of PDF paths) into a single PDF saved next to
  /// the first source file. Returns the output path or null on failure.
  ///
  /// Implementation: renders each page to a JPEG image then re-encodes into
  /// a new PDF using pdf/printing package. This is universally compatible
  /// with all PDF types (scanned, text, mixed).
  static Future<String?> mergePdfs(
    List<String> sources, {
    String? outputDir,
  }) async {
    if (sources.length < 2) return null;
    return await _mergePdfsViaImages(sources, outputDir: outputDir);
  }

  /// Merges PDFs by rendering each page to a high-res image then re-encoding
  /// into one PDF. Compatible with all PDF types including scanned docs.
  static Future<String?> _mergePdfsViaImages(
    List<String> sources, {
    String? outputDir,
  }) async {
    try {
      final doc = pw.Document();
      var mergedPages = 0;
      for (final src in sources) {
        pdfx.PdfDocument? pDoc;
        try {
          pDoc = await pdfx.PdfDocument.openFile(src);
          for (var i = 1; i <= pDoc.pagesCount; i++) {
            final page = await pDoc.getPage(i);
            final img = await page.render(
              width: page.width * 2,
              height: page.height * 2,
              format: pdfx.PdfPageImageFormat.jpeg,
              quality: 90,
              backgroundColor: '#FFFFFF',
            );
            await page.close();
            if (img == null || img.bytes.isEmpty) continue;
            mergedPages++;
            final pwImg = pw.MemoryImage(img.bytes);
            doc.addPage(
              pw.Page(
                pageFormat: PdfPageFormat(
                  page.width,
                  page.height,
                  marginAll: 0,
                ),
                build: (_) => pw.Image(pwImg, fit: pw.BoxFit.contain),
              ),
            );
          }
        } catch (e) {
          debugPrint('mergePdfs: skipping unreadable source $src ($e)');
        } finally {
          await pDoc?.close();
        }
      }
      // Nothing usable merged — signal failure instead of writing an
      // empty/corrupt output file.
      if (mergedPages == 0) return null;
      final stem = p.basenameWithoutExtension(sources.first);
      final dir = outputDir ?? p.dirname(sources.first);
      Directory(dir).createSync(recursive: true);
      final outPath = p.join(dir, '${stem}_merged.pdf');
      return await _writeOutput(outPath, await doc.save());
    } catch (e) {
      debugPrint('_mergePdfsViaImages: $e');
      return null;
    }
  }

  /// Splits [pdfPath] according to [range]:
  ///   - "all"       → each page becomes its own PDF
  ///   - "1-5"       → pages 1 to 5 in one PDF
  ///   - "2,4,7"     → specific pages in one PDF each
  ///   - "1-3,6,8-10"→ mixed ranges, each range → one PDF
  ///
  /// Returns the directory where output files were saved, or null on failure.
  static Future<String?> splitPdf(
    String pdfPath, {
    String range = 'all',
    String? outputDir,
  }) async {
    try {
      final stem = p.basenameWithoutExtension(pdfPath);
      final baseDir = outputDir ?? p.dirname(pdfPath);
      final outDir = Directory('$baseDir/${stem}_split');
      await outDir.create(recursive: true);

      pdfx.PdfDocument? pDoc;
      try {
        pDoc = await pdfx.PdfDocument.openFile(pdfPath);
        final total = pDoc.pagesCount;

        // Parse the range string into list of page groups.
        final groups = _parsePageRange(range.trim(), total);
        // An invalid range parses to zero groups — fail fast instead of
        // returning a folder that contains no output files.
        if (groups.isEmpty) {
          debugPrint('splitPdf: page range "$range" parsed to nothing');
          return null;
        }
        var writtenFiles = 0;
        for (var gi = 0; gi < groups.length; gi++) {
          final pages = groups[gi];
          final doc = pw.Document();
          var groupPages = 0;
          for (final pageNum in pages) {
            if (pageNum < 1 || pageNum > total) continue;
            final page = await pDoc.getPage(pageNum);
            final img = await page.render(
              width: page.width * 2,
              height: page.height * 2,
              format: pdfx.PdfPageImageFormat.jpeg,
              quality: 90,
              backgroundColor: '#FFFFFF',
            );
            await page.close();
            if (img == null || img.bytes.isEmpty) continue;
            groupPages++;
            final pwImg = pw.MemoryImage(img.bytes);
            doc.addPage(
              pw.Page(
                pageFormat: PdfPageFormat(
                  page.width,
                  page.height,
                  marginAll: 0,
                ),
                build: (_) => pw.Image(pwImg, fit: pw.BoxFit.contain),
              ),
            );
          }
          final suffix = groups.length == 1
              ? 'pages_${pages.first}-${pages.last}'
              : 'part_${(gi + 1).toString().padLeft(3, '0')}';
          final outPath = '${outDir.path}/${stem}_$suffix.pdf';
          if (groupPages == 0) {
            // This group produced zero usable pages (e.g. "9-9" on an
            // 8-page PDF) — skip writing an empty file.
            continue;
          }
          await _writeOutput(outPath, await doc.save());
          writtenFiles++;
        }
        if (writtenFiles == 0) return null;
        return outDir.path;
      } finally {
        await pDoc?.close();
      }
    } catch (e) {
      debugPrint('splitPdf: $e');
      return null;
    }
  }

  /// Parses a range string like "all", "1-5", "2,4,7", "1-3,6,8-10"
  /// into a list of page-number lists (each sub-list = one output file).
  static List<List<int>> _parsePageRange(String range, int total) {
    if (range.isEmpty || range == 'all') {
      // Each page is its own group.
      return List.generate(total, (i) => [i + 1]);
    }
    final parts = range
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty);
    final groups = <List<int>>[];
    for (final part in parts) {
      if (part.contains('-')) {
        final bounds = part.split('-');
        final from = int.tryParse(bounds[0].trim()) ?? 1;
        final to = int.tryParse(bounds[1].trim()) ?? total;
        groups.add(List.generate(to - from + 1, (i) => from + i));
      } else {
        final n = int.tryParse(part);
        if (n != null) groups.add([n]);
      }
    }
    return groups.isEmpty ? [List.generate(total, (i) => i + 1)] : groups;
  }

  /// Converts a PDF to plain text. Attempts pure-Dart text extraction first,
  /// falling back to OCR if the PDF has no text layer.
  static Future<String?> pdfToText(String pdfPath) => fromPdf(pdfPath);

  /// Converts a PDF to plain text using OCR (Tesseract) on every page.
  ///
  /// This is the reliable path when a PDF has no text layer (scanned images,
  /// faxes, screenshots saved as PDF). Each page is rasterised at 2× scale,
  /// run through Tesseract, and the results are joined with page headers.
  static Future<String?> pdfToTextOcr(String pdfPath) async {
    try {
      final text = await OcrService.extractFromDocument(pdfPath);
      if (text.trim().isEmpty) return null;
      final outPath = _resolveOutputPath(pdfPath, '.txt');
      await _writeOutput(outPath, utf8.encode(text));
      return outPath;
    } catch (e) {
      debugPrint('pdfToTextOcr failed: $e');
      return null;
    }
  }

  /// Converts an image to text using OCR (Tesseract).
  ///
  /// Returns the output .txt path, or null if OCR produces nothing.
  static Future<String?> imageToText(String imagePath) async {
    try {
      final text = await OcrService.extractText(imagePath);
      if (text.trim().isEmpty) return null;
      final outPath = _resolveOutputPath(imagePath, '.txt');
      await _writeOutput(outPath, utf8.encode(text));
      return outPath;
    } catch (e) {
      debugPrint('imageToText failed: $e');
      return null;
    }
  }

  /// Converts a PDF to HTML.
  ///
  /// First tries to extract the text layer, then falls back to OCR if needed.
  /// The HTML preserves page breaks and basic structure.
  static Future<String?> pdfToHtml(String sourcePath) async {
    final text = await fromPdf(sourcePath);
    if (text == null) {
      // Try OCR path
      final ocrText = await pdfToTextOcr(sourcePath);
      if (ocrText == null) return null;
      final html =
          '<!DOCTYPE html><html><head><meta charset="utf-8">'
          '<title>${_safeTitle(sourcePath)}</title></head><body><pre>$ocrText</pre></body></html>';
      final outPath = _resolveOutputPath(sourcePath, '.html');
      await _writeOutput(outPath, utf8.encode(html));
      return outPath;
    }
    // Convert extracted text to simple HTML
    final escaped = _escapeHtml(text);
    final html =
        '<!DOCTYPE html><html><head><meta charset="utf-8">'
        '<title>${_safeTitle(sourcePath)}</title>'
        '<style>body{font-family:sans-serif;line-height:1.6;max-width:800px;margin:auto;}</style>'
        '</head><body><pre>$escaped</pre></body></html>';
    final outPath = _resolveOutputPath(sourcePath, '.html');
    await _writeOutput(outPath, utf8.encode(html));
    return outPath;
  }

  /// Converts a text file to PDF.
  ///
  /// The text is rendered as a properly formatted PDF with word wrapping.
  static Future<String?> textToPdf(String textPath) async {
    final file = File(textPath);
    if (!await file.exists()) return null;
    final text = await file.readAsString();
    if (text.isEmpty) return null;
    return _textContentToPdf(text, _safeTitle(textPath));
  }

  /// Helper: safe title from filename.
  static String _safeTitle(String path) {
    final name = p.basenameWithoutExtension(path);
    return name.length > 100 ? name.substring(0, 100) : name;
  }

  /// Helper: escapes HTML special characters.
  static String _escapeHtml(String text) {
    return text
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&#39;');
  }

  /// Internal: converts text content to a PDF document.
  static Future<String?> _textContentToPdf(String text, String title) async {
    final doc = pw.Document(title: title);
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(40),
        build: (context) => [
          pw.Paragraph(text: text, textAlign: pw.TextAlign.center),
        ],
      ),
    );
    final bytes = await doc.save();
    final outPath = _defaultOutputPath(title, '.pdf');
    await _writeOutput(outPath, bytes);
    return outPath;
  }

  /// Synchronous PDF text extraction. Handles both `(…)Tj` literal strings and
  /// `<hex>Tj` hex strings from TJ/Tj operators, tries every content stream
  /// (Flate-compressed with an uncompressed fallback), and tolerates the
  /// font/graphics operators mixed in so real-world PDFs convert reliably.
  static String? _extractPdfTextSync(String sourcePath) {
    try {
      final file = File(sourcePath);
      if (!file.existsSync()) return null;
      if (file.lengthSync() > 32 * 1024 * 1024) return null;
      final bytes = file.readAsBytesSync();
      // Latin-1 round-trips every byte 1:1, letting us slice raw stream
      // boundaries on a String without corrupting binary data.
      final raw = latin1.decode(bytes, allowInvalid: true);
      final out = StringBuffer();
      for (final part in raw.split('endstream')) {
        final s = part.indexOf('stream');
        if (s < 0) continue;
        var data = part.substring(s + 'stream'.length);
        if (data.startsWith('\r\n')) {
          data = data.substring(2);
        } else if (data.startsWith('\n') || data.startsWith('\r')) {
          data = data.substring(1);
        }
        String content;
        try {
          final inflated = ZLibDecoder().decodeBytes(latin1.encode(data));
          content = latin1.decode(inflated, allowInvalid: true);
        } catch (e) {
      debugPrint('Warning: ignored exception $e');
          // Not FlateDecode — try the raw data as the content stream.
          content = data;
        }
        // Only text-showing content streams matter.
        if (!content.contains('BT') ||
            !RegExp(r'\bTj\b|\bTJ\b').hasMatch(content)) {
          continue;
        }
        final chunk = StringBuffer();
        // Literal strings: ( ... )
        for (final m in RegExp(r'\(((?:\\.|[^()\\])*)\)').allMatches(content)) {
          chunk.write(_unescapePdfString(m.group(1)!));
          chunk.write(' ');
        }
        // Hex strings: < ... >
        for (final m in RegExp(r'<([0-9a-fA-F\s]+)>').allMatches(content)) {
          chunk.write(_decodePdfHex(m.group(1)!));
          chunk.write(' ');
        }
        final line = chunk.toString().trim();
        if (line.isNotEmpty) out.writeln(line);
      }
      final text = out.toString().trim();
      return text.isEmpty ? null : text;
    } catch (e) {
      debugPrint('Warning: ignored exception $e');
      return null;
    }
  }

  /// Layout-aware PDF → Markdown extractor.
  ///
  /// Extracts digital text from the PDF content streams via
  /// [_extractPdfTextSync], then applies heuristic post-processing to
  /// promote short, title-cased lines to headings and join run-on lines
  /// into paragraphs — giving the markdown viewer something structured
  /// to render instead of a wall of unseparated sentences.
  ///
  /// Returns an empty string (not null) so the caller's `md.trim().isEmpty`
  /// OCR-fallback branch is triggered correctly for image-only PDFs.
  static String _extractPdfMarkdownSync(String sourcePath) {
    final raw = _extractPdfTextSync(sourcePath);
    if (raw == null || raw.trim().isEmpty) return '';

    final lines = raw.split('\n').map((l) => l.trimRight()).toList();
    final buf = StringBuffer();
    String? prevLine;

    for (final line in lines) {
      if (line.isEmpty) {
        if (prevLine != null && prevLine.isNotEmpty) {
          buf.writeln();
          buf.writeln();
        }
        prevLine = null;
        continue;
      }

      // Heuristic: short, clean-ending, title-cased / ALL-CAPS line after
      // a blank → promote to H2 heading.
      final isShort = line.length <= 80;
      final endsClean = !RegExp(r'[,;:\-]$').hasMatch(line);
      final looksLikeTitle = isShort &&
          endsClean &&
          (line == line.toUpperCase() ||
              RegExp(r'^[A-Z][A-Za-z\s]{2,}$').hasMatch(line));
      final afterBlank = prevLine == null;

      if (looksLikeTitle && afterBlank && !isPdfPageNoise(line)) {
        buf.writeln('## $line');
        buf.writeln();
        prevLine = null;
      } else if (!isPdfPageNoise(line)) {
        // Join wrapped body lines; start a new paragraph after sentence-end.
        final prevEndedMid =
            prevLine != null && !RegExp(r'[.!?]$').hasMatch(prevLine);
        if (prevEndedMid) {
          buf.write(' $line');
        } else {
          if (prevLine != null) buf.writeln();
          buf.write(line);
        }
        prevLine = line;
      }
    }

    final result = buf.toString().trim();
    return result.isEmpty ? '' : '$result\n';
  }

  /// Public convenience wrapper around [_extractPdfTextSync].
  /// Returns the extracted text (capped at [maxChars]) or null.
  /// Used by the preview panel and PDF reader text-fallback path.
  static String? extractPdfText(String sourcePath, {int maxChars = 200000}) {
    final text = _extractPdfTextSync(sourcePath);
    if (text == null) return null;
    return text.length > maxChars ? text.substring(0, maxChars) : text;
  }

  /// Decodes a PDF hex string (`<414243>` → `ABC`). Digits are pairs of hex
  /// bytes; whitespace is ignored.
  static final RegExp _bareNumber = RegExp(r'^\d{1,4}$');
  static final RegExp _pageN = RegExp(
    r'^page\s+\d{1,4}$',
    caseSensitive: false,
  );
  static final RegExp _pageNofM = RegExp(
    r'^(page\s+)?\d{1,4}\s*(of|/)\s*\d{1,4}$',
    caseSensitive: false,
  );
  static final RegExp _dashFolio = RegExp(r'^-\s*\d{1,4}\s*-$');
  static final RegExp _romanFolio = RegExp(
    r'^[ivxlcdm]{1,6}$',
    caseSensitive: false,
  );

  /// Shared folio/noise predicate (also used by tests via [isPdfPageNoise]).
  static bool isPdfPageNoise(String line) {
    final s = line.trim();
    if (s.isEmpty) return true;
    // A 4-digit year standing alone (2024) is content, not a folio.
    if (RegExp(r'^(19|20)\d{2}$').hasMatch(s)) return false;
    if (_bareNumber.hasMatch(s)) return true;
    if (_pageN.hasMatch(s)) return true;
    if (_pageNofM.hasMatch(s)) return true;
    if (_dashFolio.hasMatch(s)) return true;
    if (s.length <= 4 && _romanFolio.hasMatch(s)) return true;
    return false;
  }

  /// Normalises ligature mojibake from embedded subset fonts.
  static String fixLigatures(String s) => s
      .replaceAll('ﬀ', 'ff')
      .replaceAll('ﬁ', 'fi')
      .replaceAll('ﬂ', 'fl')
      .replaceAll('ﬃ', 'ffi')
      .replaceAll('ﬄ', 'ffl')
      .replaceAll('ﬅ', 'st')
      .replaceAll('ﬆ', 'st');

  static String _decodePdfHex(String hex) {
    final buf = StringBuffer();
    final cleaned = hex.replaceAll(RegExp(r'\s+'), '');
    for (var i = 0; i + 1 < cleaned.length; i += 2) {
      final byte = int.tryParse(cleaned.substring(i, i + 2), radix: 16);
      if (byte == null) continue;
      if (byte >= 0x20 && byte <= 0x7e) {
        buf.writeCharCode(byte);
      } else {
        buf.writeCharCode(byte.toUnsigned(8));
      }
    }
    return buf.toString();
  }

  /// Resolves PDF literal-string escapes (\n \r \t \b \f \( \) \\ and octal).
  static String _unescapePdfString(String s) {
    final buf = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      final ch = s[i];
      if (ch == r'\' && i + 1 < s.length) {
        final next = s[++i];
        switch (next) {
          case 'n':
            buf.write('\n');
            break;
          case 'r':
            buf.write('\r');
            break;
          case 't':
            buf.write('\t');
            break;
          case 'b':
            buf.write('\b');
            break;
          case 'f':
            buf.write('\f');
            break;
          case '(':
          case ')':
          case r'\':
            buf.write(next);
            break;
          default:
            if (next.codeUnitAt(0) >= 0x30 && next.codeUnitAt(0) <= 0x37) {
              // Octal escape: up to 3 digits.
              var oct = next;
              while (oct.length < 3 &&
                  i + 1 < s.length &&
                  s[i + 1].codeUnitAt(0) >= 0x30 &&
                  s[i + 1].codeUnitAt(0) <= 0x37) {
                oct += s[++i];
              }
              buf.writeCharCode(int.parse(oct, radix: 8));
            } else {
              buf.write(next);
            }
        }
      } else {
        buf.write(ch);
      }
    }
    return buf.toString();
  }

  /// Extracts the plain text of a `.docx` file (word/document.xml inside the
  /// OOXML ZIP), writing `<base>.txt` next to the source.
  static Future<String?> fromDocx(String sourcePath) async {
    final file = File(sourcePath);
    if (!await file.exists()) return null;
    try {
      final bytes = await file.readAsBytes();
      final archive = ZipDecoder().decodeBytes(bytes);
      final docXml = archive.files
          .where((f) => f.name == 'word/document.xml')
          .firstOrNull;
      if (docXml == null) return null;
      // readBytes() — archive 4.x-safe content read (see _readSourceText).
      // docXml.content is unreliable on 4.x with certain compressions.
      final docXmlBytes = docXml.readBytes();
      if (docXmlBytes == null) return null;
      final xml = utf8.decode(docXmlBytes);
      // Strip Word field-code/deleted/hidden text BEFORE the generic tag
      // strip: <w:instrText>PAGE...</w:instrText> instruction source,
      // <w:delText> tracked deletions, <w:del>/<w:moveFrom> blocks, and
      // <w:fldChar> markers carry no visible text. Without this, the
      // converter emits stale cached page numbers ("Page 1", "3", ...) the
      // user never typed - the DOCX->PDF/TXT "extra page number" bug.
      final text = _stripDocxHiddenText(xml)
          .replaceAll(RegExp(r'</w:p>'), '\n')
          .replaceAll(RegExp(r'</w:tr>'), '\n')
          .replaceAll(RegExp(r'<[^>]+>'), '')
          .replaceAll(RegExp(r'\n{3,}'), '\n\n')
          .trim();
      final outPath = _resolveOutputPath(sourcePath, '.txt');
      await _writeOutput(outPath, utf8.encode(text));
      return outPath;
    } catch (e) {
      debugPrint('fromDocx failed for $sourcePath: $e');
      return null;
    }
  }

  /// Resolves a writable output path for a converted file. Prefers the source
  /// directory (output next to the original) but falls back to a dedicated,
  /// guaranteed-writable folder when the source directory cannot be written
  /// (e.g. a read-only scoped-storage location on Android without
  /// MANAGE_EXTERNAL_STORAGE). Returns an absolute path that may not yet exist.
  static String _resolveOutputPath(String sourcePath, String newExt) {
    final sourceDir = p.dirname(sourcePath);
    final base = p.basenameWithoutExtension(sourcePath);
    // Try writing next to the source only if that directory is writable;
    // otherwise fall back to the SwordForge downloads folder.
    final dir = _isWritable(sourceDir) ? sourceDir : AppPaths.swordfmDownloads;
    Directory(dir).createSync(recursive: true);
    return p.join(dir, '$base$newExt');
  }

  static bool _isWritable(String dir) {
    try {
      final probe = File(
        p.join(dir, '.swordfm_probe_${DateTime.now().millisecondsSinceEpoch}'),
      );
      probe.createSync();
      probe.deleteSync();
      return true;
    } catch (e) {
      debugPrint('Warning: ignored exception $e');
      return false;
    }
  }

  /// Writes bytes to [path], creating the parent directory if needed.
  static Future<String> _writeOutput(String path, List<int> bytes) async {
    // writeBytesResilient falls back to the app documents directory when the
    // target (e.g. Downloads on Android 11+ without "All files access")
    // throws — and the real, verified path is surfaced to the caller.
    return await writeBytesResilient(path, bytes);
  }

  // ---------------------------------------------------------------------------
  // Markdown round-trip
  //
  // Goal: PDF → MD → DOCX, and DOCX → MD → PDF, with as much structure
  // preserved as a pure-Dart text-recovery pass can manage. The PDF side is
  // coordinate-aware: Tj/TJ strings are clustered by Y, lines by X-gap, and
  // font-size jumps from the Tf operator infer headings. The DOCX side walks
  // the structural docx_reader blocks. Image fidelity is not preserved — only
  // text and basic block structure (headings, lists, tables, quotes).
  // ---------------------------------------------------------------------------

  /// Converts any convertible source to a `.md` file next to the source.
  /// PDF sources use [_extractPdfMarkdownSync] (layout-aware), DOCX sources
  /// use [DocxReader] and emit real markdown from the parsed blocks, and
  /// text sources are normalised in place. Returns the output path or null.
  static Future<String?> toMarkdown(
    String sourcePath, {
    void Function(int, int)? onProgress,
  }) async {
    if (!canConvert(sourcePath)) return null;
    final file = File(sourcePath);
    if (!await file.exists()) return null;
    final ext = p.extension(sourcePath).toLowerCase();
    try {
      String md;
      if (ext == '.pdf') {
        md = _extractPdfMarkdownSync(sourcePath);
        // Fallback: if digital text extraction yielded nothing (scanned/image PDF),
        // use OCR to get text then treat it as plain markdown.
        if (md.trim().isEmpty) {
          final ocrText = await _ocrPdf(sourcePath, onProgress: onProgress);
          md = ocrText ?? '';
        }
      } else if (ext == '.docx') {
        final doc = await DocxReader.parse(sourcePath);
        md = _docxBlocksToMarkdown(doc);
      } else {
        final raw = await _readSourceText(sourcePath);
        md = _preprocessForMarkdown(sourcePath, raw);
      }
      final outPath = _resolveOutputPath(sourcePath, '.md');
      await _writeOutput(outPath, utf8.encode(md));
      return outPath;
    } catch (e) {
      debugPrint('toMarkdown failed for $sourcePath: $e');
      return null;
    }
  }

  /// Walks a parsed DOCX and emits markdown so DOCX → MD → PDF/DOCX
  /// round-trip preserves headings, lists, tables, and blockquotes instead
  /// of collapsing to flat paragraphs.
  static String _docxBlocksToMarkdown(DocxDocument doc) {
    return _blocksToMarkdown(doc.blocks);
  }

  static String _blocksToMarkdown(List<DocxBlock> blocks) {
    final buf = StringBuffer();
    for (final b in blocks) {
      if (b is DocxParagraph) {
        if (b.headingLevel > 0) {
          final level = b.headingLevel.clamp(1, 6);
          buf.writeln('${'#' * level} ${_runsToInlineMd(b.runs)}');
          buf.writeln();
        } else if (b.marker != null) {
          final text = _runsToInlineMd(b.runs);
          if (b.marker!.bullet) {
            buf.writeln('- $text');
          } else {
            buf.writeln('${b.marker!.text} $text');
          }
        } else {
          final text = _runsToInlineMd(b.runs);
          if (text.isEmpty) {
            buf.writeln();
          } else {
            buf.writeln(text);
            buf.writeln();
          }
        }
      } else if (b is DocxTable) {
        if (b.rows.isEmpty) continue;
        final header = b.rows.first;
        buf.writeln('| ${header.cells.map((c) => _blocksToMarkdown(c.blocks).replaceAll('\n', ' ')).join(' | ')} |');
        buf.writeln('|${header.cells.map((_) => '---').join('|')}|');
        for (final row in b.rows.skip(1)) {
          buf.writeln('| ${row.cells.map((c) => _blocksToMarkdown(c.blocks).replaceAll('\n', ' ')).join(' | ')} |');
        }
        buf.writeln();
      } else if (b is DocxDivider) {
        buf.writeln('---');
        buf.writeln();
      }
    }
    return buf.toString().trim();
  }

  static String _runsToInlineMd(List<DocxRun> runs) {
    final buf = StringBuffer();
    for (final r in runs) {
      if (r.text == '\n' || r.text == '\r\n') {
        buf.write('  \n');
        continue;
      }
      if (r.image != null) {
        // Embedded images can't be re-embedded via pure markdown natively in this setup;
        // drop a placeholder.
        buf.write('![image](embedded)');
        continue;
      }
      var text = r.text;
      if (r.style.bold == true) text = '**$text**';
      if (r.style.italic == true) text = '*$text*';
      if (r.style.strike == true) text = '~~$text~~';
      if (r.link != null) {
        text = '[$text](${r.link})';
      }
      buf.write(text);
    }
    return buf.toString();
  }

  static String stripDocxHiddenTextForTest(String xml) =>
      _stripDocxHiddenText(xml);

  /// Test-only access to the OOXML content-type stubs used when building
  /// synthetic .docx fixtures in tests.
  static _TestBlobs get testContentTypes =>
      _TestBlobs(_kDocxContentTypes.codeUnits);
  static _TestBlobs get testRels => _TestBlobs(_kDocxRels.codeUnits);

  static String _stripDocxHiddenText(String xml) {
    var s = xml;
    s = s.replaceAll(RegExp(r'<w:instrText[\s\S]*?</w:instrText>'), '');
    s = s.replaceAll(RegExp(r'<w:delText[\s\S]*?</w:delText>'), '');
    s = s.replaceAll(RegExp(r'<w:del[\s\S]*?</w:del>'), '');
    s = s.replaceAll(RegExp(r'<w:moveFrom[\s\S]*?</w:moveFrom>'), '');
    s = s.replaceAll(RegExp(r'<w:fldChar[^>]*?/>'), '');
    s = s.replaceAll(RegExp(r'<w:fldChar[^>]*?>[\s\S]*?</w:fldChar>'), '');
    // Complex-field leftovers: a run run-sequence still containing the
    // begin/separate/end markers textually (namespaced or not).
    s = s.replaceAll(RegExp(r'<w:r[^>]*>[\s\S]*?fldChar[\s\S]*?</w:r>'), '');
    return s;
  }

  static String _preprocessForMarkdown(String sourcePath, String content) {
    final ext = p.extension(sourcePath).toLowerCase();
    if (ext == '.html' || ext == '.htm') {
      return _stripHtml(content);
    }
    if (ext == '.csv') {
      return _csvToMarkdown(content);
    }
    if (ext == '.xlsx') {
      // Already a markdown table from _readSourceText — pass through.
      return content;
    }
    if (ext == '.docx') {
      // DOCX content is raw XML from word/document.xml — extract text.
      // Hidden field/deleted text is stripped first (see _stripDocxHiddenText)
      // so stale PAGE caches never reach the PDF/DOCX builders.
      return _stripDocxHiddenText(content)
          .replaceAll('</w:p>', '\n')
          .replaceAll('</w:tr>', '\n')
          .replaceAll('<w:tab/>', '\t')
          .replaceAll(RegExp(r'<[^>]+>'), '')
          .replaceAll('&amp;', '&')
          .replaceAll('&lt;', '<')
          .replaceAll('&gt;', '>')
          .replaceAll('&quot;', '"')
          .replaceAll('&apos;', "'")
          .trim();
    }
    return content;
  }

  /// Crude-but-effective HTML → text: drop scripts/styles and tags, decode a
  /// few common entities, collapse blank lines.
  static String _stripHtml(String html) {
    var text = html.replaceAll(
      RegExp(r'<script[\s\S]*?</script>', caseSensitive: false),
      ' ',
    );
    text = text.replaceAll(
      RegExp(r'<style[\s\S]*?</style>', caseSensitive: false),
      ' ',
    );
    text = text.replaceAll(RegExp(r'<[^>]+>'), '');
    text = text
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'");
    return text.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
  }

  /// Turns CSV rows into a GitHub-style markdown table so the shared pipeline
  /// renders it as a real table in PDF/DOCX/HTML output.
  static String _csvToMarkdown(String csv) {
    final rows = csv
        .split(RegExp(r'\r?\n'))
        .where((l) => l.trim().isNotEmpty)
        .map((l) => _splitCsvLine(l))
        .toList();
    if (rows.isEmpty) return csv;
    String cell(String s) => s.trim().replaceAll('|', '\\|');
    final header = rows.first;
    final sb = StringBuffer();
    sb.writeln('| ${header.map(cell).join(' | ')} |');
    sb.writeln('|${header.map((_) => '---').join('|')}|');
    for (final row in rows.skip(1)) {
      sb.writeln('| ${row.map(cell).join(' | ')} |');
    }
    return sb.toString();
  }

  static List<String> _splitCsvLine(String line) {
    final result = <String>[];
    final buf = StringBuffer();
    var inQuotes = false;
    for (var i = 0; i < line.length; i++) {
      final ch = line[i];
      if (ch == '"') {
        if (inQuotes && i + 1 < line.length && line[i + 1] == '"') {
          buf.write('"');
          i++;
        } else {
          inQuotes = !inQuotes;
        }
      } else if (ch == ',' && !inQuotes) {
        result.add(buf.toString());
        buf.clear();
      } else {
        buf.write(ch);
      }
    }
    result.add(buf.toString());
    return result;
  }

  /// Returns the HTML body string for the given document, without saving it to a file.
  static Future<String?> toHtml(String sourcePath, {void Function(int, int)? onProgress}) async {
    final mdPath = await toMarkdown(sourcePath, onProgress: onProgress);
    if (mdPath == null) return null;
    try {
      final mdContent = await File(mdPath).readAsString();
      return markdownToHtml(mdContent);
    } catch (e) {
      debugPrint('DocConverter.toHtml failed reading $mdPath: $e');
      return null;
    }
  }

  /// Reads a Markdown/text file, renders it to a full HTML document, and
  /// writes `<base>.html` to the resolved output directory. Returns the output
  /// path (or null if the source is missing).
  static Future<String?> markdownFileToHtml(String path) async {
    final file = File(path);
    if (!await file.exists()) return null;
    try {
      final content = await _readSourceText(path);
      final title = p.basenameWithoutExtension(path);
      final body = markdownToHtml(content);
      final html =
          '<!DOCTYPE html>\n<html>\n<head>\n'
          '<meta charset="utf-8">\n<title>$title</title>\n'
          '<style>'
          'body{font-family:-apple-system,sans-serif;line-height:1.6;'
          'max-width:760px;margin:32px auto;padding:0 20px;color:#333}'
          'pre{background:#f4f4f4;padding:12px;border-radius:6px;overflow:auto}'
          'code{background:#f4f4f4;padding:2px 4px;border-radius:3px}'
          'blockquote{border-left:4px solid #61afef;margin:0;padding-left:12px;color:#555}'
          '</style>\n</head>\n<body>\n$body\n</body>\n</html>\n';
      final outPath = _resolveOutputPath(path, '.html');
      await _writeOutput(outPath, utf8.encode(html));
      return outPath;
    } catch (e) {
      debugPrint('markdownFileToHtml failed for $path: $e');
      return null;
    }
  }

  /// Converts Markdown content to a full HTML string.
  ///
  /// Supports: headings, bold/italic, inline code, fenced + indented code
  /// blocks, blockquotes, unordered/ordered lists, links, images, and
  /// horizontal rules.
  static String markdownToHtml(String markdown) {
    final lines = markdown.split('\n');
    final out = <String>[];
    var i = 0;
    var inCodeBlock = false;
    final codeBuffer = <String>[];

    void flushCode() {
      if (codeBuffer.isEmpty) return;
      out.add(
        '<pre><code>${codeBuffer.map(_escapeHtml).join('\n')}</code></pre>',
      );
      codeBuffer.clear();
    }

    while (i < lines.length) {
      final line = lines[i];

      // Fenced code block
      if (line.trimLeft().startsWith('```')) {
        if (!inCodeBlock) {
          flushCode();
          inCodeBlock = true;
        } else {
          inCodeBlock = false;
          flushCode();
        }
        i++;
        continue;
      }
      if (inCodeBlock) {
        codeBuffer.add(line);
        i++;
        continue;
      }

      // Horizontal rule
      if (RegExp(r'^\s*(-{3,}|\*{3,}|_{3,})\s*$').hasMatch(line)) {
        flushCode();
        out.add('<hr>');
        i++;
        continue;
      }

      // Headings
      final h = RegExp(r'^(#{1,6})\s+(.+)$').firstMatch(line);
      if (h != null) {
        flushCode();
        final level = h.group(1)!.length;
        out.add('<h$level>${_inline(h.group(2)!)}</h$level>');
        i++;
        continue;
      }

      // Blockquote
      if (line.startsWith('> ')) {
        flushCode();
        final buf = <String>[];
        while (i < lines.length && lines[i].startsWith('> ')) {
          buf.add(lines[i].substring(2));
          i++;
        }
        out.add('<blockquote>${_inline(buf.join(' '))}</blockquote>');
        continue;
      }

      // Unordered list
      if (RegExp(r'^\s*[-*+]\s+').hasMatch(line)) {
        flushCode();
        final buf = <String>[];
        while (i < lines.length && RegExp(r'^\s*[-*+]\s+').hasMatch(lines[i])) {
          final item = lines[i].replaceFirst(RegExp(r'^\s*[-*+]\s+'), '');
          buf.add('<li>${_inline(item)}</li>');
          i++;
        }
        out.add('<ul>${buf.join('')}</ul>');
        continue;
      }

      // Ordered list
      if (RegExp(r'^\s*\d+\.\s+').hasMatch(line)) {
        flushCode();
        final buf = <String>[];
        while (i < lines.length && RegExp(r'^\s*\d+\.\s+').hasMatch(lines[i])) {
          final item = lines[i].replaceFirst(RegExp(r'^\s*\d+\.\s+'), '');
          buf.add('<li>${_inline(item)}</li>');
          i++;
        }
        out.add('<ol>${buf.join('')}</ol>');
        continue;
      }

      // Blank line ends a paragraph
      if (line.trim().isEmpty) {
        flushCode();
        i++;
        continue;
      }

      // Collect paragraph until blank line
      final buf = <String>[];
      while (i < lines.length && lines[i].trim().isNotEmpty) {
        if (lines[i].trimLeft().startsWith('```')) break;
        buf.add(lines[i].trim());
        i++;
      }
      if (buf.isNotEmpty) {
        flushCode();
        out.add('<p>${_inline(buf.join(' '))}</p>');
      }
    }

    flushCode();
    return out.join('\n');
  }

  /// Converts Markdown content to plain text (strips formatting).
  /// Fenced code blocks keep their content (fences removed); an unclosed
  /// trailing fence keeps everything after it; stray inline markers are
  /// closed so no bare `*` / `_` / backtick leaks into the output.
  static String markdownToText(String markdown) {
    var text = markdown;
    // Extract fenced code content first (keep code, drop fences).
    final codeContents = <String>[];
    text = text.replaceAllMapped(RegExp(r'```[^\n]*\n([\s\S]*?)(```|$)'), (m) {
      codeContents.add(m.group(1)!);
      return '\u0000CODE${codeContents.length - 1}\u0000';
    });
    // Headings
    text = text.replaceAllMapped(
      RegExp(r'^#{1,6}\s+(.+)$', multiLine: true),
      (m) => m.group(1)!,
    );
    // Bold / italic
    text = text.replaceAllMapped(
      RegExp(r'\*\*([^*]+)\*\*'),
      (m) => m.group(1)!,
    );
    text = text.replaceAllMapped(RegExp(r'\*([^*]+)\*'), (m) => m.group(1)!);
    text = text.replaceAllMapped(RegExp(r'__([^_]+)__'), (m) => m.group(1)!);
    text = text.replaceAllMapped(RegExp(r'_([^_]+)_'), (m) => m.group(1)!);
    // Inline code
    text = text.replaceAllMapped(RegExp(r'`([^`]+)`'), (m) => m.group(1)!);
    // Links [text](url) -> text (url)
    text = text.replaceAllMapped(
      RegExp(r'\[([^\]]+)\]\(([^)]+)\)'),
      (m) => '${m.group(1)} (${m.group(2)})',
    );
    // Images ![](url) -> url
    text = text.replaceAllMapped(
      RegExp(r'!\[[^\]]*\]\(([^)]+)\)'),
      (m) => m.group(1)!,
    );
    // List markers
    text = text.replaceAll(RegExp(r'^\s*[-*+]\s+', multiLine: true), '• ');
    text = text.replaceAll(RegExp(r'^\s*\d+\.\s+', multiLine: true), '');
    // Blockquote
    text = text.replaceAll(RegExp(r'^>\s?', multiLine: true), '');
    // Horizontal rules
    text = text.replaceAll(
      RegExp(r'^\s*(-{3,}|\*{3,}|_{3,})\s*$', multiLine: true),
      '',
    );
    // Restore fenced-code content verbatim (no inline-marker stripping).
    for (var i = 0; i < codeContents.length; i++) {
      text = text.replaceAll('\u0000CODE$i\u0000', codeContents[i].trim());
    }
    // Close stray inline markers so no bare runs leak out: drop a trailing
    // run of the marker char when it has no closing partner on the line.
    final lines = text.split('\n');
    for (var i = 0; i < lines.length; i++) {
      var line = lines[i];
      if (line.contains('\u0000CODE')) continue;
      line = line.replaceAllMapped(
        RegExp(r'(^|[\s(\[])\*([^*`\n]+)$'),
        (m) => '${m.group(1)}${m.group(2)}',
      );
      line = line.replaceAllMapped(
        RegExp(r'(^|[\s(\[])_([^_`\n]+)$'),
        (m) => '${m.group(1)}${m.group(2)}',
      );
      line = line.replaceAllMapped(
        RegExp(r'(^|[\s(\[])`([^`\n]+)$'),
        (m) => '${m.group(1)}${m.group(2)}',
      );
      lines[i] = line;
    }
    return lines.join('\n').trim();
  }

  static String _inline(String text) {
    var out = _escapeHtml(text);
    // Images first
    out = out.replaceAllMapped(
      RegExp(r'!\[([^\]]*)\]\(([^)]+)\)'),
      (m) => '<img src="${m.group(2)}" alt="${m.group(1)}">',
    );
    // Links
    out = out.replaceAllMapped(
      RegExp(r'\[([^\]]+)\]\(([^)]+)\)'),
      (m) => '<a href="${m.group(2)}">${m.group(1)}</a>',
    );
    // Inline code
    out = out.replaceAllMapped(
      RegExp(r'`([^`]+)`'),
      (m) => '<code>${m.group(1)}</code>',
    );
    // Bold
    out = out.replaceAllMapped(
      RegExp(r'\*\*([^*]+)\*\*'),
      (m) => '<strong>${m.group(1)}</strong>',
    );
    // Italic
    out = out.replaceAllMapped(
      RegExp(r'\*([^*]+)\*'),
      (m) => '<em>${m.group(1)}</em>',
    );
    return out;
  }

  /// Checks if the file can be converted. Accepts every plain-text format —
  /// markdown, code and data files all flow through the same text pipeline.
  /// PDF and DOCX are also accepted as source inputs (DOCX→text, PDF→cover
  /// page thumbnail only; full PDF→other is handled externally).
  /// XLSX/CSV flow through the sheet pipeline (parsed to rows, then rendered
  /// as a markdown table into the shared builders). Legacy `.xls` (OLE2
  /// binary) and `.ods` are not convertible in-app — they need the
  /// SpreadsheetViewer (SheetJS) instead.
  static bool canConvert(String path) {
    final ext = p.extension(path).toLowerCase();
    const textExts = {
      '.md',
      '.markdown',
      '.txt',
      '.html',
      '.htm',
      '.csv',
      '.rst',
      '.json',
      '.xml',
      '.yaml',
      '.yml',
      '.toml',
      '.ini',
      '.conf',
      '.cfg',
      '.log',
      '.css',
      '.js',
      '.ts',
      '.jsx',
      '.tsx',
      '.py',
      '.dart',
      '.java',
      '.kt',
      '.c',
      '.cpp',
      '.h',
      '.rs',
      '.go',
      '.sh',
      '.bat',
      '.sql',
      '.env',
      '.gitignore',
      '.diff',
      '.docx',
      '.pdf',
      '.xlsx',
      '.epub',
      '.pptx',
    };
    return textExts.contains(ext);
  }

  /// Lists available output formats for a given file (PDF→PDF is not offered —
  /// the source is already a PDF). The Markdown option is what the PDF → DOCX
  /// and DOCX → PDF round-trips flow through; once you have a `.md` you can
  /// run it through `toPdf()` or `toDocx()` again.
  static List<String> getAvailableFormats(String path) {
    if (!canConvert(path)) return [];
    // Canonical labels: 'Markdown' (not 'MD') — matches tests, help text,
    // and the RUET round-trip suite. ConvertDialog maps both labels.
    final list = ['PDF', 'DOCX', 'HTML', 'TXT', 'Markdown'];
    if (p.extension(path).toLowerCase() == '.pdf') list.remove('PDF');
    return list;
  }

  // ---------------------------------------------------------------------------
  // Markdown -> PDF / DOCX
  //
  // [markdownToHtml] already classifies Markdown into HTML; the PDF and DOCX
  // builders below reuse the *same* classification rules but emit structured
  // blocks ([_MdNode]) so one input renders consistently in every format.
  // ---------------------------------------------------------------------------

  static List<_MdNode> _parseMarkdown(String markdown) {
    final lines = markdown.split('\n');
    final nodes = <_MdNode>[];
    var i = 0;
    var inCode = false;
    final codeBuf = <String>[];
    final paraBuf = <String>[];
    String codeLang = '';

    void flushPara() {
      if (paraBuf.isEmpty) return;
      final joined = paraBuf
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .join(' ');
      if (joined.isNotEmpty) {
        nodes.add(_MdNode(kind: 'paragraph', text: joined));
      }
      paraBuf.clear();
    }

    void flushCode() {
      if (codeBuf.isNotEmpty) {
        nodes.add(
          _MdNode(kind: 'code', text: codeBuf.join('\n'), lang: codeLang),
        );
      }
      codeBuf.clear();
      codeLang = '';
    }

    while (i < lines.length) {
      final line = lines[i];

      if (inCode) {
        if (line.trimLeft().startsWith('```')) {
          inCode = false;
          flushCode();
        } else {
          codeBuf.add(line);
        }
        i++;
        continue;
      }

      // Opening fence of a fenced code block.
      final open = RegExp(r'^\s*```(\S*)\s*$').firstMatch(line);
      if (open != null) {
        flushPara();
        codeLang = open.group(1) ?? '';
        inCode = true;
        i++;
        continue;
      }

      // Headings (h1-h6).
      final h = RegExp(r'^(#{1,6})\s+(.+)$').firstMatch(line);
      if (h != null) {
        flushPara();
        nodes.add(
          _MdNode(
            kind: 'heading',
            text: h.group(2)!,
            level: h.group(1)!.length,
          ),
        );
        i++;
        continue;
      }

      // Horizontal rule.
      if (RegExp(r'^\s*(-{3,}|\*{3,}|_{3,})\s*$').hasMatch(line)) {
        flushPara();
        flushCode();
        nodes.add(const _MdNode(kind: 'hr'));
        i++;
        continue;
      }

      // Blockquote.
      if (line.startsWith('> ')) {
        flushPara();
        final buf = <String>[];
        while (i < lines.length && lines[i].startsWith('> ')) {
          buf.add(lines[i].substring(2).trim());
          i++;
        }
        nodes.add(_MdNode(kind: 'blockquote', text: buf.join(' ')));
        continue;
      }

      // Image (e.g. ![alt text](path))
      final img = RegExp(r'^\s*!\[([^\]]*)\]\(([^)]+)\)\s*$').firstMatch(line);
      if (img != null) {
        flushPara();
        nodes.add(
          _MdNode(
            kind: 'image',
            text: img.group(1) ?? '',
            src: img.group(2) ?? '',
          ),
        );
        i++;
        continue;
      }

      // Unordered list.
      if (RegExp(r'^\s*[-*+]\s+').hasMatch(line)) {
        flushPara();
        final buf = <String>[];
        while (i < lines.length && RegExp(r'^\s*[-*+]\s+').hasMatch(lines[i])) {
          buf.add(lines[i].replaceFirst(RegExp(r'^\s*[-*+]\s+'), '').trim());
          i++;
        }
        nodes.add(_MdNode(kind: 'ul', items: buf));
        continue;
      }

      // Ordered list.
      if (RegExp(r'^\s*\d+\.\s+').hasMatch(line)) {
        flushPara();
        final buf = <String>[];
        while (i < lines.length && RegExp(r'^\s*\d+\.\s+').hasMatch(lines[i])) {
          buf.add(lines[i].replaceFirst(RegExp(r'^\s*\d+\.\s+'), '').trim());
          i++;
        }
        nodes.add(_MdNode(kind: 'ol', items: buf));
        continue;
      }

      // Blank line ends the current paragraph.
      if (line.trim().isEmpty) {
        flushPara();
        i++;
        continue;
      }

      // Otherwise it is a paragraph line.
      paraBuf.add(line);
      i++;
    }
    flushPara();
    flushCode();
    return nodes;
  }

  static int _pdfHeaderLevel(int level) => level.clamp(1, 5);

  static pw.Widget _pdfCode(String text) {
    return pw.Container(
      decoration: const pw.BoxDecoration(color: PdfColors.grey300),
      padding: const pw.EdgeInsets.all(6),
      margin: const pw.EdgeInsets.symmetric(vertical: 4),
      child: pw.Text(
        text,
        style: pw.TextStyle(
          font: pw.Font.courier(),
          fontSize: 9,
          color: PdfColors.grey900,
        ),
      ),
    );
  }

  static pw.Widget _pdfBulletList(List<String> items) {
    // NB: '•' (U+2022) is not encodable by the default Helvetica base font
    // and made doc.save() throw — plain ASCII bullets keep conversion working.
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: items.map((i) => pw.Text('- $i')).toList(),
    );
  }

  static pw.Widget _pdfNumberedList(List<String> items) {
    var n = 0;
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: items.map((i) => pw.Text('${++n}. $i')).toList(),
    );
  }

  static pw.Widget _pdfBlockquote(String text) {
    return pw.Padding(
      padding: const pw.EdgeInsets.only(left: 12),
      child: pw.Text(
        text,
        style: pw.TextStyle(
          fontStyle: pw.FontStyle.italic,
          color: PdfColors.grey800,
        ),
      ),
    );
  }

  /// Builds a real PDF document (bytes) from Markdown content.
  static Future<Uint8List> _buildPdfBytes(String markdown) async {
    final nodes = _parseMarkdown(markdown);
    final doc = pw.Document();
    final widgets = <pw.Widget>[];
    for (final n in nodes) {
      switch (n.kind) {
        case 'heading':
          widgets.add(
            pw.Header(level: _pdfHeaderLevel(n.level), text: _pdfSafe(n.text)),
          );
          break;
        case 'paragraph':
          widgets.add(pw.Text(_pdfSafe(n.text)));
          break;
        case 'code':
          widgets.add(_pdfCode(_pdfSafe(n.text)));
          break;
        case 'ul':
          widgets.add(
            _pdfBulletList(n.items.map(_pdfSafe).toList(growable: false)),
          );
          break;
        case 'ol':
          widgets.add(
            _pdfNumberedList(n.items.map(_pdfSafe).toList(growable: false)),
          );
          break;
        case 'blockquote':
          widgets.add(_pdfBlockquote(_pdfSafe(n.text)));
          break;
        case 'hr':
          widgets.add(pw.Divider());
          break;
        case 'image':
          try {
            final file = File(n.src);
            if (file.existsSync()) {
              final img = pw.MemoryImage(file.readAsBytesSync());
              widgets.add(pw.Center(child: pw.Image(img)));
            } else {
              widgets.add(pw.Text('[Image: ${n.src}]'));
            }
          } catch (e) {
      debugPrint('Warning: ignored exception $e');
            widgets.add(pw.Text('[Image: ${n.src}]'));
          }
          break;
      }
    }
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        build: (pw.Context context) => widgets.toList(),
      ),
    );
    return doc.save();
  }

  /// Makes text encodable by the default Helvetica base 14 font. Any code
  /// point outside Latin-1 previously made `doc.save()` throw, failing the
  /// whole conversion. Common typographic characters are mapped to ASCII
  /// equivalents; the rest become '?'.
  static String _pdfSafe(String text) {
    const map = {
      '\u2013': '-', // en dash
      '\u2014': '-', // em dash
      '\u2018': "'", '\u2019': "'", '\u201A': ',',
      '\u201C': '"', '\u201D': '"',
      '\u2022': '-', '\u2026': '...',
      '\u00A0': ' ', '\u2192': '->', '\u2190': '<-',
      '\t': '    ',
    };
    final buf = StringBuffer();
    for (final rune in text.runes) {
      if (rune <= 0xFF) {
        buf.writeCharCode(rune);
      } else {
        final ch = String.fromCharCode(rune);
        buf.write(map[ch] ?? '?');
      }
    }
    return buf.toString();
  }

  static String _docxHeadingLevel(int level) => level.clamp(1, 9).toString();

  static String _escapeXml(String s) => _escapeHtml(s);

  static void _writeDocxNode(StringBuffer buffer, _MdNode n, int imageIndex) {
    final esc = _escapeXml;
    switch (n.kind) {
      case 'heading':
        buffer.write(
          '<w:p><w:pPr><w:pStyle w:val="Heading${_docxHeadingLevel(n.level)}"/></w:pPr>'
          '<w:r><w:t>${esc(n.text)}</w:t></w:r></w:p>',
        );
        break;
      case 'paragraph':
        buffer.write('<w:p><w:r><w:t>${esc(n.text)}</w:t></w:r></w:p>');
        break;
      case 'code':
        buffer.write(
          '<w:p><w:pPr><w:pStyle w:val="HTMLPreformatted"/></w:pPr>'
          '<w:r><w:t>${esc(n.text)}</w:t></w:r></w:p>',
        );
        break;
      case 'ul':
        for (final item in n.items) {
          buffer.write('<w:p><w:r><w:t>\u2022 ${esc(item)}</w:t></w:r></w:p>');
        }
        break;
      case 'ol':
        var number = 0;
        for (final item in n.items) {
          number++;
          buffer.write(
            '<w:p><w:r><w:t>$number. ${esc(item)}</w:t></w:r></w:p>',
          );
        }
        break;
      case 'blockquote':
        buffer.write(
          '<w:p><w:r><w:rPr><w:i/></w:rPr><w:t>${esc(n.text)}</w:t></w:r></w:p>',
        );
        break;
      case 'hr':
        buffer.write('<w:p><w:r><w:t>\u2014\u2014\u2014</w:t></w:r></w:p>');
        break;
      case 'image':
        final rId = 'rIdImg$imageIndex';
        buffer.write(
          '<w:p><w:r><w:drawing><wp:inline><wp:extent cx="3000000" cy="3000000"/><wp:docPr id="$imageIndex" name="Picture"/><a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:pic><pic:nvPicPr><pic:cNvPr id="$imageIndex" name="Pic"/><pic:cNvPicPr/></pic:nvPicPr><pic:blipFill><a:blip r:embed="$rId"/></pic:blipFill><pic:spPr><a:presetGeom prst="rect"/></pic:spPr></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>',
        );
        break;
    }
  }

  /// Builds a real DOCX (OOXML) document as a ZIP byte buffer from Markdown.
  static Future<Uint8List> _buildDocxBytes(String markdown) async {
    final nodes = _parseMarkdown(markdown);
    final buffer = StringBuffer();
    final images = <String>[];

    buffer.write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>');
    buffer.write(
      '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" '
      'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
      'xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture" '
      'xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" '
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">',
    );
    buffer.write('<w:body>');
    for (final n in nodes) {
      if (n.kind == 'image') {
        images.add(n.src);
        _writeDocxNode(buffer, n, images.length);
      } else {
        _writeDocxNode(buffer, n, 0);
      }
    }
    buffer.write('<w:sectPr/>');
    buffer.write('</w:body></w:document>');

    final archive = Archive();

    var contentTypes = _kDocxContentTypes;
    if (images.isNotEmpty) {
      contentTypes = contentTypes.replaceAll(
        '</Types>',
        '<Default Extension="jpeg" ContentType="image/jpeg"/><Default Extension="png" ContentType="image/png"/><Default Extension="jpg" ContentType="image/jpeg"/></Types>',
      );
    }

    archive.addFile(
      ArchiveFile.bytes('[Content_Types].xml', utf8.encode(contentTypes)),
    );
    archive.addFile(ArchiveFile.bytes('_rels/.rels', utf8.encode(_kDocxRels)));

    var docRels = _kDocxDocRels;
    if (images.isNotEmpty) {
      final relsBuf = StringBuffer();
      relsBuf.write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>');
      relsBuf.write(
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">',
      );
      for (var i = 0; i < images.length; i++) {
        var ext = p.extension(images[i]).replaceAll('.', '');
        if (ext.isEmpty) ext = 'jpeg';
        relsBuf.write(
          '<Relationship Id="rIdImg${i + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="media/image${i + 1}.$ext"/>',
        );
      }
      relsBuf.write('</Relationships>');
      docRels = relsBuf.toString();

      for (var i = 0; i < images.length; i++) {
        try {
          final file = File(images[i]);
          if (file.existsSync()) {
            var ext = p.extension(images[i]).replaceAll('.', '');
            if (ext.isEmpty) ext = 'jpeg';
            archive.addFile(
              ArchiveFile.bytes(
                'word/media/image${i + 1}.$ext',
                file.readAsBytesSync(),
              ),
            );
          }
        } catch (e) {
      debugPrint('Warning: ignored exception $e');
    }
      }
    }

    archive.addFile(
      ArchiveFile.bytes('word/_rels/document.xml.rels', utf8.encode(docRels)),
    );
    archive.addFile(
      ArchiveFile.bytes('word/document.xml', utf8.encode(buffer.toString())),
    );
    final List<int> zip = ZipEncoder().encode(archive);
    return Uint8List.fromList(zip);
  }

  /// Rasterises each PDF page and runs Tesseract OCR on it.
  /// Returns the joined text, or null if OCR service is unavailable.
  static Future<String?> _ocrPdf(
    String pdfPath, {
    void Function(int, int)? onProgress,
  }) async {
    try {
      final text = await OcrService.extractFromDocument(
        pdfPath,
        onProgress: onProgress,
      );
      return text.trim().isEmpty ? null : text;
    } catch (e) {
      debugPrint('_ocrPdf: $e');
      return null;
    }
  }

  /// Tries to write [bytes] to a file in [directory] with [fileName].
  ///
  /// Returns the path if successful, null if the write fails (e.g., due to
  /// permissions). Used as a fallback-safe write for PDF-to-images output.
  static Future<String?> _tryWriteNextToSource(
    String directory,
    String fileName,
    List<int> bytes,
  ) async {
    try {
      final file = File(p.join(directory, fileName));
      await file.writeAsBytes(bytes, flush: true);
      return file.path;
    } catch (e) {
      debugPrint('Warning: ignored exception $e');
      return null;
    }
  }

  /// Resolves a writable output path for a converted file.
  ///
  /// Prefers the source directory (output next to the original) but falls back
  /// to a dedicated, guaranteed-writable folder when the source directory cannot
  /// be written (e.g. a read-only scoped-storage location on Android without
  /// MANAGE_EXTERNAL_STORAGE), or when the source is in a temp location.
  static String _defaultOutputPath(String sourcePath, String newExt) {
    final sourceDir = p.dirname(sourcePath);
    // Heuristic: if the source is in a temp dir or the path looks inaccessible,
    // fall back to the app's temporary directory.
    if (sourceDir.startsWith('/data/local/tmp') ||
        sourceDir.startsWith('/data/tmp') ||
        sourceDir.contains('cache')) {
      return p.join(
        Directory.systemTemp.path,
        '${p.basenameWithoutExtension(sourcePath)}$newExt',
      );
    }
    // Default: write next to the source.
    return p.join(
      sourceDir,
      '${p.basenameWithoutExtension(sourcePath)}$newExt',
    );
  }

/// A single classified Markdown block, shared by the PDF and DOCX builders.
///
/// [kind] is one of: `heading`, `paragraph`, `code`, `ul`, `ol`, `blockquote`,
/// or `hr`.

  static Future<String?> _pptxToPdf(String sourcePath) async {
    try {
      final slides = await Future(() => PptxParser.parse(sourcePath));
      if (slides.isEmpty) return null;

      final pdf = pw.Document();
      
      for (final slide in slides) {
        PdfColor? bgColor;
        if (slide.bgColor != null) {
          final hex = slide.bgColor!;
          if (hex.length == 6) {
            bgColor = PdfColor.fromHex(hex);
          }
        }
        
        pdf.addPage(
          pw.Page(
            pageFormat: const PdfPageFormat(960, 540),
            pageTheme: pw.PageTheme(
              pageFormat: const PdfPageFormat(960, 540),
              buildBackground: (context) {
                if (bgColor != null) {
                  return pw.Container(color: bgColor);
                }
                return pw.Container();
              },
            ),
            build: (pw.Context context) {
              final widgets = <pw.Widget>[];
              final isDark = bgColor != null && bgColor.luminance < 0.5;
              final textColor = isDark ? PdfColors.white : PdfColors.black;
              
              if (slide.title.isNotEmpty) {
                widgets.add(
                  pw.Text(
                    slide.title,
                    style: pw.TextStyle(
                      fontSize: 32,
                      fontWeight: pw.FontWeight.bold,
                      color: textColor,
                    ),
                    textAlign: pw.TextAlign.center,
                  )
                );
                widgets.add(pw.SizedBox(height: 24));
              }
              
              for (final line in slide.bodyLines) {
                widgets.add(
                  pw.Text(
                    line,
                    style: pw.TextStyle(
                      fontSize: 18,
                      color: textColor,
                    ),
                    textAlign: pw.TextAlign.left,
                  )
                );
                widgets.add(pw.SizedBox(height: 8));
              }
              
              if (slide.images.isNotEmpty) {
                widgets.add(pw.SizedBox(height: 16));
                final imageWidgets = <pw.Widget>[];
                for (final img in slide.images) {
                  try {
                    final bytes = base64Decode(img.base64Data);
                    final memoryImage = pw.MemoryImage(bytes);
                    imageWidgets.add(
                      pw.Container(
                        height: 200,
                        child: pw.Image(memoryImage, fit: pw.BoxFit.contain)
                      )
                    );
                    imageWidgets.add(pw.SizedBox(width: 8));
                  } catch (_) {}
                }
                if (imageWidgets.isNotEmpty) {
                   widgets.add(
                     pw.Wrap(
                       spacing: 8,
                       runSpacing: 8,
                       alignment: pw.WrapAlignment.center,
                       children: imageWidgets,
                     )
                   );
                }
              }
              
              return pw.Container(
                padding: const pw.EdgeInsets.all(32),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: widgets,
                ),
              );
            },
          ),
        );
      }

      final outPath = _resolveOutputPath(sourcePath, '.pdf');
      await _writeOutput(outPath, await pdf.save());
      return outPath;
    } catch (e) {
      debugPrint('_pptxToPdf failed: $e');
      return null;
    }
  }
}
class _MdNode {
  final String kind;
  final String text;
  final int level; // heading level (1..6)
  final List<String> items; // list items (ul/ol)
  final String lang; // code-fence language
  final String src; // image source path
  const _MdNode({
    required this.kind,
    this.text = '',
    this.level = 0,
    this.items = const [],
    this.lang = '',
    this.src = '',
  });
}

// ---------------------------------------------------------------------------
// Minimal OOXML (DOCX) package parts. A .docx is a ZIP containing these XML
// files; together they form a valid, openable Word document.
// ---------------------------------------------------------------------------
const String _kDocxContentTypes =
    '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>''';

const String _kDocxRels =
    '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>''';

const String _kDocxDocRels =
    '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"/>''';

/// A single positioned text run recovered from a PDF content stream. Used
/// by [_extractPdfMarkdownSync] to cluster strings into lines/paragraphs.
class _PdfRun {
  final double x;
  final double y;
  final double fontSize;
  final String text;
  const _PdfRun(this.x, this.y, this.fontSize, this.text);
}

/// A Y-cluster of runs forming a single visual line on the page.

/// Outcome of converting one file inside [DocConverter.convertBatch].
class BatchConvertResult {
  final String sourcePath;
  final String? outputPath;
  final String? error;

  bool get ok => outputPath != null;

  const BatchConvertResult({
    required this.sourcePath,
    required this.outputPath,
    required this.error,
  });
}

/// Minimal byte-list wrapper so tests can build synthetic .docx fixtures
/// without importing the OOXML template constants.
class _TestBlobs {
  final List<int> bytes;
  const _TestBlobs(this.bytes);
}
