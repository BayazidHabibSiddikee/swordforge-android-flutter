import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute, debugPrint;
import 'package:image/image.dart' as img;
import 'dart:io';

import 'package:path/path.dart' as p;

/// Image editing utilities: format conversion and background removal.
///
/// All heavy pixel work runs inside a background isolate via [compute] so
/// the UI stays responsive on low-end devices.
class ImageToolsService {
  static const List<String> supportedExtensions = [
    '.png',
    '.jpg',
    '.jpeg',
    '.gif',
    '.bmp',
    '.webp',
    '.tiff',
    '.tif',
  ];

  /// Output formats supported by the [image] package encoder.
  static const List<String> targetExtensions = [
    '.jpg',
    '.png',
    '.webp',
    '.gif',
    '.tiff',
    '.bmp',
  ];

  static bool isImage(String path) {
    final ext = p.extension(path).toLowerCase();
    return supportedExtensions.contains(ext);
  }

  /// Encodes [image] to the target format bytes, flattening alpha onto
  /// white first for formats without transparency support (JPEG/BMP/GIF).
  static Uint8List _encode(img.Image image, String ext, int quality) {
    switch (ext) {
      case '.jpg':
      case '.jpeg':
        var flat = image;
        if (image.hasAlpha) {
          flat = img.Image(
            width: image.width,
            height: image.height,
            numChannels: 3,
          );
          img.fill(flat, color: img.ColorRgb8(255, 255, 255));
          img.compositeImage(flat, image);
        }
        return Uint8List.fromList(img.encodeJpg(flat, quality: quality));
      case '.png':
        return Uint8List.fromList(img.encodePng(image));
      case '.webp':
        return Uint8List.fromList(img.encodeWebP(image, lossless: true));
      case '.gif':
        var flat = image;
        if (image.numChannels >= 4) {
          flat = image.convert(numChannels: 3, alpha: 255);
        }
        return Uint8List.fromList(img.encodeGif(flat, samplingFactor: 4));
      case '.tiff':
      case '.tif':
        return Uint8List.fromList(img.encodeTiff(image));
      case '.bmp':
        var flat = image;
        if (image.hasAlpha) {
          flat = image.convert(numChannels: 3, alpha: 255);
        }
        return Uint8List.fromList(img.encodeBmp(flat));
      default:
        throw ArgumentError('Unsupported target ext: $ext');
    }
  }

  /// Converts [input] to [targetExt] ('.jpg' or '.png'), saving next to the
  /// source (or [outputDir] when provided). Returns the written path or null.
  static Future<String?> convertImage(
    String input, {
    required String targetExt,
    int quality = 90,
    String? outputDir,
  }) async {
    try {
      return await compute(_convertImageInIsolate, <String, Object?>{
        'input': input,
        'targetExt': targetExt.toLowerCase(),
        'quality': quality,
        'outputDir': outputDir,
      });
    } catch (e) {
      debugPrint('convertImage failed for $input: $e');
      return null;
    }
  }

  /// Generates an in-memory preview of [input] encoded in [targetExt], scaled
  /// down so it stays cheap — powers the live "After" pane of the Before /
  /// After preview in Image Tools (no file is written).
  static Future<Uint8List?> encodePreviewBytes(
    String input, {
    required String targetExt,
    int quality = 80,
    int maxDim = 320,
  }) async {
    try {
      return await compute(_encodePreviewInIsolate, <String, Object?>{
        'input': input,
        'targetExt': targetExt.toLowerCase(),
        'quality': quality,
        'maxDim': maxDim,
      });
    } catch (e) {
      debugPrint('encodePreview failed for $input: $e');
      return null;
    }
  }

  /// Removes a uniform background: estimates the background colour from the
  /// image border, then flood-fills the connected border region to fully
  /// transparent. Output is always PNG (transparency requires it).
  static Future<String?> removeBackground(
    String input, {
    int tolerance = 32,
    String? outputDir,
  }) async {
    try {
      return await compute(_removeBackgroundInIsolate, <String, Object?>{
        'input': input,
        'tolerance': tolerance,
        'outputDir': outputDir,
      });
    } catch (e) {
      debugPrint('removeBackground failed for $input: $e');
      return null;
    }
  }
}

class _ConvertArgs {
  final String input;
  final String targetExt;
  final int quality;
  final String? outputDir;
  const _ConvertArgs(this.input, this.targetExt, this.quality, this.outputDir);
}

String? _convertImageInIsolate(Map<String, Object?> raw) {
  final args = _ConvertArgs(
    raw['input']! as String,
    raw['targetExt']! as String,
    raw['quality']! as int,
    raw['outputDir'] as String?,
  );
  final bytes = File(args.input).readAsBytesSync();
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return null;

  // Delegate to the shared encoder so every target format from
  // [ImageToolsService.targetExtensions] behaves identically (alpha
  // flattening for JPEG/BMP/GIF included).
  final Uint8List encoded;
  try {
    encoded = ImageToolsService._encode(decoded, args.targetExt, args.quality);
  } catch (e) {
    debugPrint('convert encode failed for ${args.input}: $e');
    return null;
  }

  final dir = args.outputDir ?? p.dirname(args.input);
  final stem = p.basenameWithoutExtension(args.input);
  final outPath = _uniquePath('$dir/$stem${args.targetExt}', suffix: '_converted');
  try {
    File(outPath).writeAsBytesSync(encoded, flush: true);
  } catch (e) {
    debugPrint('convert write failed: $e');
    return null;
  }
  return outPath;
}

class _PreviewArgs {
  final String input;
  final String targetExt;
  final int quality;
  final int maxDim;
  const _PreviewArgs(
    this.input,
    this.targetExt,
    this.quality,
    this.maxDim,
  );
}

