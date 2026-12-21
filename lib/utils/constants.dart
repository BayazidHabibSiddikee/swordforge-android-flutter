import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../services/device_service.dart';

/// Common paths used across the app. On Android, dynamically detects the
/// user's primary external storage directory to support secondary users and work profiles.
class AppPaths {
  static String? _cachedHome;

  /// Sets the home directory explicitly (e.g. from native storage volume discovery or tests).
  static void setHome(String path) {
    if (path.isNotEmpty) {
      _cachedHome = path;
    }
  }

  @visibleForTesting
  static void resetCachedHome() {
    _cachedHome = null;
  }

  /// Asynchronously resolves the primary storage path dynamically.
  static Future<String> init() async {
    if (_cachedHome != null) return _cachedHome!;
    if (!Platform.isAndroid) {
      _cachedHome = Platform.environment['HOME'] ?? '/home/user';
      return _cachedHome!;
    }

    try {
      final nativePath = await getPrimaryStoragePath();
      if (nativePath != null &&
          nativePath.isNotEmpty &&
          Directory(nativePath).existsSync()) {
        _cachedHome = nativePath;
        return _cachedHome!;
      }
    } catch (_) {}

    try {
      final volumes = await getStorageVolumes();
      for (final v in volumes) {
        if (!v.isRemovable &&
            v.path.isNotEmpty &&
            Directory(v.path).existsSync()) {
          _cachedHome = v.path;
          return _cachedHome!;
        }
      }
    } catch (_) {}

    try {
      final ext = await getExternalStorageDirectory();
      if (ext != null) {
        final match = RegExp(r'^(/storage/emulated/\d+)').firstMatch(ext.path);
        if (match != null) {
          final root = match.group(1)!;
          if (Directory(root).existsSync()) {
            _cachedHome = root;
            return _cachedHome!;
          }
        }
      }
    } catch (_) {}

    _cachedHome = _detectAndroidHomeSync();
    return _cachedHome!;
  }

  static String _detectAndroidHomeSync() {
    try {
      final emulated = Directory('/storage/emulated');
      if (emulated.existsSync()) {
        final entries = emulated.listSync();
        for (final entry in entries) {
          if (entry is Directory &&
              RegExp(r'^\d+$').hasMatch(p.basename(entry.path))) {
            try {
              entry.statSync();
              return entry.path;
            } catch (_) {}
          }
        }
      }
    } catch (_) {}
    return '/storage/emulated/0';
  }

  static String get home {
    if (_cachedHome != null) return _cachedHome!;
    if (Platform.isAndroid) {
      _cachedHome = _detectAndroidHomeSync();
      return _cachedHome!;
    }
    return Platform.environment['HOME'] ?? '/home/user';
  }

  static String get desktop =>
      Platform.isAndroid ? '$home/DCIM' : '$home/Desktop';

  static String get documents =>
      Platform.isAndroid ? '$home/Documents' : '$home/Documents';

  static String get downloads =>
      Platform.isAndroid ? '$home/Download' : '$home/Downloads';

  static String get pictures =>
      Platform.isAndroid ? '$home/DCIM' : '$home/Pictures';

  static String get music => Platform.isAndroid ? '$home/Music' : '$home/Music';

  static String get videos =>
      Platform.isAndroid ? '$home/Videos' : '$home/Videos';

  static String get trash =>
      Platform.isAndroid ? '' : '$home/.local/share/Trash';

  /// App-local trash directory — created on first use via path_provider.
  static Future<String> get trashDir async {
    if (Platform.isAndroid) {
      final dir = await getApplicationSupportDirectory();
      return '${dir.path}/trash';
    }
    return trash;
  }

  /// SwordForge-specific directories
  static String get swordfmDownloads =>
      Platform.isAndroid ? '$downloads/SwordForge' : '$downloads/SwordForge';

  static const String bookmarksFile = '.swordfm_bookmarks';

  static List<String> get places => [
    home,
    desktop,
    documents,
    downloads,
    pictures,
    music,
    videos,
  ];
}
