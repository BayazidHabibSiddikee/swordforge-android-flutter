import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../utils/file_utils.dart' show FileItem;

class PlacesRefreshNotification extends Notification {}

enum ViewMode { details, grid }

/// Persisted default view mode -- Settings → "Default View" writes here,
/// every FileBrowser instance follows it live.
final ValueNotifier<ViewMode> viewModeNotifier = ValueNotifier<ViewMode>(
  ViewMode.details,
);

/// Shared toggle for showing hidden (dotfile) entries -- the toolbar button
/// and the Settings screen both write to this notifier.
final ValueNotifier<bool> showHiddenNotifier = ValueNotifier<bool>(false);

/// When enabled, navigation and search are allowed into the normally blocked
/// system directories (/proc, /sys, /dev, …). Defaults off.
final ValueNotifier<bool> rootModeNotifier = ValueNotifier<bool>(false);

const String kViewModePref = 'swordfm_default_view';
const String kRootModePref = 'swordfm_root_mode';
const String kShowHiddenPref = 'swordfm_show_hidden';

Future<void> loadPersistedViewMode() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    viewModeNotifier.value = prefs.getString(kViewModePref) == 'grid'
        ? ViewMode.grid
        : ViewMode.details;
  } catch (_) {}
}

Future<void> savePersistedViewMode(ViewMode mode) async {
  viewModeNotifier.value = mode;
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      kViewModePref,
      mode == ViewMode.grid ? 'grid' : 'details',
    );
  } catch (_) {}
}

Future<void> loadPersistedRootMode() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    rootModeNotifier.value = prefs.getBool(kRootModePref) ?? false;
  } catch (_) {}
}

Future<void> savePersistedRootMode(bool enabled) async {
  rootModeNotifier.value = enabled;
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(kRootModePref, enabled);
  } catch (_) {}
}

Future<void> loadPersistedShowHidden() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    showHiddenNotifier.value = prefs.getBool(kShowHiddenPref) ?? false;
  } catch (_) {}
}

Future<void> savePersistedShowHidden(bool enabled) async {
  showHiddenNotifier.value = enabled;
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(kShowHiddenPref, enabled);
  } catch (_) {}
}

enum SortOption { name, size, date, type }

final ValueNotifier<SortOption> sortOptionNotifier = ValueNotifier<SortOption>(
  SortOption.name,
);

const String kSortOptionPref = 'swordfm_sort_option';
const String kLanPortPref = 'swordfm_lan_port';
const String kBluetoothAutoConnectPref = 'swordfm_bluetooth_auto_connect';

Future<void> loadPersistedSortOption() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(kSortOptionPref);
    if (saved != null) {
      sortOptionNotifier.value = SortOption.values.firstWhere(
        (e) => e.name.toLowerCase() == saved.toLowerCase(),
        orElse: () => SortOption.name,
      );
    }
  } catch (_) {}
}

Future<void> savePersistedSortOption(SortOption option) async {
  sortOptionNotifier.value = option;
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(kSortOptionPref, option.name);
  } catch (_) {}
}

Future<int> loadPersistedLanPort() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(kLanPortPref) ?? 8080;
  } catch (_) {
    return 8080;
  }
}

Future<void> savePersistedLanPort(int port) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(kLanPortPref, port);
  } catch (_) {}
}

Future<bool> loadPersistedBluetoothAutoConnect() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(kBluetoothAutoConnectPref) ?? false;
  } catch (_) {
    return false;
  }
}

Future<void> savePersistedBluetoothAutoConnect(bool enabled) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(kBluetoothAutoConnectPref, enabled);
  } catch (_) {}
}

enum SortDir { asc, desc }

enum SelectionMode { none, multi }

enum FileTypeFilter { all, images, videos, audio, documents, archives, discs }

/// Archive formats supported by the "Compress…" dialog.
enum ArchiveFormat { zip, tar, tarGz, tarXz, tarBz2 }

/// Extension sets matching Linux SwordForge's filefilter.cpp exactly.
const Map<FileTypeFilter, Set<String>> kTypeExtensions = {
  FileTypeFilter.images: {
    'png',
    'jpg',
    'jpeg',
    'gif',
    'webp',
    'bmp',
    'svg',
    'ico',
    'tif',
    'tiff',
    'avif',
    'jxl',
    'heic',
    'heif',
    'raw',
    'cr2',
    'nef',
    'arw',
    'dng',
    'psd',
    'xcf',
  },
  FileTypeFilter.videos: {
    'mp4',
    'mkv',
    'avi',
    'mov',
    'wmv',
    'flv',
    'webm',
    'm4v',
    'mpg',
    'mpeg',
    '3gp',
    'ogv',
    'ts',
    'm2ts',
    'vob',
    'rmvb',
    'divx',
  },
  FileTypeFilter.audio: {
    'mp3',
    'flac',
    'wav',
    'ogg',
    'opus',
    'm4a',
    'aac',
    'wma',
    'aiff',
    'ape',
    'alac',
    'mid',
    'midi',
  },
  FileTypeFilter.documents: {
    'pdf',
    'doc',
    'docx',
    'odt',
    'rtf',
    'txt',
    'md',
    'xls',
    'xlsx',
    'ods',
    'csv',
    'ppt',
    'pptx',
    'odp',
    'epub',
    'mobi',
    'djvu',
    'tex',
  },
  FileTypeFilter.archives: {
    'zip',
    'rar',
    '7z',
    'tar',
    'gz',
    'bz2',
    'xz',
    'zst',
    'lz',
    'lzma',
    'tgz',
    'tbz2',
    'txz',
    'cab',
    'arj',
    'lha',
    'deb',
    'rpm',
    'pkg',
    'apk',
    'jar',
  },
  FileTypeFilter.discs: {
    'iso',
    'img',
    'dmg',
    'vdi',
    'vmdk',
    'qcow2',
    'cue',
    'bin',
    'mdf',
    'nrg',
    'toast',
  },
};

/// Aggregate info about the current multi-selection, reported to the parent
/// via [FileBrowser.onSelectionChanged].
class SelectionInfo {
  final int count;
  final int totalSizeBytes;
  final List<FileItem> items;
  const SelectionInfo({
    required this.count,
    required this.totalSizeBytes,
    required this.items,
  });
}

/// State of the internal file clipboard, reported to the parent via
/// [FileBrowser.onClipboardChanged].
class ClipboardInfo {
  final bool hasClipboard;
  final String operation; // 'copy' | 'cut' | 'none'
  final int count;
  const ClipboardInfo({
    required this.hasClipboard,
    required this.operation,
    required this.count,
  });
  const ClipboardInfo.empty()
    : this(hasClipboard: false, operation: 'none', count: 0);
}
