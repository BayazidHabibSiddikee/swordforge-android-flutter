// docx_reader.dart
//
// A much more faithful DOCX reader + Flutter viewer.
//
// pubspec dependencies: archive, xml, path   (path_provider no longer needed —
// images are kept in memory and shown with Image.memory).
//
// Usage:
//   DocxFileView(path: '/path/to/file.docx', onOpenLink: (url) => launchUrl(Uri.parse(url)))
//   // or
//   final doc = await DocxReader.parse(path);   // parsed in a background isolate
//   DocxView(document: doc)
//
// What it handles:
//  * styles.xml  : docDefaults, style inheritance (basedOn), paragraph/character/table styles
//                  -> real fonts sizes, colors, bold/italic, spacing, heading looks
//  * numbering.xml: real bullets, 1. 2. 3., a) b), i) ii), multi-level "1.1.2", restarts
//  * tables      : column widths, colspan, vertical merge, borders, shading, header-row/banded
//                  table-style formatting, nested tables
//  * images      : inline + floating (PNG/JPG/GIF/WEBP/BMP), VML images, text boxes
//  * fields      : PAGE/NUMPAGES/PAGEREF/TOC page numbers hidden, HYPERLINK fields work
//  * tracked changes (deletions dropped), hidden text, footnotes, page breaks
//  * paragraph indent, alignment, borders, shading, line spacing, contextual spacing
//  * complex scripts (Bengali, Arabic, Hindi...) use the szCs/bCs/iCs formatting, RTL paragraphs
//
// Not handled (needs a real layout engine): headers/footers, exact pagination, floating shape
// positioning, EMF/WMF images, charts, SmartArt, equations.

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as pth;
import 'package:xml/xml.dart';

// ===========================================================================
// Model
// ===========================================================================

class DocxDocument {
  final List<DocxBlock> blocks;
  final List<DocxFootnote> footnotes;
  final int embeddedImageCount;
  const DocxDocument({
    required this.blocks,
    this.footnotes = const [],
    this.embeddedImageCount = 0,
  });
}

class DocxFootnote {
  final int number;
  final List<DocxBlock> blocks;
  const DocxFootnote(this.number, this.blocks);
}

sealed class DocxBlock {
  const DocxBlock();
}

enum DocxAlignment { left, center, right, both }

class DocxBorder {
  final double width; // pt
  final int color; // 0xAARRGGBB
  const DocxBorder(this.width, this.color);
}

class DocxBorders {
  final DocxBorder? top, right, bottom, left;
  const DocxBorders({this.top, this.right, this.bottom, this.left});
  bool get isEmpty =>
      top == null && right == null && bottom == null && left == null;
}

class DocxTextStyle {
  final bool? bold, italic, underline, strike, caps, hidden, boldCs, italicCs;
  final int? color, highlight, vertAlign; // vertAlign: 1 sup, -1 sub, 0 normal
  final double? size, sizeCs; // pt
  final String? font;
  const DocxTextStyle({
    this.bold,
    this.italic,
    this.underline,
    this.strike,
    this.caps,
    this.hidden,
    this.boldCs,
    this.italicCs,
    this.color,
    this.highlight,
    this.vertAlign,
    this.size,
    this.sizeCs,
    this.font,
  });

  DocxTextStyle merge(DocxTextStyle? o) {
    if (o == null) return this;
    return DocxTextStyle(
      bold: o.bold ?? bold,
      italic: o.italic ?? italic,
      underline: o.underline ?? underline,
      strike: o.strike ?? strike,
      caps: o.caps ?? caps,
      hidden: o.hidden ?? hidden,
      boldCs: o.boldCs ?? boldCs,
      italicCs: o.italicCs ?? italicCs,
      color: o.color ?? color,
      highlight: o.highlight ?? highlight,
      vertAlign: o.vertAlign ?? vertAlign,
      size: o.size ?? size,
      sizeCs: o.sizeCs ?? sizeCs,
      font: o.font ?? font,
    );
  }

  /// Formatting Word applies to complex-script text (Bengali, Arabic, ...).
  DocxTextStyle forComplex() => DocxTextStyle(
    bold: boldCs ?? bold,
    italic: italicCs ?? italic,
    underline: underline,
    strike: strike,
    caps: caps,
    hidden: hidden,
    color: color,
    highlight: highlight,
    vertAlign: vertAlign,
    size: sizeCs ?? size,
    font: font,
  );
}

class DocxImageData {
  final Uint8List bytes;
  final double? widthPt, heightPt;
  const DocxImageData(this.bytes, this.widthPt, this.heightPt);
}

/// One inline piece of a paragraph: text, or an image.
class DocxRun {
  final String text;
  final DocxTextStyle style;
  final String? link;
  final DocxImageData? image;
  const DocxRun(
    this.text, {
    this.style = const DocxTextStyle(),
    this.link,
    this.image,
  });
}

class DocxListMarker {
  final String text;
  final DocxTextStyle style;
  final bool bullet;
  const DocxListMarker(this.text, this.style, this.bullet);
}

class DocxParagraph extends DocxBlock {
  final List<DocxRun> runs;
  final DocxAlignment alignment;
  final double indentLeft,
      indentRight,
      firstLine; // pt (firstLine < 0 = hanging)
  final double spaceBefore, spaceAfter; // pt
  final double? lineHeight; // multiplier, null = single
  final int? shading;
  final DocxBorders? borders;
  final DocxListMarker? marker;
  final double markSize; // pt, used for empty paragraphs
  final int headingLevel; // 0 = body text
  final String? styleId;
  final bool contextualSpacing;
  final bool rtl;
  const DocxParagraph({
    required this.runs,
    this.alignment = DocxAlignment.left,
    this.indentLeft = 0,
    this.indentRight = 0,
    this.firstLine = 0,
    this.spaceBefore = 0,
    this.spaceAfter = 0,
    this.lineHeight,
    this.shading,
    this.borders,
    this.marker,
    this.markSize = 11,
    this.headingLevel = 0,
    this.styleId,
    this.contextualSpacing = false,
    this.rtl = false,
  });
}

class DocxCell {
  final List<DocxBlock> blocks;
  final int colStart, span;
  final bool vMergeContinue;
  final String? vAlign;
  int? shading;
  DocxBorders borders;
  DocxCell({
    required this.blocks,
    required this.colStart,
    required this.span,
    required this.vMergeContinue,
    required this.vAlign,
    required this.shading,
    required this.borders,
  });
}

class DocxRow {
  final List<DocxCell> cells;
  final bool isHeader;
  const DocxRow(this.cells, this.isHeader);
}

class DocxTable extends DocxBlock {
  final List<DocxRow> rows;
  final List<double> colWidths; // pt
  const DocxTable(this.rows, this.colWidths);
}

/// Page break.
class DocxDivider extends DocxBlock {
  const DocxDivider();
}

class DocxParseException implements Exception {
  final String message;
  DocxParseException(this.message);
  @override
  String toString() => 'DocxParseException: $message';
}

// ===========================================================================
// Parser
// ===========================================================================

