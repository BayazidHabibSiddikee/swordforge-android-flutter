import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:archive/archive.dart';

/// One slide's recovered content, in presentation order.
class PptxSlide {
  final int number;
  final String title;
  final List<String> lines;
  final String notes;
  final List<Uint8List> images;
  const PptxSlide({
    required this.number,
    required this.title,
    required this.lines,
    this.notes = '',
    this.images = const [],
  });

  bool get isEmpty => title.isEmpty && lines.isEmpty && images.isEmpty;
}

class PptxOutline {
  final List<PptxSlide> slides;
  const PptxOutline({required this.slides});
  int get slideCount => slides.length;
}

class _Rel {
  final String type;
  final String target;
  const _Rel(this.type, this.target);
}

/// Pure-Dart PPTX reader (no native deps).
///
/// Recovers, per slide and in real presentation order: title (from the title
/// placeholder), body paragraphs (runs joined per paragraph), table rows,
/// speaker notes, and embedded raster images. It is still not a visual
/// render — positions, shapes, charts and themes are out of scope.
class PptxReader {
  static const int maxFileBytes = 50 * 1024 * 1024;
  static const int maxLinesPerSlide = 200;
  static const int maxImagesPerSlide = 4;
  static const int maxImageBytes = 4 * 1024 * 1024;

  static final _shapeRe = RegExp(r'<p:sp[ >].*?</p:sp>', dotAll: true);
  static final _frameRe = RegExp(
    r'<p:graphicFrame[ >].*?</p:graphicFrame>',
    dotAll: true,
  );
  static final _rowRe = RegExp(r'<a:tr[ >].*?</a:tr>', dotAll: true);
  static final _cellRe = RegExp(r'<a:tc[ >].*?</a:tc>', dotAll: true);
  static final _paraRe = RegExp(r'<a:p[ >].*?</a:p>', dotAll: true);
  static final _runRe = RegExp(r'<a:t(?:\s[^>]*)?>([^<]*)</a:t>|<a:br\b');
  static final _phRe = RegExp(r'<p:ph\b[^>]*>');
  static final _picRe = RegExp(r'<p:pic[ >].*?</p:pic>', dotAll: true);
  static final _embedRe = RegExp(r'r:embed="([^"]+)"');
  static final _imageExtRe = RegExp(r'\.(png|jpe?g|gif|webp|bmp)$');

  static PptxOutline parse(String sourcePath) {
    final file = File(sourcePath);
    if (!file.existsSync()) {
      throw Exception('File not found: $sourcePath');
    }
    if (file.lengthSync() > maxFileBytes) {
      throw Exception('Presentation is too large to open in-app.');
    }
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(file.readAsBytesSync());
    } catch (_) {
      throw Exception(
        'Could not open this file. Only .pptx is supported '
        '(legacy .ppt or a corrupted file).',
      );
    }
    final files = {for (final f in archive.files) f.name: f};
    final slidePaths = _orderedSlidePaths(files);
    if (slidePaths.isEmpty) {
      throw Exception('No slides found — is this a real .pptx file?');
    }

