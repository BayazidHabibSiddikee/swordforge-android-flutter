// docx_writer.dart
//
// Writes a simplified DOCX file from a Quill Delta document.
//
// This writer targets the subset that the SwordForge DOCX editor supports:
//   • Paragraphs with inline formatting (bold, italic, underline, strike,
//     color, background, font size)
//   • Headings (h1–h6)
//   • Ordered and unordered lists
//   • Block quotes
//   • Code blocks (monospace, shaded)
//   • Explicit line breaks
//
// Complex layouts (tables, images, headers/footers, tracked changes) are
// outside scope — this is an editor for text documents, not a Word clone.
//
// Dependencies (already in pubspec): archive, xml, path

import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_quill/quill_delta.dart';
import 'package:xml/xml.dart';

class DocxWriter {
  // ── Public API ─────────────────────────────────────────────────────────────

  /// Writes [delta] to [outputPath] as a valid DOCX file.
  /// Returns the written file.
  static Future<File> writeDelta(Delta delta, String outputPath) async {
    final bytes = _buildDocx(delta);
    final file = File(outputPath);
    await file.writeAsBytes(bytes);
    return file;
  }

  // ── DOCX assembly ──────────────────────────────────────────────────────────

  static Uint8List _buildDocx(Delta delta) {
    final archive = Archive();

    void add(String name, String content) {
      final bytes = Uint8List.fromList(content.codeUnits);
      archive.addFile(ArchiveFile(name, bytes.length, bytes));
    }

    add('[Content_Types].xml', _contentTypes());
    add('_rels/.rels', _rootRels());
    add('word/_rels/document.xml.rels', _docRels());
    add('word/document.xml', _buildDocument(delta));
    add('word/styles.xml', _styles());
    add('word/settings.xml', _settings());
    add('docProps/core.xml', _coreProps());

    return Uint8List.fromList(ZipEncoder().encode(archive));
  }

  // ── Document body builder ──────────────────────────────────────────────────

  static String _buildDocument(Delta delta) {
    final builder = XmlBuilder();
    builder.processing('xml', 'version="1.0" encoding="UTF-8" standalone="yes"');
    builder.element(
      'w:document',
      namespaces: {
        'http://schemas.openxmlformats.org/wordprocessingml/2006/main': 'w',
        'http://schemas.openxmlformats.org/markup-compatibility/2006': 'mc',
        'http://schemas.microsoft.com/office/word/2010/wordml': 'w14',
        'http://schemas.openxmlformats.org/drawingml/2006/main': 'a',
      },
      nest: () {
        builder.element('w:body', nest: () {
          _buildParagraphs(builder, delta);
          // Required final sectPr
          builder.element('w:sectPr', nest: () {
            builder.element('w:pgSz', attributes: {
              'w:w': '12240',
              'w:h': '15840',
            });
            builder.element('w:pgMar', attributes: {
              'w:top': '1440',
              'w:right': '1440',
              'w:bottom': '1440',
              'w:left': '1440',
            });
          });
        });
      },
    );
    return builder.buildDocument().toXmlString(pretty: false);
  }

  static void _buildParagraphs(XmlBuilder b, Delta delta) {
    // Split delta ops into logical lines by '\n' characters.
    // Each '\n' op may carry block-level attributes (header, list, etc.)
    final lines = _splitToLines(delta);

    int listCounter = 0; // for ordered list numbering
    String? prevListType;

    for (final line in lines) {
      final blockAttrs = line.blockAttributes;
      final header = blockAttrs['header'] as int?;
      final list = blockAttrs['list'] as String?;
      final blockQuote = blockAttrs['blockquote'] == true;
      final codeBlock = blockAttrs['code-block'] == true;

      // Reset list counter when list type changes
      if (list == 'ordered' && prevListType == 'ordered') {
        listCounter++;
      } else if (list == 'ordered') {
        listCounter = 1;
      } else {
        listCounter = 0;
      }
      prevListType = list;

      b.element('w:p', nest: () {
        // Paragraph properties
        b.element('w:pPr', nest: () {
          if (header != null && header >= 1 && header <= 6) {
            b.element('w:pStyle', attributes: {'w:val': 'Heading$header'});
          } else if (list != null) {
            b.element('w:pStyle', attributes: {
              'w:val': list == 'ordered' ? 'ListNumber' : 'ListBullet',
            });
            b.element('w:numPr', nest: () {
              b.element('w:ilvl', attributes: {'w:val': '0'});
              b.element('w:numId', attributes: {
                'w:val': list == 'ordered' ? '2' : '1',
              });
            });
          } else if (blockQuote) {
            b.element('w:pStyle', attributes: {'w:val': 'BlockQuote'});
            b.element('w:ind', attributes: {'w:left': '720'});
          } else if (codeBlock) {
            b.element('w:pStyle', attributes: {'w:val': 'CodeBlock'});
          }

          final align = blockAttrs['align'] as String?;
          if (align != null) {
            final wAlign = {
              'center': 'center',
              'right': 'right',
              'justify': 'both',
            }[align];
            if (wAlign != null) {
              b.element('w:jc', attributes: {'w:val': wAlign});
            }
          }
        });

        // Inline runs
        for (final span in line.spans) {
          if (span.text == '\n') continue; // skip bare newlines
          _buildRun(b, span.text, span.attributes, codeBlock: codeBlock);
        }
      });
    }
  }