class DocxReader {
  /// Parses a .docx file (in a background isolate).
  static Future<DocxDocument> parse(String path) async {
    final file = File(path);
    if (!await file.exists()) {
      throw DocxParseException('File not found: $path');
    }
    final bytes = await file.readAsBytes();
    return Isolate.run(() => parseBytes(bytes));
  }

  /// Synchronous parse of raw .docx bytes.
  static DocxDocument parseBytes(Uint8List bytes) => _Parser(bytes).run();
}

extension _Xml on XmlElement {
  /// First child with this local name.
  XmlElement? c(String local) {
    for (final e in childElements) {
      if (e.name.local == local) return e;
    }
    return null;
  }

  Iterable<XmlElement> cs(String local) =>
      childElements.where((e) => e.name.local == local);

  /// Attribute by local name (ignores the w:/r: prefix).
  String? a(String local) {
    for (final at in attributes) {
      if (at.name.local == local) return at.value;
    }
    return null;
  }

  /// First descendant with this local name.
  XmlElement? d(String local) {
    for (final e in descendantElements) {
      if (e.name.local == local) return e;
    }
    return null;
  }
}

class _PPr {
  final DocxAlignment? align;
  final double? left, right, first, before, after, lineMult;
  final int? shading, numId, ilvl, outline;
  final DocxBorders? borders;
  final bool? pageBreakBefore, contextual, bidi;
  final String? styleId;
  final DocxTextStyle markStyle;
  const _PPr({
    this.align,
    this.left,
    this.right,
    this.first,
    this.before,
    this.after,
    this.lineMult,
    this.shading,
    this.numId,
    this.ilvl,
    this.outline,
    this.borders,
    this.pageBreakBefore,
    this.contextual,
    this.bidi,
    this.styleId,
    this.markStyle = const DocxTextStyle(),
  });

  _PPr merge(_PPr o) => _PPr(
    align: o.align ?? align,
    left: o.left ?? left,
    right: o.right ?? right,
    first: o.first ?? first,
    before: o.before ?? before,
    after: o.after ?? after,
    lineMult: o.lineMult ?? lineMult,
    shading: o.shading ?? shading,
    numId: o.numId ?? numId,
    ilvl: o.ilvl ?? ilvl,
    outline: o.outline ?? outline,
    borders: o.borders ?? borders,
    pageBreakBefore: o.pageBreakBefore ?? pageBreakBefore,
    contextual: o.contextual ?? contextual,
    bidi: o.bidi ?? bidi,
    styleId: o.styleId ?? styleId,
    markStyle: markStyle.merge(o.markStyle),
  );
}

class _Style {
  final String id, type;
  final String? name, basedOn;
  final bool isDefault;
  final _PPr p;
  final DocxTextStyle r;
  final XmlElement el;
  _Style(
    this.id,
    this.type,
    this.name,
    this.basedOn,
    this.isDefault,
    this.p,
    this.r,
    this.el,
  );
}

class _Resolved {
  final _PPr p;
  final DocxTextStyle r;
  final int heading;
  const _Resolved(this.p, this.r, this.heading);
}

class _Level {
  final String fmt, text;
  final int start;
  final _PPr p;
  final DocxTextStyle r;
  const _Level(this.fmt, this.text, this.start, this.p, this.r);
}

class _Cond {
  final DocxTextStyle r;
  final int? shade;
  const _Cond(this.r, this.shade);
}

class _TblStyle {
  final Map<String, DocxBorder?> borders;
  final _PPr p;
  final DocxTextStyle r;
  final Map<String, _Cond> cond;
  const _TblStyle(this.borders, this.p, this.r, this.cond);
}

class _Field {
  String instr = '';
  bool inResult = false;
  String get type {
    final t = instr.trim();
    if (t.isEmpty) return '';
    return t.split(RegExp(r'\s+')).first.toUpperCase();
  }

  String? get url {
    if (instr.contains(r'\l')) return null;
    final m = RegExp(
      r'HYPERLINK\s+"([^"]+)"',
      caseSensitive: false,
    ).firstMatch(instr);
    return m?.group(1);
  }
}

class _Parser {
  _Parser(this.bytes);
  final Uint8List bytes;
  late final Archive _zip;

  // Parts
  Map<String, String> _rels = {};
  final Map<String, _Style> _styles = {};
  final Map<String, _Resolved> _resolved = {};
  final Map<String, _TblStyle> _tblStyles = {};
  _PPr _ddP = const _PPr();
  DocxTextStyle _ddR = const DocxTextStyle();
  String? _defPara, _defTable;

  // Numbering
  final Map<int, Map<int, _Level>> _abstract = {};
  final Map<int, int> _numToAbs = {};
  final Map<int, Map<int, int>> _startOv = {};
  final Map<int, List<int>> _counters = {};

  // Footnotes
  final Map<int, XmlElement> _fnEls = {};
  final List<int> _fnRefs = [];

  // Walk state
  final List<_Field> _fields = [];
  List<DocxBlock> _pending = [];
  bool _sawBreak = false;
  DocxTextStyle _tableR = const DocxTextStyle();
  _PPr _tableP = const _PPr();
  final Map<String, Uint8List?> _imgCache = {};
  int _imageCount = 0;

  static const _pageLike = {
    'PAGE',
    'NUMPAGES',
    'PAGEREF',
    'SECTIONPAGES',
    'NUMWORDS',
    'NUMCHARS',
  };
  static const _linkStyle = DocxTextStyle(underline: true, color: 0xFF0563C1);
  static const _highlights = <String, int>{
    'yellow': 0xFFFFFF00,
    'green': 0xFF00FF00,
    'cyan': 0xFF00FFFF,
    'magenta': 0xFFFF00FF,
    'blue': 0xFF0000FF,
    'red': 0xFFFF0000,
    'darkBlue': 0xFF000080,
    'darkCyan': 0xFF008080,
    'darkGreen': 0xFF008000,
    'darkMagenta': 0xFF800080,
    'darkRed': 0xFF800000,
    'darkYellow': 0xFF808000,
    'darkGray': 0xFF808080,
    'lightGray': 0xFFC0C0C0,
    'black': 0xFF000000,
    'white': 0xFFFFFFFF,
  };

  // ---------------------------------------------------------------- entry

  DocxDocument run() {
    try {
      _zip = ZipDecoder().decodeBytes(bytes);
    } catch (e) {
      throw DocxParseException('Not a valid .docx file: $e');
    }
    final docStr = _read('word/document.xml');
    if (docStr == null) {
      throw DocxParseException('Missing word/document.xml — not a real .docx');
    }
    final relsStr = _read('word/_rels/document.xml.rels');
    if (relsStr != null) _rels = _parseRels(relsStr);

    _tryXml(_read('word/styles.xml'), _loadStyles);
    _tryXml(_read('word/numbering.xml'), _loadNumbering);
    _tryXml(_read('word/footnotes.xml'), (d) {
      for (final f in d.rootElement.cs('footnote')) {
        final id = int.tryParse(f.a('id') ?? '');
        final type = f.a('type');
        if (id != null && id > 0 && (type == null || type == 'normal')) {
          _fnEls[id] = f;
        }
      }
    });

    final XmlDocument doc;
    try {
      doc = XmlDocument.parse(docStr);
    } catch (e) {
      throw DocxParseException('Corrupt document.xml: $e');
    }
    final body = doc.rootElement.c('body');
    if (body == null) throw DocxParseException('Missing <w:body>');

    final blocks = _parseBlocks(body);
    final footnotes = <DocxFootnote>[];
    for (var i = 0; i < _fnRefs.length; i++) {
      final el = _fnEls[_fnRefs[i]];
      if (el != null) footnotes.add(DocxFootnote(i + 1, _parseBlocks(el)));
    }
    return DocxDocument(
      blocks: blocks,
      footnotes: footnotes,
      embeddedImageCount: _imageCount,
    );
  }

