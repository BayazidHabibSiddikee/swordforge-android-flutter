import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:open_file/open_file.dart';
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import '../theme/theme.dart';
import '../services/doc_converter.dart';
import '../services/ocr_service.dart';
import '../services/points_service.dart';
import '../services/ad_manager.dart';
import '../utils/safe_file_writer.dart';
import '../utils/constants.dart' show AppPaths;

/// Dialog for converting a file. Uses the pure-Dart [DocConverter] — no
/// external runtime, no Python, no Termux, no native shell.
///
/// Text-based pipelines:
///   MD/TXT/code  → PDF, DOCX, HTML, TXT (direct)
///   DOCX         → PDF   : DOCX → MD (block-aware) → PDF
///   DOCX         → HTML  : DOCX → MD → HTML
///   DOCX         → TXT   : direct XML stripping
///   DOCX         → MD    : DocxReader block walker (preserves structure)
///   PDF          → DOCX  : PDF → MD (layout-aware) → DOCX
///   PDF          → HTML  : PDF → MD → HTML
///   PDF          → TXT   : direct content-stream extraction
///   PDF          → MD    : layout-aware Tj/TJ coordinate clustering
///
/// Image pipelines (JPEG, PNG, WebP, BMP, GIF):
///   Image        → PDF   : single-page A4 PDF wrapping the image
///   Image        → TXT   : offline OCR (Tesseract) → recognised text
class ConvertDialog extends StatefulWidget {
  final String filePath;

  const ConvertDialog({super.key, required this.filePath});

  @override
  State<ConvertDialog> createState() => _ConvertDialogState();
}

class _ConvertDialogState extends State<ConvertDialog> {
  bool _converting = false;
  double? _progress;
  String _progressText = '';
  String? _lastResultPath;
  String? _error;

  static const _imageExts = {'png', 'jpg', 'jpeg', 'webp', 'bmp', 'gif'};

  bool get _isImage => _imageExts.contains(
    p.extension(widget.filePath).toLowerCase().replaceFirst('.', ''),
  );

  String _friendlyResultPath(String path) {
    final homePrefix = '${AppPaths.home}/';
    if (path.startsWith(homePrefix)) {
      return 'Phone / ${path.substring(homePrefix.length)}';
    }
    final emulatedMatch = RegExp(r'^/storage/emulated/\d+/').firstMatch(path);
    if (emulatedMatch != null) {
      return 'Phone / ${path.substring(emulatedMatch.end)}';
    }
    return path;
  }

  String _friendlyBytes(int bytes) {
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '$bytes B';
  }

  Future<void> _convert(String format) async {
    // ── Points gate: costs 10 pts ────────────────────────────────────────
    final ps = PointsService.instance;
    bool proceeded = false;
    await AdManager.gateFeature(
      context: context,
      cost: 10,
      actionName: 'conversion',
      spendAction: () => ps.spendConvert(),
      onSuccess: () => proceeded = true,
    );
    if (!proceeded || !mounted) return;

    setState(() {
      _converting = true;
      _error = null;
      _lastResultPath = null;
    });
    try {
      final String? outPath;
      if (_isImage && format != 'TXT') {
        outPath = await _imageToPdf();
      } else if (_isImage && format == 'TXT') {
        outPath = await _imageToText();
      } else {
        // Shared routing with batch conversion (DocConverter.convertOne) —
        // DOCX/PDF round-trip through markdown identically in both dialogs.
        final label = format == 'OCR → TXT' ? 'TXT' : format;
        outPath = await DocConverter.convertOne(
          widget.filePath,
          label,
          onProgress: (current, total) {
            if (mounted) {
              setState(() {
                _progress = current / total;
                _progressText = 'Processing page $current of $total...';
              });
            }
          },
        );
      }

      if (!mounted) return;
      if (outPath == null) {
        setState(() => _error = 'Conversion produced no output.');
        return;
      }
      setState(() => _lastResultPath = outPath);
    } catch (e) {
      if (mounted) setState(() => _error = 'Conversion failed: $e');
    } finally {
      if (mounted) setState(() => _converting = false);
    }
  }