    final slides = <PptxSlide>[];
    for (var i = 0; i < slidePaths.length; i++) {
      final path = slidePaths[i];
      final xml = _text(files[path]);
      if (xml == null) continue;
      final rels = _readRels(files, _relsPath(path));

      var title = '';
      final lines = <String>[];
      for (final m in _shapeRe.allMatches(xml)) {
        final shape = m.group(0)!;
        final type = _placeholderType(shape);
        if (type == 'sldNum' || type == 'ftr' || type == 'dt') continue;
        final paras = _paragraphs(shape);
        if (paras.isEmpty) continue;
        if (title.isEmpty && (type == 'title' || type == 'ctrTitle')) {
          title = paras.join(' ');
          continue;
        }
        lines.addAll(paras);
      }
      for (final f in _frameRe.allMatches(xml)) {
        for (final row in _rowRe.allMatches(f.group(0)!)) {
          final cells = _cellRe
              .allMatches(row.group(0)!)
              .map((c) => _paragraphs(c.group(0)!).join(' '))
              .toList();
          if (cells.any((c) => c.isNotEmpty)) lines.add(cells.join(' | '));
        }
      }
      if (title.isEmpty && lines.isNotEmpty) title = lines.removeAt(0);

      slides.add(
        PptxSlide(
          number: i + 1,
          title: title,
          lines: lines.take(maxLinesPerSlide).toList(),
          notes: _notes(files, rels),
          images: _images(files, path, xml, rels),
        ),
      );
    }
    return PptxOutline(slides: slides);
  }

  static PptxOutline tryParse(String sourcePath) {
    try {
      return parse(sourcePath);
    } catch (_) {
      return const PptxOutline(slides: []);
    }
  }

  // ── slide order ──────────────────────────────────────────────────────────
  static List<String> _orderedSlidePaths(Map<String, ArchiveFile> files) {
    final pres = _text(files['ppt/presentation.xml']);
    final rels = _readRels(files, 'ppt/_rels/presentation.xml.rels');
    final ordered = <String>[];
    if (pres != null) {
      for (final m in RegExp(r'<p:sldId\b[^>]*>').allMatches(pres)) {
        final rel = rels[_attr(m.group(0)!, 'r:id')];
        if (rel == null) continue;
        final path = _resolve('ppt/presentation.xml', rel.target);
        if (files.containsKey(path)) ordered.add(path);
      }
    }
    if (ordered.isNotEmpty) return ordered;

    // Fallback: numeric (not lexical) filename order.
    final re = RegExp(r'^ppt/slides/slide(\d+)\.xml$');
    final found = files.keys.where(re.hasMatch).toList()
      ..sort(
        (a, b) => int.parse(
          re.firstMatch(a)!.group(1)!,
        ).compareTo(int.parse(re.firstMatch(b)!.group(1)!)),
      );
    return found;
  }

  // ── text ─────────────────────────────────────────────────────────────────
  static String? _placeholderType(String shape) {
    final ph = _phRe.firstMatch(shape)?.group(0);
    return ph == null ? null : _attr(ph, 'type');
  }

  /// Paragraph texts of [block]; runs inside one paragraph are joined so a
  /// bold word mid-sentence doesn't become its own bullet.
  static List<String> _paragraphs(String block) {
    final out = <String>[];
    for (final p in _paraRe.allMatches(block)) {
      final buf = StringBuffer();
      for (final r in _runRe.allMatches(p.group(0)!)) {
        buf.write(r.group(1) ?? ' ');
      }
      final text = _unescape(buf.toString()).trim();
      if (text.isNotEmpty) out.add(text);
    }
    return out;
  }

  static String _notes(Map<String, ArchiveFile> files, Map<String, _Rel> rels) {
    final rel = rels.values
        .where((r) => r.type.endsWith('/notesSlide'))
        .firstOrNull;
    if (rel == null) return '';
    final xml = _text(files[_resolve('ppt/slides/x.xml', rel.target)]);
    if (xml == null) return '';
    final parts = <String>[];
    for (final m in _shapeRe.allMatches(xml)) {
      final shape = m.group(0)!;
      if (_placeholderType(shape) == 'body') parts.addAll(_paragraphs(shape));
    }
    return parts.join('\n');
  }

  // ── images ───────────────────────────────────────────────────────────────
  static List<Uint8List> _images(
    Map<String, ArchiveFile> files,
    String slidePath,
    String xml,
    Map<String, _Rel> rels,
  ) {
    final out = <Uint8List>[];
    for (final pic in _picRe.allMatches(xml)) {
      if (out.length >= maxImagesPerSlide) break;
      final id = _embedRe.firstMatch(pic.group(0)!)?.group(1);
      final rel = id == null ? null : rels[id];
      if (rel == null || !_imageExtRe.hasMatch(rel.target.toLowerCase())) {
        continue; // emf/wmf/svg can't be drawn by Image.memory
      }
      final bytes = files[_resolve(slidePath, rel.target)]?.readBytes();
      if (bytes != null && bytes.length <= maxImageBytes) out.add(bytes);
    }
    return out;
  }

  // ── package plumbing ─────────────────────────────────────────────────────
  static String? _text(ArchiveFile? f) {
    final bytes = f?.readBytes();
    return bytes == null ? null : utf8.decode(bytes, allowMalformed: true);
  }

  static String _relsPath(String part) {
    final i = part.lastIndexOf('/');
    return '${part.substring(0, i)}/_rels/${part.substring(i + 1)}.rels';
  }

  static Map<String, _Rel> _readRels(
    Map<String, ArchiveFile> files,
    String relsPath,
  ) {
    final xml = _text(files[relsPath]);
    final out = <String, _Rel>{};
    if (xml == null) return out;
    for (final m in RegExp(r'<Relationship\b[^>]*>').allMatches(xml)) {
      final tag = m.group(0)!;
      final id = _attr(tag, 'Id');
      final target = _attr(tag, 'Target');
      if (id == null || target == null) continue;
      out[id] = _Rel(_attr(tag, 'Type') ?? '', target);
    }
    return out;
  }

  static String? _attr(String tag, String name) =>
      RegExp('\\s${RegExp.escape(name)}="([^"]*)"').firstMatch(tag)?.group(1);

  /// Resolves [target] relative to the directory of part [basePart].
  static String _resolve(String basePart, String target) {
    if (target.startsWith('/')) return target.substring(1);
    final segs = basePart.split('/')..removeLast();
    for (final part in target.split('/')) {
      if (part == '..') {
        if (segs.isNotEmpty) segs.removeLast();
      } else if (part.isNotEmpty && part != '.') {
        segs.add(part);
      }
    }
    return segs.join('/');
  }

  static String _unescape(String s) => s
      .replaceAllMapped(
        RegExp(r'&#x([0-9a-fA-F]+);'),
        (m) => String.fromCharCode(int.parse(m[1]!, radix: 16)),
      )
      .replaceAllMapped(
        RegExp(r'&#(\d+);'),
        (m) => String.fromCharCode(int.parse(m[1]!)),
      )
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&amp;', '&');
}
