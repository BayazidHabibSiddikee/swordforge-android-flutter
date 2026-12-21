import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

class PptxSlideData {
  final int index; // 1-based
  final String title;
  final List<String> bodyLines;
  final String? bgColor; // hex like "1F2937" or null
  final List<PptxSlideImage> images;

  const PptxSlideData({
    required this.index,
    required this.title,
    required this.bodyLines,
    this.bgColor,
    this.images = const [],
  });
}

class PptxSlideImage {
  final String base64Data;
  final String mimeType;
  const PptxSlideImage({required this.base64Data, required this.mimeType});
}

class PptxParser {
  static List<PptxSlideData> parse(String filePath) {
    try {
      final bytes = File(filePath).readAsBytesSync();
      final archive = ZipDecoder().decodeBytes(bytes);

      // Build a map of relationship targets for each slide
      final imageMap = <String, PptxSlideImage>{};
      for (final f in archive.files) {
        if (!f.isFile) continue;
        final name = f.name.toLowerCase();
        if (name.startsWith('ppt/media/')) {
          final ext = p.extension(name);
          String mime = 'image/png';
          if (ext == '.jpg' || ext == '.jpeg') mime = 'image/jpeg';
          if (ext == '.gif') mime = 'image/gif';
          if (ext == '.webp') mime = 'image/webp';
          final data = f.readBytes();
          if (data != null) {
            imageMap[f.name] = PptxSlideImage(
              base64Data: base64Encode(data),
              mimeType: mime,
            );
          }
        }
      }

      // Collect slide files sorted numerically
      final slideFiles =
          archive.files
              .where(
                (f) =>
                    f.isFile &&
                    f.name.startsWith('ppt/slides/slide') &&
                    f.name.endsWith('.xml') &&
                    !f.name.contains('_rels'),
              )
              .toList()
            ..sort((a, b) {
              final na = _slideNum(a.name);
              final nb = _slideNum(b.name);
              return na.compareTo(nb);
            });

      final slides = <PptxSlideData>[];
      for (final sf in slideFiles) {
        final rawBytes = sf.readBytes();
        if (rawBytes == null) continue;
        final xmlStr = utf8.decode(rawBytes, allowMalformed: true);

        // Parse slide rels for image embedding
        final relsPath = 'ppt/slides/_rels/${p.basename(sf.name)}.rels';
        final relsFile = archive.findFile(relsPath);
        final imageRefs = <String, String>{}; // rId → media path
        if (relsFile != null) {
          final relsBytes = relsFile.readBytes();
          if (relsBytes != null) {
            try {
              final relsXml = XmlDocument.parse(
                utf8.decode(relsBytes, allowMalformed: true),
              );
              for (final rel in relsXml.findAllElements('Relationship')) {
                final type = rel.getAttribute('Type') ?? '';
                if (type.contains('image')) {
                  final rId = rel.getAttribute('Id') ?? '';
                  final target = rel.getAttribute('Target') ?? '';
                  // Resolve relative path
                  final mediaPath = target.startsWith('../')
                      ? 'ppt/${target.substring(3)}'
                      : 'ppt/slides/$target';
                  imageRefs[rId] = mediaPath;
                }
              }
            } catch (_) {}
          }
        }

        // Parse slide XML
        XmlDocument doc;
        try {
          doc = XmlDocument.parse(xmlStr);
        } catch (_) {
          continue;
        }

        // Extract background color (spTree > bg > bgPr > solidFill > srgbClr)
        String? bgColor;
        try {
          final bgNodes = doc.findAllElements('p:bg');
          if (bgNodes.isNotEmpty) {
            final clr = bgNodes.first.findAllElements('a:srgbClr').firstOrNull;
            bgColor = clr?.getAttribute('val');
          }
        } catch (_) {}

        // Extract title (from ph type="title" or ph type="ctrTitle")
        String title = '';
        try {
          for (final sp in doc.findAllElements('p:sp')) {
            final ph = sp.findAllElements('p:ph').firstOrNull;
            final phType = ph?.getAttribute('type') ?? '';
            if (phType == 'title' || phType == 'ctrTitle') {
              title = _extractText(sp);
              break;
            }
          }
        } catch (_) {}

        // Extract body text (all other text frames, skip title shape)
        final bodyLines = <String>[];
        try {
          for (final sp in doc.findAllElements('p:sp')) {
            final ph = sp.findAllElements('p:ph').firstOrNull;
            final phType = ph?.getAttribute('type') ?? '';
            if (phType == 'title' || phType == 'ctrTitle') continue;
            final text = _extractText(sp);
            if (text.isNotEmpty) {
              for (final line in text.split('\n')) {
                if (line.trim().isNotEmpty) bodyLines.add(line.trim());
              }
            }
          }
        } catch (_) {}

        // Extract images from this slide
        final slideImages = <PptxSlideImage>[];
        try {
          for (final pic in doc.findAllElements('p:pic')) {
            final blip = pic.findAllElements('a:blip').firstOrNull;
            final rId = blip?.getAttribute('r:embed') ?? '';
            final mediaPath = imageRefs[rId];
            if (mediaPath != null) {
              final img = imageMap[mediaPath.toLowerCase()];
              if (img != null) {
                slideImages.add(img);
              }
            }
          }
        } catch (_) {}

        if (title.isEmpty && bodyLines.isEmpty && slideImages.isEmpty) {
          // Fallback: try to grab all text if structure is weird
          final allText = _extractText(doc.rootElement);
          if (allText.isNotEmpty) {
            for (final line in allText.split('\n')) {
              if (line.trim().isNotEmpty) bodyLines.add(line.trim());
            }
          }
        }

        final idx = _slideNum(sf.name);
        slides.add(
          PptxSlideData(
            index: idx,
            title: title.isNotEmpty ? title : 'Slide $idx',
            bodyLines: bodyLines,
            bgColor: bgColor,
            images: slideImages,
          ),
        );
      }

      return slides;
    } catch (e) {
      return [];
    }
  }

  static int _slideNum(String name) {
    final match = RegExp(r'slide(\d+)\.xml$').firstMatch(name);
    return match != null ? int.tryParse(match.group(1)!) ?? 0 : 0;
  }

  static String _extractText(XmlElement sp) {
    final buf = StringBuffer();
    for (final para in sp.findAllElements('a:p')) {
      final paraText = para.findAllElements('a:t').map((t) => t.innerText).join();
      if (paraText.isNotEmpty) {
        if (buf.isNotEmpty) buf.write('\n');
        buf.write(paraText);
      }
    }
    return buf.toString();
  }
}
