import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../../utils/file_utils.dart'
    show FileItem, FileUtils, isBlockedPath, isJunkName;
import 'file_browser_types.dart';

class FileBrowserController extends ChangeNotifier {
  List<FileItem> _items = [];
  bool _isLoading = true;
  String _currentPath = '/';
  bool _showHidden = false;
  ViewMode _viewMode = ViewMode.details;

  SortOption _sortOption = SortOption.name;
  SortDir _sortDir = SortDir.asc;
  SelectionMode _selectionMode = SelectionMode.none;
  Set<String> _selectedPaths = {};
  final Set<String> _markedPaths = {};
  bool _markMode = false;
  final Map<String, int> _folderSizes = {};
  final Set<String> _loadingFolders = {};

  FileTypeFilter _filterType = FileTypeFilter.all;
  DateTime? _dateFrom;
  DateTime? _dateTo;
  bool _showJunk = false;

  final List<String> _history = [];
  int _historyIndex = -1;

  int? _renamingIndex;
  final TextEditingController renameController = TextEditingController();
  final FocusNode renameFocusNode = FocusNode();

  bool _isDisposed = false;
  bool suppressCallback = false;

  // Callbacks
  ValueChanged<String>? onPathChanged;
  ValueChanged<SelectionInfo>? onSelectionChanged;
  ValueChanged<ClipboardInfo>? onClipboardChanged;
  ValueChanged<int>? onMarksChanged;
  ValueChanged<int>? onItemCountChanged;
  ValueChanged<FileItem?>? onItemSelected;
  void Function(String msg, {bool isError, bool isWarning})? onShowMessage;

  // Getters
  List<FileItem> get items => _items;
  bool get isLoading => _isLoading;
  String get currentPath => _currentPath;
  bool get showHidden => _showHidden;
  ViewMode get viewMode => _viewMode;
  SortOption get sortOption => _sortOption;
  SortDir get sortDir => _sortDir;
  SelectionMode get selectionMode => _selectionMode;
  Set<String> get selectedPaths => _selectedPaths;
  Set<String> get markedPaths => _markedPaths;
  bool get markMode => _markMode;
  FileTypeFilter get filterType => _filterType;
  DateTime? get dateFrom => _dateFrom;
  DateTime? get dateTo => _dateTo;
  bool get showJunk => _showJunk;
  int get historyIndex => _historyIndex;
  List<String> get history => _history;
  int? get renamingIndex => _renamingIndex;
  bool get isDisposed => _isDisposed;
  bool get canGoBack => _historyIndex > 0;
  bool get canGoForward => _historyIndex < _history.length - 1;
  bool get canGoUp => _currentPath != '/';

  List<String> get actionPaths =>
      _markedPaths.isNotEmpty ? _markedPaths.toList() : _selectedPaths.toList();

  List<FileItem> get filteredItems {
    var result = _items;
    if (!_showJunk) {
      result = result
          .where((item) => item.isDirectory || !isJunkName(item.name))
          .toList();
    }
    if (_filterType != FileTypeFilter.all) {
      final exts = kTypeExtensions[_filterType];
      if (exts != null) {
        result = result
            .where(
              (item) =>
                  item.isDirectory ||
                  exts.contains(item.extension.substring(1)),
            )
            .toList();
      }
    }
    if (_dateFrom != null || _dateTo != null) {
      result = result.where((item) {
        final d = item.lastModified;
        if (_dateFrom != null && d.isBefore(_dateFrom!)) return false;
        if (_dateTo != null &&
            d.isAfter(_dateTo!.add(const Duration(days: 1)))) {
          return false;
        }
        return true;
      }).toList();
    }
    return result;
  }

  bool get isRecursiveFilterActive =>
      _filterType != FileTypeFilter.all || _dateFrom != null || _dateTo != null;