  String? _read(String name) {
    final f = _zip.findFile(name);
    final b = f?.readBytes();
    return b == null ? null : utf8.decode(b, allowMalformed: true);
  }

  void _tryXml(String? s, void Function(XmlDocument) fn) {
    if (s == null) return;
    try {
      fn(XmlDocument.parse(s));
    } catch (e) {
      debugPrint('Warning: ignored exception $e');
      // Bad optional part: render without it rather than failing.
    }
  }

  Map<String, String> _parseRels(String xml) {
    final m = <String, String>{};
    try {
      for (final rel in XmlDocument.parse(
        xml,
      ).findAllElements('Relationship')) {
        final id = rel.getAttribute('Id');
        final t = rel.getAttribute('Target');
        if (id != null && t != null) m[id] = t;
      }
    } catch (e) {
      debugPrint('Warning: ignored exception $e');
    }
    return m;
  }

  // ------------------------------------------------------------- helpers

  static int? _hex(String? v) {
    if (v == null || v.length != 6) return null;
    final n = int.tryParse(v, radix: 16);
    return n == null ? null : (0xFF000000 | n);
  }

  static bool? _on(XmlElement? e) {
    if (e == null) return null;
    final v = e.a('val');
    if (v == null) return true;
    return !(v == '0' || v == 'false' || v == 'off' || v == 'none');
  }

  static double? _tw(String? v) {
    final d = double.tryParse(v ?? '');
    return d == null ? null : d / 20;
  }

  static bool _hasComplex(String t) {
    for (final u in t.runes) {
      if ((u >= 0x0590 && u <= 0x08FF) || (u >= 0x0900 && u <= 0x0DFF)) {
        return true;
      }
    }
    return false;
  }

  DocxBorder? _border(XmlElement? b) {
    if (b == null) return null;
    final v = b.a('val');
    if (v == null || v == 'nil' || v == 'none') return null;
    final sz = double.tryParse(b.a('sz') ?? '') ?? 4;
    return DocxBorder(sz / 8, _hex(b.a('color')) ?? 0xFF000000);
  }

  DocxBorders? _parseBorders(XmlElement? e) {
    if (e == null) return null;
    final b = DocxBorders(
      top: _border(e.c('top')),
      left: _border(e.c('left') ?? e.c('start')),
      bottom: _border(e.c('bottom')),
      right: _border(e.c('right') ?? e.c('end')),
    );
    return b.isEmpty ? null : b;
  }

  Map<String, DocxBorder?> _parseTblBorders(XmlElement? b) {
    final m = <String, DocxBorder?>{};
    if (b == null) return m;
    for (final e in b.childElements) {
      var k = e.name.local;
      if (k == 'start') k = 'left';
      if (k == 'end') k = 'right';
      m[k] = _border(e);
    }
    return m;
  }

  DocxTextStyle _parseRPr(XmlElement? r) {
    if (r == null) return const DocxTextStyle();
    final sz = double.tryParse(r.c('sz')?.a('val') ?? '');
    final szCs = double.tryParse(r.c('szCs')?.a('val') ?? '');
    final fonts = r.c('rFonts');
    final va = r.c('vertAlign')?.a('val');
    final hl = r.c('highlight')?.a('val');
    return DocxTextStyle(
      bold: _on(r.c('b')),
      italic: _on(r.c('i')),
      boldCs: _on(r.c('bCs')),
      italicCs: _on(r.c('iCs')),
      underline: _on(r.c('u')),
      strike: _on(r.c('strike')) ?? _on(r.c('dstrike')),
      caps: _on(r.c('caps')),
      hidden: _on(r.c('vanish')),
      color: _hex(r.c('color')?.a('val')),
      highlight: hl != null ? _highlights[hl] : _hex(r.c('shd')?.a('fill')),
      size: sz == null || sz <= 0 ? null : sz / 2,
      sizeCs: szCs == null || szCs <= 0 ? null : szCs / 2,
      font: fonts?.a('ascii') ?? fonts?.a('hAnsi'),
      vertAlign: va == 'superscript'
          ? 1
          : (va == 'subscript' ? -1 : (va == 'baseline' ? 0 : null)),
    );
  }

  _PPr _parsePPr(XmlElement? e) {
    if (e == null) return const _PPr();
    final ind = e.c('ind');
    final sp = e.c('spacing');
    final numPr = e.c('numPr');
    final jc = e.c('jc')?.a('val');

    double? first;
    if (ind != null) {
      final hg = _tw(ind.a('hanging'));
      first = hg != null ? -hg : _tw(ind.a('firstLine'));
    }
    double? mult;
    final line = double.tryParse(sp?.a('line') ?? '');
    final rule = sp?.a('lineRule');
    if (line != null && line > 0 && (rule == null || rule == 'auto')) {
      mult = line / 240;
    }

    final outline = int.tryParse(e.c('outlineLvl')?.a('val') ?? '');
    return _PPr(
      align: switch (jc) {
        'center' => DocxAlignment.center,
        'right' || 'end' => DocxAlignment.right,
        'both' || 'distribute' || 'justify' => DocxAlignment.both,
        'left' || 'start' => DocxAlignment.left,
        _ => null,
      },
      left: _tw(ind?.a('left') ?? ind?.a('start')),
      right: _tw(ind?.a('right') ?? ind?.a('end')),
      first: first,
      before: _tw(sp?.a('before')),
      after: _tw(sp?.a('after')),
      lineMult: mult,
      shading: _hex(e.c('shd')?.a('fill')),
      numId: int.tryParse(numPr?.c('numId')?.a('val') ?? ''),
      ilvl: int.tryParse(numPr?.c('ilvl')?.a('val') ?? ''),
      outline: (outline != null && outline < 9) ? outline : null,
      borders: _parseBorders(e.c('pBdr')),
      pageBreakBefore: _on(e.c('pageBreakBefore')),
      contextual: _on(e.c('contextualSpacing')),
      bidi: _on(e.c('bidi')),
      styleId: e.c('pStyle')?.a('val'),
      markStyle: _parseRPr(e.c('rPr')),
    );
  }

  // -------------------------------------------------------------- styles

