import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:video_thumbnail/video_thumbnail.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';

class AudioMetadataModel {
  final String? title;
  final String? artist;
  final String? album;
  final Duration? duration;

  AudioMetadataModel({this.title, this.artist, this.album, this.duration});

  @override
  String toString() {
    return 'AudioMetadataModel(title: $title, artist: $artist, album: $album, duration: $duration)';
  }
}

class PdfMetadataModel {
  final int pageCount;
  final String? title;
  final String? author;

  PdfMetadataModel({required this.pageCount, this.title, this.author});

  @override
  String toString() {
    return 'PdfMetadataModel(pageCount: $pageCount, title: $title, author: $author)';
  }
}

class ContentParserService {
  ContentParserService._privateConstructor();
  static final ContentParserService _instance = ContentParserService._privateConstructor();
  static ContentParserService get instance => _instance;

  // Caches to prevent massive I/O stutter and OOM on fast scrolls
  final Map<String, AudioMetadataModel> _audioCache = {};
  final Map<String, Uint8List> _videoThumbnailCache = {};
  final Map<String, PdfMetadataModel> _pdfCache = {};

  void clearCache() {
    _audioCache.clear();
    _videoThumbnailCache.clear();
    _pdfCache.clear();
  }

  Future<AudioMetadataModel?> parseAudio(File file) async {
    if (_audioCache.containsKey(file.path)) return _audioCache[file.path];

    try {
      if (!await file.exists()) return null;
      final metadata = readMetadata(file, getImage: false);
      final model = AudioMetadataModel(
        title: metadata.title,
        artist: metadata.artist,
        album: metadata.album,
        duration: metadata.duration,
      );
      // Cache limit to prevent memory bloat
      if (_audioCache.length > 500) _audioCache.clear(); 
      _audioCache[file.path] = model;
      return model;
    } catch (e) {
      debugPrint('Error parsing audio file \${file.path}: $e');
      return null;
    }
  }

  Future<Uint8List?> generateVideoThumbnail(File file) async {
    if (_videoThumbnailCache.containsKey(file.path)) return _videoThumbnailCache[file.path];

    try {
      if (!await file.exists()) return null;
      final thumbnailData = await VideoThumbnail.thumbnailData(
        video: file.path,
        imageFormat: ImageFormat.JPEG,
        maxHeight: 512,
        maxWidth: 512,
        quality: 85,
      );
      if (thumbnailData != null) {
        if (_videoThumbnailCache.length > 100) _videoThumbnailCache.clear(); // max 100 thumbnails in RAM
        _videoThumbnailCache[file.path] = thumbnailData;
      }
      return thumbnailData;
    } catch (e) {
      debugPrint('Error generating video thumbnail for ${file.path}: $e');
      return null;
    }
  }

  Future<PdfMetadataModel?> parsePdf(File file) async {
    if (_pdfCache.containsKey(file.path)) return _pdfCache[file.path];

    try {
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      final document = PdfDocument(inputBytes: bytes);
      
      final pageCount = document.pages.count;
      final title = document.documentInformation.title;
      final author = document.documentInformation.author;
      
      document.dispose();
      
      final model = PdfMetadataModel(
        pageCount: pageCount,
        title: title,
        author: author,
      );
      
      if (_pdfCache.length > 200) _pdfCache.clear();
      _pdfCache[file.path] = model;
      
      return model;
    } catch (e) {
      debugPrint('Error parsing PDF file \${file.path}: $e');
      return null;
    }
  }
}