  void init(String initialPath) {
    _viewMode = viewModeNotifier.value;
    _showHidden = showHiddenNotifier.value;
    _sortOption = sortOptionNotifier.value;
    viewModeNotifier.addListener(_onViewModeChanged);
    showHiddenNotifier.addListener(_onShowHiddenChanged);
    sortOptionNotifier.addListener(_onSortOptionChanged);

    _history.add(_currentPath);
    _historyIndex = 0;

    if (initialPath.isNotEmpty && initialPath != '/') {
      loadDirectory(path: initialPath);
    } else {
      loadDirectory();
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    viewModeNotifier.removeListener(_onViewModeChanged);
    showHiddenNotifier.removeListener(_onShowHiddenChanged);
    sortOptionNotifier.removeListener(_onSortOptionChanged);
    renameController.dispose();
    renameFocusNode.dispose();
    super.dispose();
  }

  void _onViewModeChanged() {
    final mode = viewModeNotifier.value;
    if (mode != _viewMode) {
      _viewMode = mode;
      if (!_isDisposed) notifyListeners();
    }
  }

  void _onShowHiddenChanged() {
    final val = showHiddenNotifier.value;
    if (val != _showHidden) {
      _showHidden = val;
      loadDirectory();
    }
  }

  void _onSortOptionChanged() {
    final opt = sortOptionNotifier.value;
    if (opt != _sortOption) {
      _sortOption = opt;
      loadDirectory();
    }
  }

  void setViewMode(ViewMode mode) {
    _viewMode = mode;
    savePersistedViewMode(mode);
    if (!_isDisposed) notifyListeners();
  }

  void toggleSortDir() {
    _sortDir = _sortDir == SortDir.asc ? SortDir.desc : SortDir.asc;
    loadDirectory();
  }

  void setSortOption(SortOption opt) {
    _sortOption = opt;
    savePersistedSortOption(opt);
    loadDirectory();
  }

  void setFilterType(FileTypeFilter type) {
    _filterType = type;
    if (!_isDisposed) notifyListeners();
  }

  void setDateRange(DateTime? from, DateTime? to) {
    _dateFrom = from;
    _dateTo = to;
    if (!_isDisposed) notifyListeners();
  }

  void toggleShowJunk() {
    _showJunk = !_showJunk;
    if (!_isDisposed) notifyListeners();
  }

  void toggleShowHidden() {
    _showHidden = !_showHidden;
    savePersistedShowHidden(_showHidden);
    loadDirectory();
  }

  void setMarkMode(bool active) {
    _markMode = active;
    if (!_isDisposed) notifyListeners();
  }

  bool _matchesTypeDate(FileItem item) {
    if (item.isDirectory) return false;
    if (_filterType != FileTypeFilter.all) {
      final exts = kTypeExtensions[_filterType];
      if (exts != null && !exts.contains(item.extension.substring(1))) {
        return false;
      }
    }
    if (_dateFrom != null || _dateTo != null) {
      final d = item.lastModified;
      if (_dateFrom != null && d.isBefore(_dateFrom!)) return false;
      if (_dateTo != null && d.isAfter(_dateTo!.add(const Duration(days: 1)))) {
        return false;
      }
    }
    return true;
  }

  Future<void> loadDirectory({
    String? path,
    bool pushHistory = true,
    bool suppressCallback = false,
  }) async {
    if (path != null) {
      if (!rootModeNotifier.value && isBlockedPath(path)) {
        onShowMessage?.call(
          'This folder is protected -- enable Root Mode in Settings to browse it',
          isWarning: true,
        );
        return;
      }
      if (pushHistory && (_history.isEmpty || _history.last != path)) {
        if (_historyIndex >= 0 && _historyIndex < _history.length - 1) {
          _history.removeRange(_historyIndex + 1, _history.length);
        }
        _history.add(path);
        if (_history.length > 50) _history.removeAt(0);
        _historyIndex = _history.length - 1;
      }
      final pathChanged = path != _currentPath;
      _currentPath = path;
      _selectedPaths.clear();
      _selectionMode = SelectionMode.none;
      _renamingIndex = null;
      notifySelectionChanged();

      if (pathChanged && !this.suppressCallback && !suppressCallback) {
        onPathChanged?.call(path);
      }
    }

    _isLoading = true;
    if (!_isDisposed) notifyListeners();

    try {
      final items = isRecursiveFilterActive
          ? await FileUtils.listRecursiveFiltered(
              _currentPath,
              includeHidden: _showHidden,
              showJunk: _showJunk,
              keep: _matchesTypeDate,
            )
          : await FileUtils.listDirectory(
              _currentPath,
              includeHidden: _showHidden,
            );
      if (_isDisposed) return;
      _sortItems(items);
      _items = items;
      _isLoading = false;
      if (!_isDisposed) notifyListeners();
      onItemCountChanged?.call(items.length);
    } catch (e) {
      if (_isDisposed) return;
      _isLoading = false;
      if (!_isDisposed) notifyListeners();
      String msg = 'Could not open this folder';
      if (e.toString().contains('Permission denied') &&
          rootModeNotifier.value) {
        msg =
            'Access denied -- you may need root privileges to view this folder.';
      } else if (e.toString().contains('Permission denied')) {
        if (_currentPath.toLowerCase().contains('android/data') ||
            _currentPath.toLowerCase().contains('android/obb')) {
          msg =
              'Access denied -- modern Android versions strictly block access to app data folders.';
        } else {
          msg =
              'Access denied -- please grant "All files access" in your device Settings.';
        }
      }
      onShowMessage?.call(msg, isError: true);
    }
  }

  Future<int> computeFolderSize(FileItem folder) async {
    if (_loadingFolders.contains(folder.path)) return -1;
    if (_folderSizes.containsKey(folder.path)) {
      return _folderSizes[folder.path]!;
    }
    _loadingFolders.add(folder.path);
    final size = await FileItem.getTotalSize(folder);
    _loadingFolders.remove(folder.path);
    if (_isDisposed) return size;
    _folderSizes[folder.path] = size;
    if (!_isDisposed) notifyListeners();
    return size;
  }

  void _sortItems(List<FileItem> items) {
    items.sort((a, b) {
      if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
      int cmp;
      switch (_sortOption) {
        case SortOption.name:
          cmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
          break;
        case SortOption.size:
          if (a.isDirectory && b.isDirectory) {
            cmp = 0;
          } else if (a.isDirectory) {
            cmp = 1;
          } else if (b.isDirectory) {
            cmp = -1;
          } else {
            cmp = a.size.compareTo(b.size);
          }
          break;
        case SortOption.date:
          cmp = a.lastModified.compareTo(b.lastModified);
          break;
        case SortOption.type:
          cmp = a.extension.compareTo(b.extension);
          break;
      }
      return _sortDir == SortDir.desc ? -cmp : cmp;
    });
  }

  void goUp() {
    if (_currentPath == '/') return;
    final parent = Directory(_currentPath).parent.path;
    loadDirectory(path: parent);
  }

  void goBack() {
    if (_historyIndex > 0) {
      _historyIndex--;
      loadDirectory(path: _history[_historyIndex], pushHistory: false);
    }
  }

  void goForward() {
    if (_historyIndex < _history.length - 1) {
      _historyIndex++;
      loadDirectory(path: _history[_historyIndex], pushHistory: false);
    }
  }

  void toggleSelection(String path) {
    if (_selectedPaths.contains(path)) {
      _selectedPaths.remove(path);
    } else {
      _selectedPaths.add(path);
    }
    if (!_isDisposed) notifyListeners();

    final item = _items.firstWhere(
      (i) => i.path == path,
      orElse: () => _items.first,
    );
    onItemSelected?.call(_selectedPaths.isEmpty ? null : item);
    notifySelectionChanged();
  }

  void enterSelectMode() {
    _selectionMode = SelectionMode.multi;
    if (!_isDisposed) notifyListeners();
  }

  void exitSelectMode() {
    _selectionMode = SelectionMode.none;
    _selectedPaths.clear();
    if (!_isDisposed) notifyListeners();
    notifySelectionChanged();
  }

  void selectAll() {
    _selectedPaths = _items.map((e) => e.path).toSet();
    if (!_isDisposed) notifyListeners();
    notifySelectionChanged();
  }

  void deselectAll() {
    _selectedPaths.clear();
    if (!_isDisposed) notifyListeners();
    notifySelectionChanged();
  }

  void toggleMarkSelection() {
    if (_selectedPaths.isEmpty) return;
    final anyUnmarked = _selectedPaths.any((p) => !_markedPaths.contains(p));
    for (final p in _selectedPaths) {
      if (anyUnmarked) {
        _markedPaths.add(p);
      } else {
        _markedPaths.remove(p);
      }
    }
    if (!_isDisposed) notifyListeners();
    notifyMarksChanged();
  }

  void toggleMarkItem(String path) {
    if (_markedPaths.contains(path)) {
      _markedPaths.remove(path);
      if (_markedPaths.isEmpty) _markMode = false;
    } else {
      _markedPaths.add(path);
    }
    if (!_isDisposed) notifyListeners();
    notifyMarksChanged();
  }

  void clearMarks() {
    if (_markedPaths.isEmpty) return;
    _markedPaths.clear();
    _markMode = false;
    if (!_isDisposed) notifyListeners();
    notifyMarksChanged();
  }

  void markAllInFolder() {
    final paths = filteredItems.map((i) => i.path);
    _markedPaths.addAll(paths);
    if (!_isDisposed) notifyListeners();
    notifyMarksChanged();
  }

  void invertMarks() {
    final paths = filteredItems.map((i) => i.path).toSet();
    for (final path in paths) {
      if (_markedPaths.contains(path)) {
        _markedPaths.remove(path);
      } else {
        _markedPaths.add(path);
      }
    }
    if (!_isDisposed) notifyListeners();
    notifyMarksChanged();
  }

  void notifyMarksChanged() {
    onMarksChanged?.call(_markedPaths.length);
  }

  void handleItemTap(
    FileItem item,
    bool isSelected, {
    required Future<void> Function(FileItem item) onOpenItem,
    required Future<void> Function(FileItem item) onShowFile,
  }) {
    if (_markMode) {
      toggleMarkItem(item.path);
    } else if (_selectionMode == SelectionMode.multi) {
      toggleSelection(item.path);
    } else if (item.isDirectory) {
      if (isSelected) {
        onOpenItem(item);
      } else {
        toggleSelection(item.path);
      }
    } else {
      onShowFile(item);
    }
  }

  Future<SelectionInfo> computeSelectionInfo() async {
    final selected = _items
        .where((i) => _selectedPaths.contains(i.path))
        .toList();
    int total = 0;
    for (final item in selected) {
      total += await FileItem.getTotalSize(item);
    }
    return SelectionInfo(
      count: _selectedPaths.length,
      totalSizeBytes: total,
      items: selected,
    );
  }

  void notifySelectionChanged() async {
    final info = await computeSelectionInfo();
    if (_isDisposed) return;
    onSelectionChanged?.call(info);
  }

  void setClipboardInfo(ClipboardInfo info) {
    onClipboardChanged?.call(info);
  }

  void startInPlaceRename() {
    if (_selectedPaths.length == 1) {
      final path = _selectedPaths.first;
      final idx = _items.indexWhere((i) => i.path == path);
      if (idx >= 0) initiateRename(idx);
    } else if (_items.isNotEmpty) {
      _selectedPaths.add(_items.first.path);
      startInPlaceRename();
    }
  }

  void initiateRename(int index) {
    _renamingIndex = index;
    final item = _items[index];
    final ext = item.isDirectory ? '' : p.extension(item.name);
    final nameWithoutExt = item.name.substring(
      0,
      item.name.length - ext.length,
    );
    renameController.text = nameWithoutExt;
    renameFocusNode.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_isDisposed) return;
      renameController.selection = TextSelection(
        baseOffset: 0,
        extentOffset: nameWithoutExt.length,
      );
    });
    if (!_isDisposed) notifyListeners();
  }

  void cancelInPlaceRename() {
    _renamingIndex = null;
    renameController.clear();
    renameFocusNode.unfocus();
    if (!_isDisposed) notifyListeners();
  }

  Future<void> finishInPlaceRename(BuildContext context) async {
    if (_renamingIndex == null) return;
    final item = _items[_renamingIndex!];
    final newName = renameController.text.trim();
    if (newName.isEmpty || newName == item.name) {
      cancelInPlaceRename();
      return;
    }
    try {
      await FileUtils.rename(item.path, newName);
      if (!_isDisposed) {
        loadDirectory();
        if (context.mounted) {
          PlacesRefreshNotification().dispatch(context);
        }
      }
    } catch (e) {
      onShowMessage?.call('Rename failed: $e', isError: true);
    }
    cancelInPlaceRename();
  }
}