  static void _buildRun(
    XmlBuilder b,
    String text,
    Map<String, dynamic> attrs, {
    bool codeBlock = false,
  }) {
    final bold = attrs['bold'] == true;
    final italic = attrs['italic'] == true;
    final underline = attrs['underline'] == true;
    final strike = attrs['strike'] == true;
    final color = attrs['color'] as String?;
    final background = attrs['background'] as String?;
    final fontSize = attrs['size'] as String?;
    final link = attrs['link'] as String?;
    final code = attrs['code'] == true;

    // Split on literal \n within a run (soft line breaks → <w:br/>)
    final parts = text.split('\n');
    for (int i = 0; i < parts.length; i++) {
      final part = parts[i];
      b.element('w:r', nest: () {
        b.element('w:rPr', nest: () {
          if (bold || (code && codeBlock == false)) {
            b.element('w:b');
          }
          if (italic) b.element('w:i');
          if (underline || link != null) b.element('w:u', attributes: {'w:val': 'single'});
          if (strike) b.element('w:strike');
          if (code) {
            b.element('w:rFonts', attributes: {
              'w:ascii': 'Courier New',
              'w:hAnsi': 'Courier New',
            });
            b.element('w:shd', attributes: {
              'w:val': 'clear',
              'w:color': 'auto',
              'w:fill': 'E8E8E8',
            });
          }
          if (color != null) {
            final hex = color.replaceFirst('#', '');
            if (hex.length == 6) {
              b.element('w:color', attributes: {'w:val': hex.toUpperCase()});
            }
          }
          if (background != null) {
            final hex = background.replaceFirst('#', '');
            if (hex.length == 6) {
              b.element('w:shd', attributes: {
                'w:val': 'clear',
                'w:color': 'auto',
                'w:fill': hex.toUpperCase(),
              });
            }
          }
          if (fontSize != null) {
            // Quill sizes: 'small'=8pt, 'large'=18pt, 'huge'=24pt, or numeric
            final ptMap = {'small': 16, 'large': 36, 'huge': 48};
            final half = ptMap[fontSize] ??
                ((double.tryParse(fontSize) ?? 11) * 2).round();
            b.element('w:sz', attributes: {'w:val': '$half'});
            b.element('w:szCs', attributes: {'w:val': '$half'});
          }
        });
        if (part.isNotEmpty) {
          b.element('w:t', attributes: {'xml:space': 'preserve'}, nest: () {
            b.text(part);
          });
        }
        // Add soft line break between parts (not after the last)
        if (i < parts.length - 1) {
          b.element('w:br');
        }
      });
    }
  }

  // ── Delta → lines ──────────────────────────────────────────────────────────

  static List<_Line> _splitToLines(Delta delta) {
    final lines = <_Line>[];
    final currentSpans = <_Span>[];

    for (final op in delta.toList()) {
      if (op.isRetain) continue;
      if (op.isDelete) continue;

      final text = op.data is String ? op.data as String : '';
      final attrs = Map<String, dynamic>.from(op.attributes ?? {});

      if (text.contains('\n')) {
        final parts = text.split('\n');
        for (int i = 0; i < parts.length; i++) {
          if (parts[i].isNotEmpty) {
            currentSpans.add(_Span(parts[i], attrs));
          }
          if (i < parts.length - 1) {
            // The '\n' op's attributes are the block-level attributes.
            final blockAttrs = i == parts.length - 2 ? attrs : <String, dynamic>{};
            lines.add(_Line(List.from(currentSpans), blockAttrs));
            currentSpans.clear();
          }
        }
      } else {
        currentSpans.add(_Span(text, attrs));
      }
    }

    // Flush any remaining spans
    if (currentSpans.isNotEmpty) {
      lines.add(_Line(currentSpans, {}));
    }

    return lines;
  }

  // ── Boilerplate XML parts ──────────────────────────────────────────────────