  void _loadStyles(XmlDocument d) {
    final root = d.rootElement;
    final dd = root.c('docDefaults');
    _ddR = _parseRPr(dd?.c('rPrDefault')?.c('rPr'));
    _ddP = _parsePPr(dd?.c('pPrDefault')?.c('pPr'));
    for (final s in root.cs('style')) {
      final id = s.a('styleId');
      if (id == null) continue;
      final type = s.a('type') ?? 'paragraph';
      final def = s.a('default');
      final isDef = def == '1' || def == 'true';
      _styles[id] = _Style(
        id,
        type,
        s.c('name')?.a('val'),
        s.c('basedOn')?.a('val'),
        isDef,
        _parsePPr(s.c('pPr')),
        _parseRPr(s.c('rPr')),
        s,
      );
      if (isDef && type == 'paragraph') _defPara = id;
      if (isDef && type == 'table') _defTable = id;
    }
  }

  List<_Style> _chain(String? id) {
    final chain = <_Style>[];
    final seen = <String>{};
    var cur = id == null ? null : _styles[id];
    while (cur != null && seen.add(cur.id)) {
      chain.add(cur);
      cur = cur.basedOn == null ? null : _styles[cur.basedOn];
    }
    return chain;
  }

  _Resolved _resolve(String? id) {
    if (id == null) return const _Resolved(_PPr(), DocxTextStyle(), 0);
    return _resolved.putIfAbsent(id, () {
      final chain = _chain(id);
      var p = const _PPr();
      var r = const DocxTextStyle();
      for (final s in chain.reversed) {
        p = p.merge(s.p);
        r = r.merge(s.r);
      }
      var heading = 0;
      for (final s in chain) {
        final n = (s.name ?? s.id).toLowerCase();
        final m = RegExp(r'^heading ?(\d)$').firstMatch(n);
        if (m != null) {
          heading = int.parse(m.group(1)!);
          break;
        }
        if (n == 'title') {
          heading = 1;
          break;
        }
      }
      if (heading == 0 && p.outline != null) heading = p.outline! + 1;
      if (heading == 0) {
        final m = RegExp(r'^heading ?(\d)$', caseSensitive: false).firstMatch(id);
        if (m != null) heading = int.parse(m.group(1)!);
      }
      return _Resolved(p, r, heading);
    });
  }

  _TblStyle _tableStyle(String? id) {
    if (id == null) return const _TblStyle({}, _PPr(), DocxTextStyle(), {});
    return _tblStyles.putIfAbsent(id, () {
      final borders = <String, DocxBorder?>{};
      var p = const _PPr();
      var r = const DocxTextStyle();
      final cond = <String, _Cond>{};
      for (final s in _chain(id).reversed) {
        borders.addAll(_parseTblBorders(s.el.c('tblPr')?.c('tblBorders')));
        p = p.merge(s.p);
        r = r.merge(s.r);
        for (final sp in s.el.cs('tblStylePr')) {
          final t = sp.a('type');
          if (t == null) continue;
          final prev = cond[t];
          cond[t] = _Cond(
            (prev?.r ?? const DocxTextStyle()).merge(_parseRPr(sp.c('rPr'))),
            _hex(sp.c('tcPr')?.c('shd')?.a('fill')) ?? prev?.shade,
          );
        }
      }
      return _TblStyle(borders, p, r, cond);
    });
  }

  // ----------------------------------------------------------- numbering

  void _loadNumbering(XmlDocument d) {
    final root = d.rootElement;
    for (final a in root.cs('abstractNum')) {
      final id = int.tryParse(a.a('abstractNumId') ?? '');
      if (id == null) continue;
      final lv = <int, _Level>{};
      for (final l in a.cs('lvl')) {
        final i = int.tryParse(l.a('ilvl') ?? '');
        if (i == null) continue;
        lv[i] = _Level(
          l.c('numFmt')?.a('val') ?? 'decimal',
          l.c('lvlText')?.a('val') ?? '',
          int.tryParse(l.c('start')?.a('val') ?? '') ?? 1,
          _parsePPr(l.c('pPr')),
          _parseRPr(l.c('rPr')),
        );
      }
      _abstract[id] = lv;
    }
    for (final n in root.cs('num')) {
      final id = int.tryParse(n.a('numId') ?? '');
      final abs = int.tryParse(n.c('abstractNumId')?.a('val') ?? '');
      if (id == null || abs == null) continue;
      _numToAbs[id] = abs;
      for (final ov in n.cs('lvlOverride')) {
        final i = int.tryParse(ov.a('ilvl') ?? '');
        final s = int.tryParse(ov.c('startOverride')?.a('val') ?? '');
        if (i != null && s != null) (_startOv[id] ??= {})[i] = s;
      }
    }
  }

  _Level? _levelFor(int numId, int ilvl) {
    final abs = _numToAbs[numId];
    return abs == null ? null : _abstract[abs]?[ilvl];
  }

  DocxListMarker? _marker(
    int numId,
    int ilvl,
    DocxTextStyle base,
    DocxTextStyle mark,
  ) {
    if (ilvl < 0 || ilvl > 8) return null;
    final abs = _numToAbs[numId];
    final levels = abs == null ? null : _abstract[abs];
    final lv = levels?[ilvl];
    if (abs == null || lv == null) return null;

    final key = _startOv.containsKey(numId) ? -numId - 1 : abs;
    final c = _counters.putIfAbsent(key, () => List<int>.filled(9, -1));
    final ov = _startOv[numId];
    int startOf(int i) => ov?[i] ?? levels?[i]?.start ?? 1;
    c[ilvl] = c[ilvl] < 0 ? startOf(ilvl) : c[ilvl] + 1;
    for (var i = ilvl + 1; i < 9; i++) {
      c[i] = -1;
    }
    final st = base.merge(mark).merge(lv.r);

    if (lv.fmt == 'bullet') {
      var t = lv.text;
      final f = (lv.r.font ?? '').toLowerCase();
      final sym = f.contains('wingdings') || f.contains('symbol');
      if (t.isEmpty || t.codeUnitAt(0) >= 0xF000 || t == 'o' || sym) {
        t = const ['•', '◦', '▪'][ilvl % 3];
      }
      return DocxListMarker(t, st, true);
    }
    if (lv.fmt == 'none') return DocxListMarker('', st, false);
    var t = lv.text;
    for (var i = 0; i < 9; i++) {
      final token = '%${i + 1}';
      if (!t.contains(token)) continue;
      final v = c[i] < 0 ? startOf(i) : c[i];
      t = t.replaceAll(token, _fmtNum(v, levels?[i]?.fmt ?? 'decimal'));
    }
    return DocxListMarker(t, st, false);
  }

  static String _fmtNum(int v, String f) {
    switch (f) {
      case 'lowerLetter':
        return _letters(v, 97);
      case 'upperLetter':
        return _letters(v, 65);
      case 'lowerRoman':
        return _roman(v).toLowerCase();
      case 'upperRoman':
        return _roman(v);
      case 'decimalZero':
        return v.toString().padLeft(2, '0');
      default:
        return v.toString();
    }
  }

  static String _letters(int n, int base) {
    var s = '';
    while (n > 0) {
      n--;
      s = String.fromCharCode(base + n % 26) + s;
      n ~/= 26;
    }
    return s;
  }

  static String _roman(int n) {
    const v = [1000, 900, 500, 400, 100, 90, 50, 40, 10, 9, 5, 4, 1];
    const s = [
      'M',
      'CM',
      'D',
      'CD',
      'C',
      'XC',
      'L',
      'XL',
      'X',
      'IX',
      'V',
      'IV',
      'I',
    ];
    var r = '';
    for (var i = 0; i < v.length; i++) {
      while (n >= v[i]) {
        r += s[i];
        n -= v[i];
      }
    }
    return r;
  }

