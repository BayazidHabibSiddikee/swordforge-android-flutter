import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart' show Colors, Offset, TextDirection, TextPainter, TextSpan, TextStyle, debugPrint;
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import '../services/doc_converter.dart';
import 'safe_file_writer.dart';

/// Exports extracted text as PDF / DOCX / MD / TXT / PNG / JPG files.
///
/// Outputs are written next to the source file (mirrors the existing
/// "Save .txt" convention) with resilient fallback to app documents when the
/// source directory is not writable.
class TextExportService {
  TextExportService._();

  /// Rendered-text image is capped to keep canvas sizes sane.
  static const _imageCharLimit = 15000;

  static const List<String> formats = ['PDF', 'DOCX', 'MD', 'TXT', 'PNG', 'JPG'];

  /// Returns the path actually written, or null when the export fails.
  static Future<String?> export({
    required String sourcePath,
    required String text,
    required String format,
  }) async {
    switch (format.toUpperCase()) {
      case 'TXT':
        return _writeText(sourcePath, '.txt', text);
      case 'MD':
        return _writeText(sourcePath, '.md', text);
      case 'PDF':
        return _viaTextPipeline(sourcePath, text, '.pdf');
      case 'DOCX':
        return _viaTextPipeline(sourcePath, text, '.docx');
      case 'PNG':
      case 'JPG':
        final bytes = await _renderTextImage(
          text,
          jpeg: format.toUpperCase() == 'JPG',
        );
        if (bytes == null) return null;
        return writeBytesResilient(
          _outputPath(sourcePath, '.${format.toLowerCase()}'),
          bytes,
        );
      default:
        return null;
    }
  }

  static String _outputPath(String sourcePath, String ext) =>
      '${p.withoutExtension(sourcePath)}$ext';

  static Future<String?> _writeText(
    String sourcePath,
    String ext,
    String text,
  ) async {
    try {
      return await writeBytesResilient(
        _outputPath(sourcePath, ext),
        Uint8List.fromList(text.codeUnits),
      );
    } catch (e) {
      debugPrint('TextExport write$ext failed: $e');
      return null;
    }
  }

  /// Feeds [text] through DocConverter's tested text → PDF / DOCX pipeline
  /// using a system-temp .txt seed, then relocates the result next to the
  /// source file (DocConverter writes beside the seed).
  static Future<String?> _viaTextPipeline(
    String sourcePath,
    String text,
    String targetExt,
  ) async {
    final seed = p.join(
      Directory.systemTemp.path,
      'swordfm_export_${DateTime.now().millisecondsSinceEpoch}.txt',
    );
    File? seedFile;
    try {
      seedFile = await File(seed).writeAsString(text, flush: true);
      final result = targetExt == '.pdf'
          ? await DocConverter.textToPdf(seed)
          : await DocConverter.toDocx(seed);
      if (result == null) return null;
      final bytes = await File(result).readAsBytes();
      final finalPath = await writeBytesResilient(
        _outputPath(sourcePath, targetExt),
        bytes,
      );
      try {
        await File(result).delete();
      } catch (_) {}
      return finalPath;
    } catch (e) {
      debugPrint('TextExport -> $targetExt failed: $e');
      return null;
    } finally {
      try {
        await seedFile?.delete();
      } catch (_) {}
    }
  }

  /// Renders the text onto a white A4-ish canvas with automatic wrapping via
  /// TextPainter; PNG straight from the rasterizer, JPG through the `image`
  /// package (RGBA → JPEG, quality 92).
  static Future<Uint8List?> _renderTextImage(
    String text, {
    required bool jpeg,
  }) async {
    try {
      var body = text;
      if (body.length > _imageCharLimit) {
        body = '${body.substring(0, _imageCharLimit)}\n\n[truncated]';
      }

      const double width = 1080;
      const double pad = 48;
      const double fontSize = 19;

      final tp = TextPainter(
        text: TextSpan(
          text: body,
          style: const TextStyle(
            fontSize: fontSize,
            height: 1.5,
            color: Colors.black,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(
          minWidth: width - pad * 2,
          maxWidth: width - pad * 2,
        );

      final int imageHeight = (tp.height + pad * 2).ceil();
      final int imageWidth = width.ceil();

      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      canvas.drawPaint(ui.Paint()..color = Colors.white);
      tp.paint(canvas, const Offset(pad, pad));
      final picture = recorder.endRecording();
      final image = await picture.toImage(imageWidth, imageHeight);

      if (!jpeg) {
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        return data?.buffer.asUint8List();
      }

      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null) return null;
      final decoded = img.Image.fromBytes(
        width: imageWidth,
        height: imageHeight,
        bytes: data.buffer,
        order: img.ChannelOrder.rgba,
      );
      return Uint8List.fromList(img.encodeJpg(decoded, quality: 92));
    } catch (e) {
      debugPrint('TextExport image render failed: $e');
      return null;
    }
  }
}
