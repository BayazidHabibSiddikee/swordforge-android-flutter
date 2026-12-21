import '../utils/app_paths.dart';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

enum CategoryType { photos, videos, audio, documents }

class _FileEntry {
  final String path;
  final int modifiedMs;
  _FileEntry(this.path, this.modifiedMs);
}

class MediaIndexerService {
  static final MediaIndexerService _instance = MediaIndexerService._internal();

  factory MediaIndexerService() {
    return _instance;
  }

  MediaIndexerService._internal();

  // In-memory caches
  List<File>? _recentFilesCache;
  List<_FileEntry>? _globalEntriesCache;
  final Map<CategoryType, List<File>> _categorizedFilesCache = {};

  // Persisted index so the app shows its lists instantly after process death
  // instead of re-scanning the whole home tree on every cold start.
  static const int _schemaVersion = 1;
  static const int _cacheMaxAgeMs = 6 * 60 * 60 * 1000; // 6 hours
  int? _persistedWrittenAtMs;
  Future<bool>? _persistLoadFuture;

  // Memoized in-flight work so every builder asking during the same window
  // shares one load/scan instead of each creating a new future.
  Future<List<File>>? _recentFuture;
  final Map<CategoryType, Future<List<File>>> _categoryFutures = {};
  Future<List<File>>? _firstScanFuture;

  String get _rootPath => AppPaths.home;

  static const List<String> _ignoredDirs = [
    'Android',
    '.git',
    '.thumbnails',
    '.idea',
    '.gradle',
    'lost+found',
    'Cache',
    'cache',
    'Application'
  ];

  static const Map<CategoryType, List<String>> _extensions = {
    CategoryType.photos: [
      'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'tiff', 'tif',
      'heic', 'heif', 'dng', 'svg',
    ],
    CategoryType.videos: [
      'mp4', 'mkv', 'avi', 'mov', 'webm', 'm4v', '3gp', 'flv',
      'wmv', 'mpg', 'mpeg', 'ts', 'ogv',
    ],
    CategoryType.audio: [
      'mp3', 'wav', 'm4a', 'ogg', 'flac', 'aac', 'opus', 'oga',
      'wma', 'mka', 'mid', 'midi', 'amr',
    ],
    CategoryType.documents: [
      'pdf', 'doc', 'docx', 'docm', 'dot', 'dotx', 'dotm',
      'txt', 'text', 'md', 'markdown', 'log', 'rtf', 'odt', 'ott',
      'ods', 'ots', 'csv', 'tsv', 'xls', 'xlsb', 'xlsm', 'xlt',
      'ppt', 'pptx', 'pptm', 'pps', 'odp', 'epub', 'cbz', 'cbr',
      'html', 'htm', 'xhtml', 'json', 'xml', 'yaml', 'yml',
    ],
  };

