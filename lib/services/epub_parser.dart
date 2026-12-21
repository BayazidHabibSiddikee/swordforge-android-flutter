import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

class EpubChapter {
  final String title;
  final String html;

  EpubChapter({required this.title, required this.html});
}

class EpubParser {
  static Future<List<EpubChapter>> parse(String filePath) async {
    final file = File(filePath);
    final bytes = await file.readAsBytes();
    final archive = ZipDecoder().decodeBytes(bytes);

    final containerFile = archive.findFile('META-INF/container.xml');
    if (containerFile == null) throw Exception('No container.xml found');

    final containerXml = XmlDocument.parse(utf8.decode(containerFile.content));
    final rootfile = containerXml.findAllElements('rootfile').first;
    final opfPath = rootfile.getAttribute('full-path');
    if (opfPath == null) throw Exception('No OPF path in container');

    final opfFile = archive.findFile(opfPath);
    if (opfFile == null) throw Exception('OPF file not found: $opfPath');

    final opfDir = opfPath.contains('/')
        ? opfPath.substring(0, opfPath.lastIndexOf('/'))
        : '';

    final opfXml = XmlDocument.parse(utf8.decode(opfFile.content));

    final manifestNodes = opfXml.findAllElements('item');
    final manifestHrefs = <String, String>{};
    for (final node in manifestNodes) {
      final id = node.getAttribute('id');
      final href = node.getAttribute('href');
      if (id != null && href != null) {
        manifestHrefs[id] = opfDir.isEmpty ? href : '$opfDir/$href';
      }
    }

    final spineNodes = opfXml.findAllElements('itemref');
    final spineHrefs = <String>[];
    for (final node in spineNodes) {
      final idref = node.getAttribute('idref');
      if (idref != null && manifestHrefs.containsKey(idref)) {
        spineHrefs.add(manifestHrefs[idref]!);
      }
    }

    final manifestTitles = <String, String>{};
    final tocId = opfXml.findAllElements('spine').firstOrNull?.getAttribute('toc');
    if (tocId != null && manifestHrefs.containsKey(tocId)) {
      final ncxFile = archive.findFile(manifestHrefs[tocId]!);
      if (ncxFile != null) {
        try {
          final ncxXml = XmlDocument.parse(utf8.decode(ncxFile.content));
          for (final navPoint in ncxXml.findAllElements('navPoint')) {
            final text = navPoint.findAllElements('text').firstOrNull?.innerText;
            final src = navPoint.findAllElements('content').firstOrNull?.getAttribute('src');
            if (text != null && src != null) {
              final cleanSrc = src.split('#').first;
              manifestTitles[cleanSrc] = text.trim();
            }
          }
        } catch (_) {}
      }
    }

    final contentFiles = <String, List<int>>{};
    for (final f in archive.files) {
      if (f.isFile) {
        contentFiles[f.name] = f.content as List<int>;
      }
    }

    final chapters = <EpubChapter>[];
    for (final href in spineHrefs) {
      if (!contentFiles.containsKey(href)) continue;
      final raw = utf8.decode(contentFiles[href]!, allowMalformed: true);
      final hrefBasename = href.split('/').last;
      final title = manifestTitles[hrefBasename] ?? manifestTitles[href] ?? 'Chapter ${chapters.length + 1}';
      
      final bodyMatch = RegExp(r'<body[^>]*>([\s\S]*?)</body>', caseSensitive: false).firstMatch(raw);
      final htmlContent = bodyMatch != null ? bodyMatch.group(1)! : raw;
      
      chapters.add(EpubChapter(title: title, html: htmlContent));
    }
    
    return chapters;
  }
  
  static String stripHtml(String htmlString) {
    // Basic stripping of HTML tags
    final RegExp exp = RegExp(r'<[^>]*>', multiLine: true, caseSensitive: true);
    return htmlString.replaceAll(exp, '').replaceAll(RegExp(r'\n\s*\n'), '\n\n').trim();
  }
}