  // -------------------------------------------------------------- blocks

  List<DocxBlock> _parseBlocks(XmlElement container) {
    final out = <DocxBlock>[];
    for (final el in container.childElements) {
      switch (el.name.local) {
        case 'p':
          out.addAll(_parseParagraph(el));
        case 'tbl':
          final t = _parseTable(el);
          if (t != null) out.add(t);
        case 'sdt':
          final content = el.c('sdtContent');
          if (content != null) out.addAll(_parseBlocks(content));
        case 'sdtContent' || 'smartTag' || 'customXml' || 'ins' || 'moveTo':
          out.addAll(_parseBlocks(el));
        case 'AlternateContent':
          final ch = el.c('Choice') ?? el.c('Fallback');
          if (ch != null) out.addAll(_parseBlocks(ch));
        default:
          break; // sectPr, del, bookmarks, ...
      }
    }
    return out;
  }

  // ----------------------------------------------------------- paragraph

  List<DocxBlock> _parseParagraph(XmlElement el) {
    final savedPending = _pending;
    final savedBreak = _sawBreak;
    _pending = [];
    _sawBreak = false;

    final direct = _parsePPr(el.c('pPr'));
    final rs = _resolve(direct.styleId ?? _defPara);
    var eff = _ddP.merge(_tableP).merge(rs.p);
    final base = _ddR.merge(_tableR).merge(rs.r);

    final numId = direct.numId ?? rs.p.numId;
    final ilvl = direct.ilvl ?? rs.p.ilvl ?? 0;
    DocxListMarker? marker;
    if (numId != null && numId != 0) {
      final lv = _levelFor(numId, ilvl);
      if (lv != null) eff = eff.merge(lv.p);
      marker = _marker(numId, ilvl, base, direct.markStyle);
    }
    eff = eff.merge(direct);

    final runs = <DocxRun>[];
    _collect(el, base, null, runs);

    final pending = _pending;
    final sawBreak = _sawBreak;
    _pending = savedPending;
    _sawBreak = savedBreak;

    final out = <DocxBlock>[];
    if (eff.pageBreakBefore == true) out.add(const DocxDivider());
    if (!(runs.isEmpty && sawBreak && marker == null)) {
      out.add(
        DocxParagraph(
          runs: runs,
          alignment: eff.align ?? DocxAlignment.left,
          indentLeft: eff.left ?? 0,
          indentRight: eff.right ?? 0,
          firstLine: eff.first ?? 0,
          spaceBefore: eff.before ?? 0,
          spaceAfter: eff.after ?? 0,
          lineHeight: eff.lineMult,
          shading: eff.shading,
          borders: eff.borders,
          marker: marker,
          markSize: direct.markStyle.size ?? base.size ?? 11,
          headingLevel: rs.heading,
          styleId: direct.styleId ?? _defPara,
          contextualSpacing: eff.contextual ?? false,
          rtl: eff.bidi ?? false,
        ),
      );
    }
    if (sawBreak) out.add(const DocxDivider());
    out.addAll(pending);
    return out;
  }

  // ---------------------------------------------------------------- runs

  bool get _fieldHidden {
    for (final f in _fields) {
      if (!f.inResult || _pageLike.contains(f.type)) return true;
    }
    return false;
  }

  String? get _fieldLink {
    for (final f in _fields.reversed) {
      if (f.inResult && f.type == 'HYPERLINK') return f.url;
    }
    return null;
  }

  void _fldChar(String? t) {
    switch (t) {
      case 'begin':
        _fields.add(_Field());
      case 'separate':
        if (_fields.isNotEmpty) _fields.last.inResult = true;
      case 'end':
        if (_fields.isNotEmpty) _fields.removeLast();
    }
  }

  void _collect(
    XmlElement parent,
    DocxTextStyle base,
    String? link,
    List<DocxRun> out,
  ) {
    for (final e in parent.childElements) {
      switch (e.name.local) {
        case 'r':
          _parseRun(e, base, link, out);
        case 'hyperlink':
          final rid = e.a('id');
          _collect(e, base, (rid != null ? _rels[rid] : null) ?? link, out);
        case 'ins' ||
            'moveTo' ||
            'smartTag' ||
            'sdtContent' ||
            'customXml' ||
            'dir' ||
            'bdo':
          _collect(e, base, link, out);
        case 'sdt':
          final c = e.c('sdtContent');
          if (c != null) _collect(c, base, link, out);
        case 'fldSimple':
          final instr = (e.a('instr') ?? '').trim().toUpperCase();
          final type = instr.isEmpty ? '' : instr.split(RegExp(r'\s+')).first;
          if (!_pageLike.contains(type)) _collect(e, base, link, out);
        default:
          break; // del, moveFrom, bookmarks, proofErr ... are not visible text
      }
    }
  }

  void _parseRun(
    XmlElement r,
    DocxTextStyle base,
    String? link,
    List<DocxRun> out,
  ) {
    final lk = link ?? _fieldLink;
    final rPr = r.c('rPr');
    var style = base;
    if (lk != null) style = style.merge(_linkStyle);
    final rStyle = rPr?.c('rStyle')?.a('val');
    if (rStyle != null) style = style.merge(_resolve(rStyle).r);
    style = style.merge(_parseRPr(rPr));

    final buf = StringBuffer();
    void flush() {
      if (buf.isEmpty) return;
      var t = buf.toString();
      buf.clear();
      if (style.caps == true) t = t.toUpperCase();
      out.add(
        DocxRun(
          t,
          style: _hasComplex(t) ? style.forComplex() : style,
          link: lk,
        ),
      );
    }

    for (final c in r.childElements) {
      final n = c.name.local;
      if (n == 'fldChar') {
        flush();
        _fldChar(c.a('fldCharType'));
        continue;
      }
      if (n == 'instrText') {
        if (_fields.isNotEmpty) _fields.last.instr += c.innerText;
        continue;
      }
      if (style.hidden == true || _fieldHidden) continue;
      switch (n) {
        case 't':
          buf.write(c.innerText);
        case 'tab':
          buf.write('\u2003\u2003');
        case 'br' || 'cr':
          if (n == 'br' && c.a('type') == 'page') {
            _sawBreak = true;
          } else {
            buf.write('\n');
          }
        case 'noBreakHyphen':
          buf.write('\u2011');
        case 'drawing' || 'pict' || 'object':
          flush();
          _parseGraphic(c, out);
        case 'AlternateContent':
          flush();
          final ch = c.c('Choice') ?? c.c('Fallback');
          if (ch != null) {
            for (final g in ch.childElements) {
              final gn = g.name.local;
              if (gn == 'drawing' || gn == 'pict') _parseGraphic(g, out);
            }
          }
        case 'footnoteReference':
          flush();
          final id = int.tryParse(c.a('id') ?? '');
          if (id != null && _fnEls.containsKey(id)) {
            _fnRefs.add(id);
            out.add(
              DocxRun(
                '${_fnRefs.length}',
                style: style.merge(const DocxTextStyle(vertAlign: 1)),
              ),
            );
          }
        default:
          break;
      }
    }
    flush();
  }