  Future<File> get _cacheFile async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/media_index_cache.json');
  }

  /// Restores the persisted index (once per process). Returns true when a
  /// schema-current snapshot landed in memory.
  Future<bool> _loadPersisted() {
    return _persistLoadFuture ??= () async {
      try {
        final file = await _cacheFile;
        if (!await file.exists()) return false;
        final data =
            jsonDecode(await file.readAsString()) as Map<String, dynamic>;
        if (data['schema'] != _schemaVersion) return false;
        final entries = <_FileEntry>[];
        for (final e in (data['entries'] as List? ?? [])) {
          try {
            final pair = e as List? ?? const [];
            if (pair.length < 2) continue;
            entries.add(_FileEntry(pair[0] as String, (pair[1] as num).toInt()));
          } catch (_) {}
        }
        if (entries.isEmpty) return false;
        _globalEntriesCache = entries;
        _persistedWrittenAtMs = (data['writtenAtMs'] as num?)?.toInt();
        return true;
      } catch (e) {
        debugPrint('Failed to load media index cache: $e');
        return false;
      } finally {
        _persistLoadFuture = null;
      }
    }();
  }

  Future<void> _persist() async {
    final entries = _globalEntriesCache;
    if (entries == null) return;
    try {
      final file = await _cacheFile;
      final data = {
        'schema': _schemaVersion,
        'writtenAtMs': DateTime.now().millisecondsSinceEpoch,
        'entries': [
          for (final e in entries) [e.path, e.modifiedMs]
        ],
      };
      await file.writeAsString(jsonEncode(data));
    } catch (e) {
      debugPrint('Failed to save media index cache: $e');
    }
  }

  Future<void> clearCache() async {
    _recentFilesCache = null;
    _globalEntriesCache = null;
    _categorizedFilesCache.clear();
    _categoryFutures.clear();
    _recentFuture = null;
    _firstScanFuture = null;
    _persistedWrittenAtMs = null;
    _persistLoadFuture = null;
    // Best-effort disk cleanup — never blocks callers and never surfaces
    // (tests run without the platform binding; missing path_provider is fine).
    try {
      final f = await _cacheFile;
      if (await f.exists()) {
        await f.delete();
      }
    } catch (_) {}
  }

  /// True when a useable index exists in memory right now.
  bool get hasIndex => _globalEntriesCache != null;

  bool _cacheIsFresh() {
    final at = _persistedWrittenAtMs;
    if (at == null) return false;
    return DateTime.now().millisecondsSinceEpoch - at < _cacheMaxAgeMs;
  }

  /// Runs the isolate scan when nobody else started one; persists afterwards.
  Future<List<File>> _scanAndMaterialize() {
    return _firstScanFuture ??= () async {
      try {
        final granted = await StoragePermissions.ensurePermissions();
        if (!granted) {
          debugPrint('Storage permissions denied. Cannot build global index.');
          return const <File>[];
        }
        final entries = await compute(_scanAllFiles, _rootPath);
        _globalEntriesCache = entries;
        debugPrint('Global index built: ${entries.length} files.');
        await _persist();
        return buildAll();
      } catch (e) {
        debugPrint('Error building global index: $e');
        return const <File>[];
      } finally {
        _firstScanFuture = null;
      }
    }();
  }

  /// All indexed files (recent + every category), materialized from a fresh
  /// scan result, resetting the derived caches.
  List<File> buildAll() {
    final entries = _globalEntriesCache;
    if (entries == null || entries.isEmpty) return const <File>[];
    final files = entries.map((e) => File(e.path)).toList();
    _categorizedFilesCache.clear();
    _categoryFutures.clear();
    _recentFilesCache = files.take(15).toList();
    for (final type in CategoryType.values) {
      final exts = _extensions[type] ?? [];
      _categorizedFilesCache[type] = entries
          .where((entry) {
            final name =
                entry.path.split(Platform.pathSeparator).last.toLowerCase();
            return exts.contains(_getExtension(name));
          })
          .map((entry) => File(entry.path))
          .toList();
    }
    return files;
  }

  /// Top 15 most recently modified files (already sorted by isolate!).
  Future<List<File>> getRecentFiles({bool forceRefresh = false}) {
    if (forceRefresh) {
      _firstScanFuture = null;
      return _recentForced();
    }
    if (_recentFilesCache != null) {
      return Future.value(_recentFilesCache!);
    }
    return _recentFuture ??= _recentCold().whenComplete(() {
      _recentFuture = null;
    });
  }

  Future<List<File>> _recentForced() async {
    await _scanAndMaterialize();
    return _recentFilesCache ?? _snapshotCachedRecent();
  }

  Future<List<File>> _snapshotCachedRecent() async {
    if (_globalEntriesCache == null) return [];
    final files = _globalEntriesCache!
        .take(15)
        .map((entry) => File(entry.path))
        .toList();
    _recentFilesCache = files;
    return files;
  }

  Future<List<File>> _recentCold() async {
    await _loadPersisted();
    if (_recentFilesCache != null) return _recentFilesCache!;
    if (_globalEntriesCache != null && _cacheIsFresh()) {
      return _snapshotCachedRecent();
    }
    // No usable snapshot: one shared scan serves every concurrent asker.
    await _scanAndMaterialize();
    if (_recentFilesCache != null) return _recentFilesCache!;
    return _snapshotCachedRecent();
  }

  Future<List<File>> getCategorizedFiles(CategoryType type,
      {bool forceRefresh = false}) {
    if (!forceRefresh) {
      final cached = _categorizedFilesCache[type];
      if (cached != null) return Future.value(cached);
      final pending = _categoryFutures[type];
      if (pending != null) return pending;
      if (hasIndex) return _materialized(type);
    }
    return forceRefresh
        ? _categorizedForced(type)
        : _categoryCold(type);
  }

  Future<List<File>> _categorizedForced(CategoryType type) async {
    try {
      _firstScanFuture = null;
      await _scanAndMaterialize();
      return _materialized(type);
    } catch (e) {
      debugPrint('Error filtering categorized files: $e');
      return [];
    }
  }

  Future<List<File>> _categoryCold(CategoryType type) {
    return _categoryFutures.putIfAbsent(type, () async {
      await _loadPersisted();
      if (_categorizedFilesCache.containsKey(type)) {
        return _categorizedFilesCache[type]!;
      }
      if (_globalEntriesCache != null && _cacheIsFresh()) {
        return _materialized(type);
      }
      // No snapshot (or stale): shared scan.
      await _scanAndMaterialize();
      return _materialized(type);
    });
  }

  Future<List<File>> _materialized(CategoryType type) async {
    final cached = _categorizedFilesCache[type];
    if (cached != null) return cached;
    if (_globalEntriesCache == null) return [];
    final exts = _extensions[type] ?? [];
    final files = _globalEntriesCache!
        .where((entry) {
          final name =
              entry.path.split(Platform.pathSeparator).last.toLowerCase();
          final ext = _getExtension(name);
          return exts.contains(ext);
        })
        .map((entry) => File(entry.path))
        .toList();
    _categorizedFilesCache[type] = files;
    return files;
  }

  /// Explicit rebuild entry point. Unforced calls reuse any existing index or
  /// persisted snapshot; only a missing/stale snapshot triggers the scan.
  Future<void> buildGlobalIndex({bool forceRefresh = false}) async {
    if (!forceRefresh) {
      if (_globalEntriesCache != null) {
        if (_cacheIsFresh()) return;
        // Snapshot exists but stale: refresh in the shared scan and persist.
        _firstScanFuture = null;
        await _scanAndMaterialize();
        return;
      }
      await _loadPersisted();
      if (_globalEntriesCache != null && _cacheIsFresh()) return;
      _firstScanFuture = null;
      await _scanAndMaterialize();
      return;
    }

    _recentFilesCache = null;
    _categorizedFilesCache.clear();
    _globalEntriesCache = null;
    _persistedWrittenAtMs = null;
    _firstScanFuture = null;
    try {
      final granted = await StoragePermissions.ensurePermissions();
      if (!granted) {
        debugPrint('Storage permissions denied. Cannot build global index.');
        return;
      }
      final entries = await compute(_scanAllFiles, _rootPath);
      _globalEntriesCache = entries;
      buildAll();
      await _persist();
      debugPrint('Global index built: ${entries.length} files cached.');
    } catch (e) {
      debugPrint('Error building global index: $e');
    }
  }

  Future<List<File>> searchLocalFiles(String query) async {
    if (query.trim().isEmpty) return [];

    if (_globalEntriesCache == null) {
      await _loadPersisted();
      if (_globalEntriesCache == null) {
        await _scanAndMaterialize();
      }
    }

    final lowerQuery = query.toLowerCase();

    if (_globalEntriesCache != null && _globalEntriesCache!.isNotEmpty) {
      final matchedPaths =
          await compute(_performSearch, _SearchArgs(_globalEntriesCache!, lowerQuery));
      return matchedPaths.map((path) => File(path)).toList();
    }
    return [];
  }

  // Isolate functions must be static or top-level

  static void _scanRecursively(Directory dir, List<_FileEntry> fileList, {int depth = 0}) {
    // Limit depth to 6 to prevent infinite loops or deep system directory freezes
    if (depth > 6) return;

    try {
      final entities = dir.listSync(recursive: false, followLinks: false);
      for (final entity in entities) {
        final name = entity.path.split(Platform.pathSeparator).last;

        // Skip hidden files/dirs and ignored dirs
        if (name.startsWith('.') || _ignoredDirs.contains(name)) {
          continue;
        }

        if (entity is Directory) {
          _scanRecursively(entity, fileList, depth: depth + 1);
        } else if (entity is File) {
          try {
            final modMs = entity.lastModifiedSync().millisecondsSinceEpoch;
            fileList.add(_FileEntry(entity.path, modMs));
          } catch (_) {
            // Ignore unreadable file stat
          }
        }
      }
    } catch (e) {
      // Ignore errors like permission denied
    }
  }

  static String _getExtension(String fileName) {
    final lastDot = fileName.lastIndexOf('.');
    if (lastDot != -1 && lastDot < fileName.length - 1) {
      return fileName.substring(lastDot + 1);
    }
    return '';
  }

  static List<_FileEntry> _scanAllFiles(String rootPath) {
    final rootDir = Directory(rootPath);
    if (!rootDir.existsSync()) return [];

    final List<_FileEntry> allEntries = [];
    _scanRecursively(rootDir, allEntries);

    // Fast integer sorting inside background Isolate! No disk I/O during sort!
    allEntries.sort((a, b) => b.modifiedMs.compareTo(a.modifiedMs));

    return allEntries;
  }

  static List<String> _performSearch(_SearchArgs args) {
    return args.entries
        .where((entry) {
          final name = entry.path.split(Platform.pathSeparator).last.toLowerCase();
          return name.contains(args.query);
        })
        .take(100)
        .map((entry) => entry.path)
        .toList();
  }
}

class _SearchArgs {
  final List<_FileEntry> entries;
  final String query;
  _SearchArgs(this.entries, this.query);
}
