import 'dart:io';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';
import 'package:archive/archive.dart';
import '../models/document_model.dart';
import 'package:path/path.dart' as p;
import 'docx_reader.dart';

class DocumentCacheEntry {
  final DocumentModel model;
  final int lastModified;
  final int fileSize;
  final int schemaVersion;

  DocumentCacheEntry({
    required this.model,
    required this.lastModified,
    required this.fileSize,
    required this.schemaVersion,
  });

  Map<String, dynamic> toJson() => {
        'model': model.toJson(),
        'lastModified': lastModified,
        'fileSize': fileSize,
        'schemaVersion': schemaVersion,
      };

  factory DocumentCacheEntry.fromJson(Map<String, dynamic> json) =>
      DocumentCacheEntry(
        model: DocumentModel.fromJson(json['model'] as Map<String, dynamic>),
        lastModified: json['lastModified'] as int,
        fileSize: json['fileSize'] as int,
        schemaVersion: json['schemaVersion'] as int,
      );
}

class DocumentParserService {
  DocumentParserService._privateConstructor();
  static final DocumentParserService _instance =
      DocumentParserService._privateConstructor();
  static DocumentParserService get instance => _instance;

  final Map<String, DocumentCacheEntry> _memoryCache = {};
  bool _cacheLoaded = false;
  static const int _currentSchemaVersion = 2; // Incremented for new parsers

