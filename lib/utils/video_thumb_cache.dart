import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:video_thumbnail/video_thumbnail.dart' as vt;

/// Persistent in-memory + on-disk cache for video frame thumbnails.
///
/// Keyed by path + file length + mtime so a re-encoded/renamed copy gets a
/// fresh frame, while re-entering the app or folder serves the cached frame
/// instantly (no `MediaMetadataRetriever` re-seek, no flicker).
class VideoThumbCache {
  static final Map<String, Uint8List?> _mem = {};
  static String? _dirPath;
  static Future<String?>? _dirFuture;

  static Future<String?> _diskDir() {
    return _dirFuture ??= () async {
      try {
        final base = await getApplicationCacheDirectory();
        final dir = Directory('${base.path}/video_thumbs');
        if (!await dir.exists()) await dir.create(recursive: true);
        _dirPath = dir.path;
        return dir.path;
      } catch (_) {
        _dirFuture = null;
        return null;
      }
    }();
  }

  /// Stable, filesystem-safe key derived from path + size + mtime.
  static Future<String> _key(String path) async {
    var h = path.hashCode;
    var size = 0;
    var mtime = 0;
    try {
      final st = File(path).statSync();
      size = st.size;
      mtime = st.modified.millisecondsSinceEpoch;
    } catch (_) {}
    // Fold size/mtime into the hash.
    h = Object.hash(path, size, mtime);
    if (h < 0) h = -h;
    return h.toRadixString(16);
  }

  /// Cached bytes for [path] (never throws; null when extraction failed).
  static Future<Uint8List?> load(String path) async {
    if (_mem.containsKey(path)) return _mem[path];

    final key = await _key(path);
    Uint8List? bytes;
    try {
      final dir = await _diskDir();
      if (dir != null && key != null) {
        final f = File('$dir/$key.jpg');
        if (await f.exists()) {
          bytes = await f.readAsBytes();
        }
      }
    } catch (_) {}

    if (bytes == null) {
      try {
        bytes = await vt.VideoThumbnail.thumbnailData(
          video: path,
          imageFormat: vt.ImageFormat.JPEG,
          maxWidth: 480,
          quality: 70,
        );
      } catch (_) {
        bytes = null;
      }
      // Persist best-effort — never surfaces failures to callers.
      if (bytes != null) {
        try {
          final dir = await _diskDir();
          if (dir != null && key != null) {
            await File('$dir/$key.jpg').writeAsBytes(bytes, flush: false);
          }
        } catch (_) {}
      }
    }

    _mem[path] = bytes;
    return bytes;
  }

  /// Drop both memory and disk entries (call after video delete/move).
  static Future<void> invalidate(String path) async {
    _mem.remove(path);
    try {
      final key = await _key(path);
      final dir = await _diskDir();
      if (dir != null && key != null) {
        final f = File('$dir/$key.jpg');
        if (await f.exists()) await f.delete();
      }
    } catch (_) {}
    // Invalidate ALL variants of the same path (mtime may have changed).
    try {
      final dir = await _diskDir();
      final safe = _pathHashHex(path);
      if (dir != null && safe != null) {
        final d = Directory(dir);
        await for (final f in d.list()) {
          if (f.path.contains(safe) && await (f as File).exists()) {
            await f.delete();
          }
        }
      }
    } catch (_) {}
  }

  static String? _pathHashHex(String path) {
    var h = path.hashCode;
    if (h < 0) h = -h;
    return h.toRadixString(16);
  }

  /// Known cached bytes synchronously (for widgets rebuilding often).
  static Uint8List? peek(String path) => _mem[path];
}