Uint8List? _encodePreviewInIsolate(Map<String, Object?> raw) {
  final args = _PreviewArgs(
    raw['input']! as String,
    raw['targetExt']! as String,
    raw['quality']! as int,
    raw['maxDim']! as int,
  );
  final bytes = File(args.input).readAsBytesSync();
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return null;

  var preview = decoded;
  final largest = preview.width > preview.height ? preview.width : preview.height;
  if (largest > args.maxDim && largest > 0) {
    preview = img.copyResize(
      preview,
      width: preview.width >= preview.height ? args.maxDim : null,
      height: preview.height > preview.width ? args.maxDim : null,
      interpolation: img.Interpolation.average,
    );
  }

  // Delegate to the shared encoder so the preview matches the real target
  // format exactly (alpha flattening for JPEG/BMP/GIF included).
  try {
    return ImageToolsService._encode(preview, args.targetExt, args.quality);
  } catch (e) {
    debugPrint('preview encode failed for ${args.input}: $e');
    return null;
  }
}

class _RemoveBgArgs {
  final String input;
  final int tolerance;
  final String? outputDir;
  const _RemoveBgArgs(this.input, this.tolerance, this.outputDir);
}

String? _removeBackgroundInIsolate(Map<String, Object?> raw) {
  final args = _RemoveBgArgs(
    raw['input']! as String,
    raw['tolerance']! as int,
    raw['outputDir'] as String?,
  );
  final bytes = File(args.input).readAsBytesSync();
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return null;
  // Guarantee an alpha channel so erased pixels can actually be transparent.
  final img.Image image =
      decoded.numChannels < 4 ? decoded.convert(numChannels: 4) : decoded;

  final w = image.width;
  final h = image.height;
  final bg = _estimateBackgroundColor(decoded, w, h);
  if (bg == null) return null;
  final tol = args.tolerance.toDouble();

  final visited = Uint8List(w * h);
  final queue = Queue<int>();
  void visit(int x, int y) {
    final idx = y * w + x;
    if (visited[idx] != 0) return;
    final c = image.getPixel(x, y);
    if (_colorDistance(c, bg) > tol) return;
    visited[idx] = 1;
    queue.add(idx);
  }

  for (int x = 0; x < w; x++) {
    visit(x, 0);
    visit(x, h - 1);
  }
  for (int y = 0; y < h; y++) {
    visit(0, y);
    visit(w - 1, y);
  }

  while (queue.isNotEmpty) {
    final idx = queue.removeFirst();
    final x = idx % w;
    final y = idx ~/ w;
    image.setPixelRgba(x, y, 0, 0, 0, 0);
    if (x > 0) visit(x - 1, y);
    if (x < w - 1) visit(x + 1, y);
    if (y > 0) visit(x, y - 1);
    if (y < h - 1) visit(x, y + 1);
  }

  final encoded = Uint8List.fromList(img.encodePng(image));
  final dir = args.outputDir ?? p.dirname(args.input);
  final stem = p.basenameWithoutExtension(args.input);
  final outPath = _uniquePath('$dir/${stem}_nobg.png', suffix: '_nobg');
  try {
    File(outPath).writeAsBytesSync(encoded, flush: true);
  } catch (e) {
    debugPrint('removeBackground write failed: $e');
    return null;
  }
  return outPath;
}

/// Samples the border ring of the image and returns the most common
/// quantised colour — a robust estimate for uniform backgrounds.
int? _estimateBackgroundColor(img.Image image, int w, int h) {
  final buckets = <int, int>{};
  void addBucket(int x, int y) {
    final c = image.getPixel(x, y);
    // Quantise to 16-level buckets to merge anti-aliasing noise.
    final key = ((c.r.toInt() >> 4) << 8) | ((c.g.toInt() >> 4) << 4) | (c.b.toInt() >> 4);
    buckets[key] = (buckets[key] ?? 0) + 1;
  }

  final stepX = (w / 128).ceil().clamp(1, w);
  final stepY = (h / 128).ceil().clamp(1, h);
  for (int x = 0; x < w; x += stepX) {
    addBucket(x, 0);
    addBucket(x, h - 1);
  }
  for (int y = 0; y < h; y += stepY) {
    addBucket(0, y);
    addBucket(w - 1, y);
  }
  if (buckets.isEmpty) return null;

  var bestKey = -1;
  var bestCount = 0;
  buckets.forEach((key, count) {
    if (count > bestCount) {
      bestCount = count;
      bestKey = key;
    }
  });
  final r = ((bestKey >> 8) & 0xF) << 4 | 8;
  final g = ((bestKey >> 4) & 0xF) << 4 | 8;
  final b = (bestKey & 0xF) << 4 | 8;
  return (255 << 24) | (r << 16) | (g << 8) | b;
}

double _colorDistance(img.Pixel c, int bg) {
  final br = (bg >> 16) & 0xFF;
  final bgg = (bg >> 8) & 0xFF;
  final bb = bg & 0xFF;
  final dr = (c.r.toInt() - br).toDouble();
  final dg = (c.g.toInt() - bgg).toDouble();
  final db = (c.b.toInt() - bb).toDouble();
  return math.sqrt(dr * dr + dg * dg + db * db);
}

String _uniquePath(String candidate, {String suffix = '_1'}) {
  if (!File(candidate).existsSync()) return candidate;
  final dir = p.dirname(candidate);
  final ext = p.extension(candidate);
  final stem = p.basenameWithoutExtension(candidate);
  for (int i = 1; i < 1000; i++) {
    final alt = '$dir/$stem$suffix$i$ext';
    if (!File(alt).existsSync()) return alt;
  }
  return '$dir/$stem$suffix${DateTime.now().millisecondsSinceEpoch}$ext';
}