  Future<File> get _cacheFile async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/document_intelligence_cache.json');
  }

  Future<void> _loadCache() async {
    if (_cacheLoaded) return;
    try {
      final file = await _cacheFile;
      if (await file.exists()) {
        final jsonStr = await file.readAsString();
        final Map<String, dynamic> data = jsonDecode(jsonStr) as Map<String, dynamic>;
        for (final entry in data.entries) {
          try {
            final cacheEntry = DocumentCacheEntry.fromJson(entry.value as Map<String, dynamic>);
            if (cacheEntry.schemaVersion == _currentSchemaVersion) {
              _memoryCache[entry.key] = cacheEntry;
            }
          } catch (_) {
            // Ignore malformed entries
          }
        }
      }
    } catch (e) {
      debugPrint('Failed to load document cache: $e');
    }
    _cacheLoaded = true;
  }

  Future<void> _saveCache() async {
    try {
      final file = await _cacheFile;
      final Map<String, dynamic> data = {};
      _memoryCache.forEach((key, value) {
        data[key] = value.toJson();
      });
      await file.writeAsString(jsonEncode(data));
    } catch (e) {
      debugPrint('Failed to save document cache: $e');
    }
  }

  Future<DocumentModel?> parseDocument(File file,
      {String storageId = 'local'}) async {
    try {
      if (!await file.exists()) return null;

      await _loadCache();

      final stat = await file.stat();
      final lastModified = stat.modified.millisecondsSinceEpoch;
      final fileSize = stat.size;
      final cacheKey = '${storageId}_${file.path}';

      if (_memoryCache.containsKey(cacheKey)) {
        final entry = _memoryCache[cacheKey]!;
        if (entry.lastModified == lastModified && entry.fileSize == fileSize && entry.schemaVersion == _currentSchemaVersion) {
          return entry.model;
        }
      }

      final ext = p.extension(file.path).toLowerCase();
      DocumentModel? model;

      if (ext == '.pdf') {
        model = await _parsePdf(file, storageId);
      } else if (ext == '.txt' || ext == '.md' || ext == '.csv') {
        model = await _parseText(file, storageId);
      } else if (ext == '.docx') {
        model = await _parseDocx(file, storageId);
      } else if (ext == '.pptx') {
        model = await _parsePptx(file, storageId);
      } else {
        // Fallback for unsupported formats
        model = DocumentModel(
          schemaVersion: _currentSchemaVersion,
          documentId: file.path.hashCode.toString(),
          format: ext.replaceAll('.', ''),
          source: DocumentSource(storageId: storageId, fileId: file.path),
          metadata:
              DocumentMetadata(title: p.basenameWithoutExtension(file.path)),
          content: DocumentContent(blocks: []),
          extraction:
              DocumentExtraction(status: 'unsupported', parserVersion: _currentSchemaVersion),
        );
      }

      _memoryCache[cacheKey] = DocumentCacheEntry(
        model: model,
        lastModified: lastModified,
        fileSize: fileSize,
        schemaVersion: _currentSchemaVersion,
      );
      // Save cache periodically or immediately (debouncing could be added)
      _saveCache();

      return model;
    } catch (e) {
      debugPrint('Error parsing document ${file.path}: $e');
      return null;
    }
  }

  Future<DocumentModel> _parsePdf(File file, String storageId) async {
    final bytes = await file.readAsBytes();
    final document = PdfDocument(inputBytes: bytes);

    final title = document.documentInformation.title;
    final author = document.documentInformation.author;

    final extractor = PdfTextExtractor(document);
    String extractedText = '';
    try {
      extractedText = extractor.extractText();
    } catch (e) {
      debugPrint('Failed to extract text from PDF: $e');
    }
    document.dispose();

    final blocks = <DocumentBlock>[];
    if (extractedText.trim().isNotEmpty) {
      blocks.add(DocumentBlock(type: 'paragraph', text: extractedText.trim()));
    }

    return DocumentModel(
      schemaVersion: _currentSchemaVersion,
      documentId: file.path.hashCode.toString(),
      format: 'pdf',
      source: DocumentSource(storageId: storageId, fileId: file.path),
      metadata: DocumentMetadata(
        title: (title.isNotEmpty)
            ? title
            : p.basenameWithoutExtension(file.path),
        author: author,
      ),
      content: DocumentContent(blocks: blocks),
      extraction: DocumentExtraction(
        status: blocks.isEmpty ? 'empty_or_scanned' : 'complete',
        parserVersion: _currentSchemaVersion,
      ),
    );
  }

  Future<DocumentModel> _parseText(File file, String storageId) async {
    final text = await file.readAsString();

    final blocks = <DocumentBlock>[];
    if (text.trim().isNotEmpty) {
      blocks.add(DocumentBlock(type: 'paragraph', text: text.trim()));
    }

    final ext = p.extension(file.path).toLowerCase().replaceAll('.', '');

    return DocumentModel(
      schemaVersion: _currentSchemaVersion,
      documentId: file.path.hashCode.toString(),
      format: ext,
      source: DocumentSource(storageId: storageId, fileId: file.path),
      metadata: DocumentMetadata(
        title: p.basenameWithoutExtension(file.path),
        author: null,
      ),
      content: DocumentContent(blocks: blocks),
      extraction: DocumentExtraction(
        status: blocks.isEmpty ? 'empty' : 'complete',
        parserVersion: _currentSchemaVersion,
      ),
    );
  }

  Future<DocumentModel> _parseDocx(File file, String storageId) async {
    try {
      final doc = await DocxReader.parse(file.path);
      
      // Just extract text blocks for indexing
      final blocks = <DocumentBlock>[];
      for (final block in doc.blocks) {
        if (block is DocxParagraph) {
          final text = block.runs.map((r) => r.text).join('').trim();
          if (text.isNotEmpty) {
            blocks.add(DocumentBlock(
              type: block.headingLevel > 0 ? 'heading' : 'paragraph', 
              text: text, 
              level: block.headingLevel > 0 ? block.headingLevel : null
            ));
          }
        }
      }
      
      return DocumentModel(
        schemaVersion: _currentSchemaVersion,
        documentId: file.path.hashCode.toString(),
        format: 'docx',
        source: DocumentSource(storageId: storageId, fileId: file.path),
        metadata: DocumentMetadata(title: p.basenameWithoutExtension(file.path)),
        content: DocumentContent(blocks: blocks),
        extraction: DocumentExtraction(status: blocks.isEmpty ? 'empty' : 'complete', parserVersion: _currentSchemaVersion),
      );
    } catch (e) {
      return DocumentModel(
        schemaVersion: _currentSchemaVersion,
        documentId: file.path.hashCode.toString(),
        format: 'docx',
        source: DocumentSource(storageId: storageId, fileId: file.path),
        metadata: DocumentMetadata(title: p.basenameWithoutExtension(file.path)),
        content: DocumentContent(blocks: []),
        extraction: DocumentExtraction(status: 'error_parsing', parserVersion: _currentSchemaVersion),
      );
    }
  }

  Future<DocumentModel> _parsePptx(File file, String storageId) async {
    try {
      final bytes = await file.readAsBytes();
      // PPTX is a ZIP; extract text from slide XML files.
      final archive = ZipDecoder().decodeBytes(bytes);
      final slideFiles = archive.files
          .where((f) =>
              f.name.startsWith('ppt/slides/slide') && f.name.endsWith('.xml'))
          .toList()
        ..sort((a, b) => a.name.compareTo(b.name));

      final blocks = <DocumentBlock>[];
      final textRe = RegExp(r'<a:t[^>]*>([^<]+)</a:t>');
      for (final slideFile in slideFiles) {
        final xml = utf8.decode(slideFile.content as List<int>);
        final texts = textRe.allMatches(xml).map((m) => m.group(1)!.trim()).where((t) => t.isNotEmpty).toList();
        if (texts.isNotEmpty) {
          blocks.add(DocumentBlock(type: 'heading', text: texts.first, level: 1));
          for (final t in texts.skip(1)) {
            blocks.add(DocumentBlock(type: 'paragraph', text: t));
          }
        }
      }

      return DocumentModel(
        schemaVersion: _currentSchemaVersion,
        documentId: file.path.hashCode.toString(),
        format: 'pptx',
        source: DocumentSource(storageId: storageId, fileId: file.path),
        metadata: DocumentMetadata(title: p.basenameWithoutExtension(file.path)),
        content: DocumentContent(blocks: blocks),
        extraction: DocumentExtraction(status: blocks.isEmpty ? 'empty' : 'complete', parserVersion: _currentSchemaVersion),
      );
    } catch (e) {
      return DocumentModel(
        schemaVersion: _currentSchemaVersion,
        documentId: file.path.hashCode.toString(),
        format: 'pptx',
        source: DocumentSource(storageId: storageId, fileId: file.path),
        metadata: DocumentMetadata(title: p.basenameWithoutExtension(file.path)),
        content: DocumentContent(blocks: []),
        extraction: DocumentExtraction(status: 'error_parsing', parserVersion: _currentSchemaVersion),
      );
    }
  }
}