  Future<String> _imageToPdf() async {
    final file = File(widget.filePath);
    if (!await file.exists()) throw Exception('Image not found');
    final imageBytes = await file.readAsBytes();
    final image = pw.MemoryImage(imageBytes);
    if (image.width == null || image.height == null) throw Exception('Corrupt image');
    final aspect = image.width! / image.height!;
    final maxW = PdfPageFormat.a4.width;
    final pageW = aspect > maxW / PdfPageFormat.a4.height ? maxW : maxW * 0.8;
    final pageH = pageW / aspect;
    final doc = pw.Document();
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat(pageW, pageH, marginAll: 0),
        build: (_) => pw.Center(child: pw.Image(image, fit: pw.BoxFit.contain)),
      ),
    );
    final base = p.basenameWithoutExtension(widget.filePath);
    final outPath = p.join(p.dirname(widget.filePath), '$base.pdf');
    final actualPath = await writeBytesResilient(outPath, await doc.save());
    return actualPath;
  }

  Future<String> _imageToText() async {
    await OcrService.ensureReady();
    final text = await OcrService.extractText(widget.filePath);
    if (text.trim().isEmpty) {
      throw Exception('OCR returned no text (image may be blank)');
    }
    final base = p.basenameWithoutExtension(widget.filePath);
    final outPath = p.join(p.dirname(widget.filePath), '$base.txt');
    final actualPath = await writeBytesResilient(outPath, utf8.encode(text));
    return actualPath;
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: OneDarkColors.bgDark,
      title: Text(
        _isImage ? 'Convert Image' : 'Convert File',
        style: TextStyle(color: OneDarkColors.fg),
      ),
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _isImage
                  ? 'Choose what to do with this image:'
                  : 'Choose an output format:',
              style: TextStyle(color: OneDarkColors.fgDim, fontSize: 13),
            ),
            const SizedBox(height: 16),
            if (_isImage) ...[
              _fmtRow([
                _fmtBtn('PDF', Icons.picture_as_pdf, OneDarkColors.red),
              ]),
              const SizedBox(height: 8),
              _fmtRow([
                _fmtBtn('OCR → TXT', Icons.text_fields, OneDarkColors.green),
              ]),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: OneDarkColors.bg.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.info_outline,
                      size: 16,
                      color: OneDarkColors.fgDim,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'OCR copies the Tesseract language files '
                        '(~4-26 MB) on first run, then works offline.',
                        style: TextStyle(
                          color: OneDarkColors.fgDim,
                          fontSize: 11,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
                        ] else ...[
              Builder(builder: (context) {
                final formats = DocConverter.getAvailableFormats(widget.filePath);
                final Map<String, List<dynamic>> btnConfig = {
                  'PDF': ['PDF', Icons.picture_as_pdf, OneDarkColors.red],
                  'DOCX': ['DOCX', Icons.description, OneDarkColors.cyan],
                  'HTML': ['HTML', Icons.html, OneDarkColors.amber],
                  'TXT': ['TXT', Icons.text_fields, OneDarkColors.green],
                  'Markdown': ['Markdown', Icons.text_snippet, OneDarkColors.purple],
                };
                
                final widgets = <Widget>[];
                for (final fmt in formats) {
                  final cfg = btnConfig[fmt];
                  if (cfg != null) {
                    widgets.add(_fmtBtn(cfg[0] as String, cfg[1] as IconData, cfg[2] as Color));
                  }
                }
                
                final rows = <Widget>[];
                for (var i = 0; i < widgets.length; i += 2) {
                  final rowChildren = <Widget>[widgets[i]];
                  if (i + 1 < widgets.length) {
                    rowChildren.add(widgets[i + 1]);
                  } else {
                    // Add empty spacer if odd number
                    rowChildren.add(const SizedBox.shrink());
                  }
                  rows.add(_fmtRow(rowChildren));
                  if (i + 2 < widgets.length) {
                    rows.add(const SizedBox(height: 8));
                  }
                }
                
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: rows,
                );
              }),
            ],
            if (_converting) ...[
              const SizedBox(height: 16),
              if (_progress != null)
                Column(
                  children: [
                    LinearProgressIndicator(
                      value: _progress,
                      backgroundColor: OneDarkColors.bgDark,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        OneDarkColors.cyan,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _progressText,
                      style: TextStyle(
                        color: OneDarkColors.fgDim,
                        fontSize: 12,
                      ),
                    ),
                  ],
                )
              else
                const Center(child: CircularProgressIndicator()),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: OneDarkColors.red.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  _error!,
                  style: TextStyle(color: OneDarkColors.red, fontSize: 12),
                ),
              ),
            ],
            if (_lastResultPath != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: OneDarkColors.green.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.check_circle,
                      size: 16,
                      color: OneDarkColors.green,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Saved to: ${_friendlyResultPath(_lastResultPath!)}'
                        ' (${_friendlyBytes(File(_lastResultPath!).lengthSync())})',
                        style: TextStyle(
                          color: OneDarkColors.green,
                          fontSize: 11,
                        ),
                        overflow: TextOverflow.ellipsis,
                        maxLines: 2,
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: _openResult,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: OneDarkColors.green,
                        side: BorderSide(color: OneDarkColors.green),
                      ),
                      child: const Text('Open'),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: _moveResult,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: OneDarkColors.cyan,
                        side: BorderSide(color: OneDarkColors.cyan),
                      ),
                      child: const Text('Move'),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }

  Future<void> _moveResult() async {
    if (_lastResultPath == null) return;
    String? destDir = await FilePicker.getDirectoryPath(
      dialogTitle: 'Select destination folder',
    );
    if (destDir == null || destDir.isEmpty) return;
    try {
      final name = p.basename(_lastResultPath!);
      final newPath = p.join(destDir, name);
      await File(_lastResultPath!).rename(newPath);
      if (!mounted) return;
      setState(() => _lastResultPath = newPath);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Moved to $newPath'),
          backgroundColor: OneDarkColors.green,
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Move failed: $e'),
            backgroundColor: OneDarkColors.red,
          ),
        );
      }
    }
  }

  Future<void> _openResult() async {
    if (_lastResultPath == null) return;
    try {
      await OpenFile.open(_lastResultPath!);
    } catch (_) {}
  }

  Widget _fmtRow(List<Widget> children) => Row(
    children:
        children
            .expand((w) => [Expanded(child: w), const SizedBox(width: 8)])
            .toList()
          ..removeLast(),
  );

  Widget _fmtBtn(String label, IconData icon, Color color) =>
      OutlinedButton.icon(
        onPressed: _converting ? null : () => _convert(label),
        icon: Icon(icon, size: 18, color: color),
        label: Text(label),
        style: OutlinedButton.styleFrom(
          foregroundColor: color,
          side: BorderSide(color: color),
        ),
      );
}