  static String _contentTypes() => '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
  <Default Extension="xml" ContentType="application/xml"/>
  <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
  <Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>
  <Override PartName="/word/settings.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.settings+xml"/>
  <Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>
</Types>''';

  static String _rootRels() => '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
  <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>
</Relationships>''';

  static String _docRels() => '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>
  <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/settings" Target="settings.xml"/>
</Relationships>''';

  static String _styles() => '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:style w:type="paragraph" w:default="1" w:styleId="Normal">
    <w:name w:val="Normal"/>
    <w:rPr><w:sz w:val="22"/><w:szCs w:val="22"/></w:rPr>
  </w:style>
  <w:style w:type="paragraph" w:styleId="Heading1">
    <w:name w:val="heading 1"/>
    <w:basedOn w:val="Normal"/>
    <w:pPr><w:spacing w:before="240" w:after="60"/></w:pPr>
    <w:rPr><w:b/><w:sz w:val="48"/><w:szCs w:val="48"/></w:rPr>
  </w:style>
  <w:style w:type="paragraph" w:styleId="Heading2">
    <w:name w:val="heading 2"/>
    <w:basedOn w:val="Normal"/>
    <w:pPr><w:spacing w:before="200" w:after="60"/></w:pPr>
    <w:rPr><w:b/><w:sz w:val="36"/><w:szCs w:val="36"/></w:rPr>
  </w:style>
  <w:style w:type="paragraph" w:styleId="Heading3">
    <w:name w:val="heading 3"/>
    <w:basedOn w:val="Normal"/>
    <w:rPr><w:b/><w:sz w:val="28"/><w:szCs w:val="28"/></w:rPr>
  </w:style>
  <w:style w:type="paragraph" w:styleId="Heading4">
    <w:name w:val="heading 4"/>
    <w:basedOn w:val="Normal"/>
    <w:rPr><w:b/><w:sz w:val="24"/><w:szCs w:val="24"/></w:rPr>
  </w:style>
  <w:style w:type="paragraph" w:styleId="Heading5">
    <w:name w:val="heading 5"/>
    <w:basedOn w:val="Normal"/>
    <w:rPr><w:b/><w:sz w:val="22"/><w:szCs w:val="22"/></w:rPr>
  </w:style>
  <w:style w:type="paragraph" w:styleId="Heading6">
    <w:name w:val="heading 6"/>
    <w:basedOn w:val="Normal"/>
    <w:rPr><w:b/><w:i/><w:sz w:val="22"/><w:szCs w:val="22"/></w:rPr>
  </w:style>
  <w:style w:type="paragraph" w:styleId="ListBullet">
    <w:name w:val="List Bullet"/>
    <w:basedOn w:val="Normal"/>
  </w:style>
  <w:style w:type="paragraph" w:styleId="ListNumber">
    <w:name w:val="List Number"/>
    <w:basedOn w:val="Normal"/>
  </w:style>
  <w:style w:type="paragraph" w:styleId="BlockQuote">
    <w:name w:val="Block Quote"/>
    <w:basedOn w:val="Normal"/>
    <w:rPr><w:i/><w:color w:val="555555"/></w:rPr>
  </w:style>
  <w:style w:type="paragraph" w:styleId="CodeBlock">
    <w:name w:val="Code Block"/>
    <w:basedOn w:val="Normal"/>
    <w:pPr><w:shd w:val="clear" w:color="auto" w:fill="F0F0F0"/></w:pPr>
    <w:rPr>
      <w:rFonts w:ascii="Courier New" w:hAnsi="Courier New"/>
      <w:sz w:val="20"/><w:szCs w:val="20"/>
    </w:rPr>
  </w:style>
</w:styles>''';

  static String _settings() => '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:settings xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:defaultTabStop w:val="720"/>
</w:settings>''';

  static String _coreProps() {
    final now = DateTime.now().toUtc().toIso8601String();
    return '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties"
  xmlns:dc="http://purl.org/dc/elements/1.1/"
  xmlns:dcterms="http://purl.org/dc/terms/">
  <dc:creator>SwordForge</dc:creator>
  <cp:lastModifiedBy>SwordForge</cp:lastModifiedBy>
  <dcterms:created xsi:type="dcterms:W3CDTF" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">$now</dcterms:created>
  <dcterms:modified xsi:type="dcterms:W3CDTF" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">$now</dcterms:modified>
</cp:coreProperties>''';
  }
}

// ── Internal data models ───────────────────────────────────────────────────────

class _Span {
  final String text;
  final Map<String, dynamic> attributes;
  const _Span(this.text, this.attributes);
}

class _Line {
  final List<_Span> spans;
  final Map<String, dynamic> blockAttributes;
  const _Line(this.spans, this.blockAttributes);
}