  // -------------------------------------------------------------- images

  void _parseGraphic(XmlElement g, List<DocxRun> out) {
    // Text boxes: their paragraphs become blocks after the current paragraph.
    for (final tb
        in g.descendantElements
            .where((e) => e.name.local == 'txbxContent')
            .toList()) {
      _pending.addAll(_parseBlocks(tb));
    }
    final anchor = g.d('anchor');
    if (anchor != null && anchor.a('behindDoc') == '1') {
      return; // watermark/background art
    }

    double? w, h;
    String? rid = g.d('blip')?.a('embed');
    final ext = g.d('extent');
    if (ext != null) {
      final cx = double.tryParse(ext.a('cx') ?? '');
      final cy = double.tryParse(ext.a('cy') ?? '');
      if (cx != null && cx > 0) w = cx / 12700; // EMU -> pt
      if (cy != null && cy > 0) h = cy / 12700;
    }
    if (rid == null) {
      // Legacy VML image.
      rid = g.d('imagedata')?.a('id');
      final style = g.d('shape')?.a('style');
      if (style != null) {
        w ??= _cssPt(style, 'width');
        h ??= _cssPt(style, 'height');
      }
    }
    if (rid == null) return;
    final target = _rels[rid];
    if (target == null) return;
    final data = _imageBytes(target);
    if (data == null) return;
    out.add(DocxRun('', image: DocxImageData(data, w, h)));
  }

  double? _cssPt(String style, String prop) {
    final m = RegExp(
      '$prop\\s*:\\s*([0-9.]+)\\s*(pt|in|px|cm|mm)?',
    ).firstMatch(style);
    if (m == null) return null;
    final v = double.tryParse(m.group(1)!);
    if (v == null) return null;
    return switch (m.group(2)) {
      'in' => v * 72,
      'px' => v * 0.75,
      'cm' => v * 28.35,
      'mm' => v * 2.835,
      _ => v,
    };
  }

  Uint8List? _imageBytes(String target) {
    final path = target.startsWith('/')
        ? pth.posix.normalize(target.substring(1))
        : pth.posix.normalize('word/$target');
    return _imgCache.putIfAbsent(path, () {
      final b = _zip.findFile(path)?.readBytes();
      if (b != null) _imageCount++;
      return b;
    });
  }

  // -------------------------------------------------------------- tables

  static int _span(XmlElement tc) =>
      int.tryParse(tc.c('tcPr')?.c('gridSpan')?.a('val') ?? '') ?? 1;

  DocxTable? _parseTable(XmlElement tbl) {
    final trs = tbl.cs('tr').toList();
    if (trs.isEmpty) return null;

    final tblPr = tbl.c('tblPr');
    final ts = _tableStyle(tblPr?.c('tblStyle')?.a('val') ?? _defTable);
    final tb = Map<String, DocxBorder?>.from(ts.borders)
      ..addAll(_parseTblBorders(tblPr?.c('tblBorders')));

    // tblLook: which conditional table-style parts apply.
    final lookEl = tblPr?.c('tblLook');
    var mask = 0x04A0;
    if (lookEl != null) {
      mask = int.tryParse(lookEl.a('val') ?? '', radix: 16) ?? mask;
    }
    bool flag(String name, int bit) {
      final v = lookEl?.a(name);
      return v != null ? (v == '1' || v == 'true') : (mask & bit) != 0;
    }

    final firstRow = flag('firstRow', 0x20);
    final lastRow = flag('lastRow', 0x40);
    final firstCol = flag('firstColumn', 0x80);
    final lastCol = flag('lastColumn', 0x100);
    final noHBand = flag('noHBand', 0x200);

    final grid = [
      for (final g in tbl.c('tblGrid')?.cs('gridCol') ?? const <XmlElement>[])
        (double.tryParse(g.a('w') ?? '') ?? 0) / 20,
    ];
    var gridCount = grid.length;
    if (gridCount == 0) {
      for (final tr in trs) {
        var n = 0;
        for (final tc in tr.cs('tc')) {
          n += _span(tc);
        }
        gridCount = math.max(gridCount, n);
      }
    }
    if (gridCount == 0) return null;

    final savedR = _tableR;
    final savedP = _tableP;
    _tableP = ts.p;

    final rows = <DocxRow>[];
    for (var ri = 0; ri < trs.length; ri++) {
      final tr = trs[ri];
      final tcs = tr.cs('tc').toList();
      final cells = <DocxCell>[];
      var col = 0;
      for (var ci = 0; ci < tcs.length; ci++) {
        final tc = tcs[ci];
        final tcPr = tc.c('tcPr');
        final span = _span(tc);
        final vm = tcPr?.c('vMerge');
        final vCont = vm != null && (vm.a('val') ?? 'continue') != 'restart';

        final isFirstRow = firstRow && ri == 0;
        final isLastRow = lastRow && ri == trs.length - 1;
        final isFirstCol = firstCol && ci == 0;
        final isLastCol = lastCol && ci == tcs.length - 1;
        final band = (noHBand || isFirstRow || isLastRow)
            ? null
            : ((ri - (firstRow ? 1 : 0)).isEven ? 'band1Horz' : 'band2Horz');
        var cr = ts.r;
        int? shade;
        for (final k in [
          'wholeTable',
          ?band,
          if (isFirstCol) 'firstCol',
          if (isLastCol) 'lastCol',
          if (isLastRow) 'lastRow',
          if (isFirstRow) 'firstRow',
        ]) {
          final cnd = ts.cond[k];
          if (cnd == null) continue;
          cr = cr.merge(cnd.r);
          shade = cnd.shade ?? shade;
        }

        DocxBorder? bt = ri == 0 ? tb['top'] : null;
        DocxBorder? bl = col == 0 ? tb['left'] : null;
        DocxBorder? bb = ri == trs.length - 1 ? tb['bottom'] : tb['insideH'];
        DocxBorder? br = (col + span >= gridCount)
            ? tb['right']
            : tb['insideV'];
        final tcb = _parseTblBorders(tcPr?.c('tcBorders'));
        if (tcb.containsKey('top')) bt = tcb['top'];
        if (tcb.containsKey('left')) bl = tcb['left'];
        if (tcb.containsKey('bottom')) bb = tcb['bottom'];
        if (tcb.containsKey('right')) br = tcb['right'];

        _tableR = cr;
        final blocks = vCont ? <DocxBlock>[] : _parseBlocks(tc);
        _tableR = savedR;

        cells.add(
          DocxCell(
            blocks: blocks,
            colStart: col,
            span: span,
            vMergeContinue: vCont,
            vAlign: tcPr?.c('vAlign')?.a('val'),
            shading: _hex(tcPr?.c('shd')?.a('fill')) ?? shade,
            borders: DocxBorders(top: bt, left: bl, bottom: bb, right: br),
          ),
        );
        col += span;
      }
      if (cells.isNotEmpty) {
        rows.add(DocxRow(cells, tr.c('trPr')?.c('tblHeader') != null));
      }
    }
    _tableR = savedR;
    _tableP = savedP;
    if (rows.isEmpty) return null;

    // Vertically merged cells: hide the border/shade seam between merged parts.
    for (var ri = 1; ri < rows.length; ri++) {
      for (final c in rows[ri].cells) {
        if (!c.vMergeContinue) continue;
        for (final up in rows[ri - 1].cells) {
          if (up.colStart == c.colStart) {
            up.borders = DocxBorders(
              top: up.borders.top,
              left: up.borders.left,
              right: up.borders.right,
            );
            c.shading ??= up.shading;
            break;
          }
        }
      }
    }

    final widths = grid.isNotEmpty ? grid : List<double>.filled(gridCount, 72);
    return DocxTable(rows, widths);
  }
}

// ===========================================================================
// Flutter viewer
// ===========================================================================

/// Loads a .docx from [path] and shows it.
class DocxFileView extends StatefulWidget {
  final String path;
  final void Function(String url)? onOpenLink;
  final double fontScale;
  final Color backgroundColor;
  final Color textColor;

  /// Inner padding of the document content area (forwarded to [DocxView]).
  final EdgeInsets padding;

  /// Maximum width of the content column (forwarded to [DocxView]).
  final double maxContentWidth;
  const DocxFileView({
    super.key,
    required this.path,
    this.onOpenLink,
    this.fontScale = 1.2,
    this.backgroundColor = Colors.white,
    this.textColor = Colors.black,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    this.maxContentWidth = 820,
  });

  @override
  State<DocxFileView> createState() => _DocxFileViewState();
}

class _DocxFileViewState extends State<DocxFileView> {
  late Future<DocxDocument> _future = DocxReader.parse(widget.path);

  @override
  void didUpdateWidget(covariant DocxFileView old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path) _future = DocxReader.parse(widget.path);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<DocxDocument>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snap.hasError) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                'Could not open document.\n${snap.error}',
                textAlign: TextAlign.center,
              ),
            ),
          );
        }
        return DocxView(
          document: snap.data!,
          onOpenLink: widget.onOpenLink,
          fontScale: widget.fontScale,
          backgroundColor: widget.backgroundColor,
          textColor: widget.textColor,
          padding: widget.padding,
          maxContentWidth: widget.maxContentWidth,
        );
      },
    );
  }
}

/// Renders a parsed [DocxDocument].
class DocxView extends StatefulWidget {
  final DocxDocument document;
  final void Function(String url)? onOpenLink;

  /// Points -> logical pixels. 11pt body text at 1.2 ≈ 13px.
  final double fontScale;
  final Color backgroundColor;

  /// Used for text whose color is "auto" in the document.
  final Color textColor;
  final EdgeInsets padding;

  /// Widest the text column gets on tablets/desktop.
  final double maxContentWidth;

  /// Use the fonts named in the document (only helps if you bundle them).
  final bool useDocumentFonts;

  const DocxView({
    super.key,
    required this.document,
    this.onOpenLink,
    this.fontScale = 1.2,
    this.backgroundColor = Colors.white,
    this.textColor = Colors.black,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    this.maxContentWidth = 820,
    this.useDocumentFonts = false,
  });

  @override
  State<DocxView> createState() => _DocxViewState();
}

class _DocxViewState extends State<DocxView> {
  final List<TapGestureRecognizer> _recognizers = [];

  void _disposeRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: widget.backgroundColor,
      child: LayoutBuilder(
        builder: (context, c) {
          _disposeRecognizers();
          final avail =
              (c.maxWidth.isFinite ? c.maxWidth : 600.0) -
              widget.padding.horizontal;
          final maxW = math.min(avail, widget.maxContentWidth);
          final r = _Renderer(
            scale: widget.fontScale,
            textColor: widget.textColor,
            recognizers: _recognizers,
            onOpenLink: widget.onOpenLink,
            useFonts: widget.useDocumentFonts,
          );
          final blocks = widget.document.blocks;
          final notes = widget.document.footnotes;
          final count = blocks.length + (notes.isEmpty ? 0 : 1);
          return ListView.builder(
            padding: widget.padding,
            itemCount: count,
            itemBuilder: (context, i) {
              final w = i < blocks.length
                  ? r.blockAt(blocks, i, maxW)
                  : r.footnotes(notes, maxW);
              return Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxW),
                  child: w,
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _Renderer {
  _Renderer({
    required this.scale,
    required this.textColor,
    required this.recognizers,
    this.onOpenLink,
    this.useFonts = false,
  });
  final double scale;
  final Color textColor;
  final List<TapGestureRecognizer> recognizers;
  final void Function(String)? onOpenLink;
  final bool useFonts;

  List<Widget> blocks(List<DocxBlock> bs, double maxW) => [
    for (var i = 0; i < bs.length; i++) blockAt(bs, i, maxW),
  ];

  Widget blockAt(List<DocxBlock> bs, int i, double maxW) {
    final prev = i > 0 ? bs[i - 1] : null;
    final next = i + 1 < bs.length ? bs[i + 1] : null;
    return switch (bs[i]) {
      DocxParagraph p => _paragraph(p, prev, next, maxW),
      DocxTable t => _table(t, maxW),
      DocxDivider() => Padding(
        padding: EdgeInsets.symmetric(vertical: 10 * scale),
        child: Divider(
          height: 1,
          thickness: 1,
          color: Colors.grey.withValues(alpha: 0.45),
        ),
      ),
    };
  }

  Widget footnotes(List<DocxFootnote> notes, double maxW) {
    final s = scale * 0.85;
    return Padding(
      padding: EdgeInsets.only(top: 16 * scale),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: maxW / 3, child: const Divider(height: 1)),
          SizedBox(height: 6 * scale),
          for (final n in notes)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 22 * s,
                  child: Text(
                    '${n.number}',
                    style: TextStyle(fontSize: 10 * s, color: textColor),
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: blocks(n.blocks, maxW - 22 * s),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------ paragraph

  TextStyle _ts(DocxTextStyle st, DocxParagraph p) {
    final deco = <TextDecoration>[
      if (st.underline == true) TextDecoration.underline,
      if (st.strike == true) TextDecoration.lineThrough,
    ];
    String? family;
    final f = st.font?.toLowerCase();
    if (f != null) {
      if (f.contains('courier') ||
          f.contains('consolas') ||
          f.contains('mono')) {
        family = 'monospace';
      } else if (useFonts) {
        family = st.font;
      }
    }
    return TextStyle(
      fontSize: (st.size ?? 11) * scale,
      color: st.color != null ? Color(st.color!) : textColor,
      fontWeight: st.bold == true ? FontWeight.w700 : FontWeight.w400,
      fontStyle: st.italic == true ? FontStyle.italic : FontStyle.normal,
      decoration: deco.isEmpty
          ? TextDecoration.none
          : TextDecoration.combine(deco),
      backgroundColor: st.highlight != null ? Color(st.highlight!) : null,
      fontFamily: family,
      height: p.lineHeight == null ? null : p.lineHeight! * 1.17,
    );
  }

  Widget _image(DocxImageData d, double maxW) {
    double? w = d.widthPt == null ? null : d.widthPt! * scale;
    double? h = d.heightPt == null ? null : d.heightPt! * scale;
    if (w != null && w > maxW) {
      if (h != null) h = h * maxW / w;
      w = maxW;
    }
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: math.max(maxW, 1)),
      child: Image.memory(
        d.bytes,
        width: w,
        height: h,
        fit: BoxFit.contain,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => SizedBox(
          width: w ?? 48,
          height: math.min(h ?? 48, 160),
          child: const Icon(
            Icons.image_not_supported_outlined,
            color: Colors.grey,
          ),
        ),
      ),
    );
  }

  InlineSpan _run(DocxRun r, DocxParagraph p, double maxW) {
    if (r.image != null) {
      return WidgetSpan(
        alignment: PlaceholderAlignment.bottom,
        child: _image(r.image!, maxW),
      );
    }
    final ts = _ts(r.style, p);
    final va = r.style.vertAlign ?? 0;
    if (va != 0) {
      final size = (r.style.size ?? 11) * scale;
      return WidgetSpan(
        alignment: PlaceholderAlignment.baseline,
        baseline: TextBaseline.alphabetic,
        child: Transform.translate(
          offset: Offset(0, va > 0 ? -size * 0.35 : size * 0.15),
          child: Text(r.text, style: ts.copyWith(fontSize: size * 0.65)),
        ),
      );
    }
    TapGestureRecognizer? rec;
    final url = r.link;
    if (url != null && onOpenLink != null) {
      rec = TapGestureRecognizer()..onTap = () => onOpenLink!(url);
      recognizers.add(rec);
    }
    return TextSpan(text: r.text, style: ts, recognizer: rec);
  }

  Widget _paragraph(
    DocxParagraph p,
    DocxBlock? prev,
    DocxBlock? next,
    double maxW,
  ) {
    final s = scale;
    final samePrev =
        p.contextualSpacing &&
        prev is DocxParagraph &&
        prev.styleId == p.styleId;
    final sameNext =
        p.contextualSpacing &&
        next is DocxParagraph &&
        next.styleId == p.styleId;
    final top = samePrev ? 0.0 : p.spaceBefore * s;
    final bottom = sameNext ? 0.0 : p.spaceAfter * s;

    if (p.runs.isEmpty && p.marker == null) {
      return SizedBox(height: top + bottom + p.markSize * s * 1.25);
    }

    double ind(double v) => (v * s).clamp(0.0, maxW * 0.5).toDouble();
    final left = ind(p.indentLeft);
    final right = ind(p.indentRight);
    final innerMax = math.max(maxW - left - right, 40.0);

    final spans = <InlineSpan>[];
    if (p.marker == null && p.firstLine > 0) {
      spans.add(WidgetSpan(child: SizedBox(width: ind(p.firstLine))));
    }
    for (final r in p.runs) {
      spans.add(_run(r, p, innerMax));
    }

    final align = switch (p.alignment) {
      DocxAlignment.left => TextAlign.start,
      DocxAlignment.center => TextAlign.center,
      DocxAlignment.right => TextAlign.end,
      DocxAlignment.both => TextAlign.justify,
    };
    final text = Text.rich(
      TextSpan(
        children: spans,
        style: TextStyle(fontSize: 11 * s, color: textColor),
      ),
      textAlign: align,
    );

    Widget body;
    final m = p.marker;
    if (m != null) {
      final markerStart = math.max(
        0.0,
        p.indentLeft + math.min(p.firstLine, 0.0),
      );
      final markerW = math.max(p.indentLeft - markerStart, 18.0);
      body = Padding(
        padding: EdgeInsetsDirectional.only(
          start: ind(markerStart),
          end: right,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: markerW * s,
              child: Text(
                m.text,
                softWrap: false,
                overflow: TextOverflow.visible,
                style: _ts(m.style, p),
              ),
            ),
            Expanded(child: text),
          ],
        ),
      );
    } else {
      body = Padding(
        padding: EdgeInsetsDirectional.only(start: left, end: right),
        child: SizedBox(width: double.infinity, child: text),
      );
    }

    final b = p.borders;
    if (p.shading != null || b != null) {
      BorderSide side(DocxBorder? d) => d == null
          ? BorderSide.none
          : BorderSide(color: Color(d.color), width: math.max(0.6, d.width));
      body = Container(
        margin: EdgeInsetsDirectional.only(start: left, end: right),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        decoration: BoxDecoration(
          color: p.shading != null ? Color(p.shading!) : null,
          border: b == null
              ? null
              : Border(
                  top: side(b.top),
                  bottom: side(b.bottom),
                  left: side(b.left),
                  right: side(b.right),
                ),
        ),
        child: m != null ? body : SizedBox(width: double.infinity, child: text),
      );
    }

    return Directionality(
      textDirection: p.rtl ? TextDirection.rtl : TextDirection.ltr,
      child: Padding(
        padding: EdgeInsets.only(top: top, bottom: bottom),
        child: body,
      ),
    );
  }

  // ---------------------------------------------------------------- table

  Widget _table(DocxTable t, double maxW) {
    final s = scale;
    final cols = t.colWidths.length;
    final naturalPt = t.colWidths.fold<double>(0, (a, b) => a + b);
    final natural = naturalPt * s;
    var w = natural > 0 ? math.min(natural, maxW) : maxW;
    var scroll = false;
    if (cols * 64.0 > maxW) {
      w = cols * 64.0; // too many columns for the screen: scroll sideways
      scroll = true;
    }
    final colPx = [
      for (final c in t.colWidths)
        natural > 0 ? c * s * (w / natural) : w / cols,
    ];

    final rows = <Widget>[];
    for (final row in t.rows) {
      final cells = <Widget>[];
      for (final c in row.cells) {
        var cw = 0.0;
        for (
          var i = c.colStart;
          i < c.colStart + c.span && i < colPx.length;
          i++
        ) {
          cw += colPx[i];
        }
        if (cw <= 0) cw = w / cols;
        cells.add(SizedBox(width: cw, child: _cell(c, cw)));
      }
      rows.add(
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: cells,
          ),
        ),
      );
    }

    Widget table = SizedBox(
      width: w,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: rows,
      ),
    );
    if (scroll) {
      table = SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: table,
      );
    }
    return Padding(
      padding: EdgeInsets.symmetric(vertical: 4 * s),
      child: table,
    );
  }

  Widget _cell(DocxCell c, double cw) {
    final s = scale;
    BorderSide side(DocxBorder? d) => d == null
        ? BorderSide.none
        : BorderSide(color: Color(d.color), width: math.max(0.6, d.width));
    final b = c.borders;
    Widget content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: blocks(c.blocks, math.max(cw - 10 * s, 30)),
    );
    if (c.vAlign == 'center') {
      content = Align(alignment: Alignment.centerLeft, child: content);
    } else if (c.vAlign == 'bottom') {
      content = Align(alignment: Alignment.bottomLeft, child: content);
    }
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 5 * s, vertical: 2 * s),
      decoration: BoxDecoration(
        color: c.shading != null ? Color(c.shading!) : null,
        border: Border(
          top: side(b.top),
          bottom: side(b.bottom),
          left: side(b.left),
          right: side(b.right),
        ),
      ),
      child: content,
    );
  }
}
