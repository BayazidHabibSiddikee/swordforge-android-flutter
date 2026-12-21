# FileBrowser Architectural Refactoring & Dismantling Report

**Agent**: Explorer 5.1 (`teamwork_preview_explorer`)  
**Target File**: `lib/widgets/file_browser.dart`  
**Current Size**: 4,356 lines  
**Target Directory**: `lib/widgets/file_browser/`  
**Target Final Size for `file_browser.dart`**: < 300 lines (strictly < 1,000 lines)  
**Status**: Investigation Complete — Implementation Architecture Ready  

---

## 1. Executive Summary

`lib/widgets/file_browser.dart` represents the core interface and file management engine of the SwordFM Android application. Over successive releases, it expanded into a monolithic 4,356-line God class containing:
- State management for directory browsing, navigation history, selection, persistent marks, sorting, filtering, and in-place renaming.
- Extensive file I/O operations (delete, shred, copy, cut, paste, compression, archive extraction, APK/XAPK installation, LAN sharing, Android share sheet).
- UI presentation widgets including the top toolbar, list view, grid view, column headers, rename row, video thumbnail generation, and marks action bar.
- Seven distinct dialogs and bottom sheets embedded directly within the file.
- Hardware keyboard shortcut processing.

This architectural investigation delivers a modular decomposition design that:
1. **Deconstructs the monolith** into 11 cohesive single-responsibility widget/controller/service files and 7 dialog/helper files under `lib/widgets/file_browser/`.
2. **Reduces `lib/widgets/file_browser.dart`** from 4,356 lines down to **~280 lines** (a ~93% reduction, safely below the 1,000-line requirement).
3. **Guarantees 100% backwards compatibility** for all external callers (`lib/main.dart`, `lib/screens/settings_screen.dart`, `lib/screens/search_screen.dart`, `lib/screens/file_picker_screen.dart`) and existing test suites (`test/widget_test.dart`, `test/ui_overflow_test.dart`).
4. **Eliminates unmounted `setState` crash vectors** by identifying specific unguarded async completion points and enforcing lifecycle checks across all asynchronous boundaries.

---

## 2. Caller & External Dependency Audit

Grep analysis across the entire project (`lib/` and `test/`) reveals the following active references to `file_browser.dart`:

| Caller File | Imported Symbols / Usages | Contract Requirements |
|---|---|---|
| `lib/main.dart` | `loadPersistedViewMode()`, `loadPersistedRootMode()`, `PlacesRefreshNotification`, `FileBrowser` widget | Uses `NotificationListener<PlacesRefreshNotification>` to reload home places when files are created, renamed, or deleted. Passes callbacks: `onItemSelected`, `onPathChanged`, `onItemCountChanged`, `onBookmarkCurrentPath`, `onShareViaLan`. |
| `lib/screens/settings_screen.dart` | `ViewMode`, `viewModeNotifier`, `savePersistedViewMode()`, `showHiddenNotifier`, `rootModeNotifier`, `savePersistedRootMode()` | Directly observes and mutates `viewModeNotifier`, `showHiddenNotifier`, and `rootModeNotifier`. Calls persistence functions. |
| `lib/screens/search_screen.dart` | `rootModeNotifier` | Uses `rootModeNotifier` to determine whether system folders (`/proc`, `/sys`) are searchable. |
| `lib/screens/file_picker_screen.dart` | `FileBrowser` widget | Instantiates `FileBrowser(initialPath: ..., onItemSelected: ..., onSelectionChanged: ...)`. |
| `test/widget_test.dart` | `FileBrowser` | Finds `FileBrowser` by widget type: `expect(find.byType(FileBrowser), findsOneWidget);`. |
| `test/ui_overflow_test.dart` | `FileBrowser` | Tests `FileBrowser` rendering in narrow containers (200px width), asserts `find.textContaining('alpha_folder')`, `find.textContaining('beta_dir')`, and verifies switching to grid view via `find.byIcon(Icons.view_list)`. |

### Backwards-Compatibility Invariant
`lib/widgets/file_browser.dart` **must continue to export all top-level types, enums, notifiers, persistence functions, and the `FileBrowser` widget class**. No caller imports need to change.

---

## 3. Monolith Decomposition Map

The 4,356 lines of `lib/widgets/file_browser.dart` are organized into the following extracted target modules:

```
lib/widgets/file_browser/
├── file_browser_types.dart             # Lines 41-252 (~212 LOC): Enums, Notifiers, DTOs, Persistence
├── file_browser_controller.dart        # Lines 294-584, 853-1080 (~650 LOC): State, sorting, filtering, selection, marks
├── file_operations_service.dart        # Lines 585-850, 1241-1935 (~600 LOC): I/O actions, open router, archive, clipboard
├── file_browser_app_bar.dart           # Lines 2806-3131 (~325 LOC): Top toolbar & filter popup menus
├── file_action_bottom_bar.dart         # Lines 3650-3734 (~85 LOC): Bottom marks action bar
├── file_list_view.dart                 # Lines 3280-3609 (~330 LOC): ListView.separated, headers, rename row
├── file_grid_view.dart                 # Lines 3132-3156 (~35 LOC): Adaptive GridView layout builder
├── file_grid_item.dart                 # Lines 3157-3278 (~120 LOC): Grid tile card, badges, selection indicator
├── video_thumbnail.dart                # Lines 4136-4205 (~70 LOC): VideoThumbnail widget & frame cache
├── file_browser_context_menu.dart      # Lines 2116-2420, 3736-3801 (~370 LOC): Item, background, and open-with menus
├── file_browser_keyboard_handler.dart  # Lines 1081-1224 (~145 LOC): Hardware keyboard shortcut dispatcher
└── dialogs/
    ├── batch_rename_dialog.dart        # Lines 3888-4131 (~244 LOC): BatchRenameDialog (prefix/suffix/regex/num)
    ├── folder_picker_dialog.dart       # Lines 4211-4356 (~146 LOC): FolderPickerDialog for Move To
    ├── file_properties_dialog.dart     # Lines 1936-2090 (~155 LOC): FilePropertiesDialog, chmod chips, size Future
    ├── file_qr_dialog.dart             # Lines 1450-1506 (~57 LOC): FileQrDialog with swordfm:// QR
    ├── compress_dialog.dart            # Lines 1697-1815 (~120 LOC): Compression format & options dialog
    ├── clipboard_history_dialog.dart   # Lines 3802-3881 (~80 LOC): ClipboardHistoryDialog
    └── file_browser_dialog_helpers.dart# Lines 1275-1310, 2525-2805 (~200 LOC): New folder/file, rename, delete confirm
```

### Resulting Main Entry Point
- `lib/widgets/file_browser.dart`: ~280 lines (coordinating `FileBrowser` StatefulWidget, `FileBrowserController`, and subwidgets).

---

## 4. Audit of Unmounted `setState` Crash Vectors

An exhaustive line-by-line audit of asynchronous operations in `lib/widgets/file_browser.dart` reveals several unguarded `setState()` calls after `await` or `.then()`:

1. **`_computeFolderSize` (Lines 542–550)**:
   ```dart
   final size = await FileItem.getTotalSize(folder);
   _loadingFolders.remove(folder.path);
   setState(() => _folderSizes[folder.path] = size); // CRASH: Missing `if (!mounted) return;`!
   ```
   *Flaw*: If the user navigates away or pops the browser while folder sizes are being calculated recursively, `setState` throws `FlutterError (setState() called after dispose())`.
   *Fix*: In `FileBrowserController`, guard with `if (_isDisposed) return;`. In widgets, guard with `if (!mounted) return;`.

2. **`_buildDateFilterButton` (Lines 3103–3116)**:
   ```dart
   final picked = await showDateRangePicker(...);
   if (picked != null) {
     setState(() { ... }); // CRASH: Missing `if (!mounted) return;` after await
   }
   ```
   *Flaw*: If the date picker is dismissed concurrently with screen navigation, `setState()` executes on an unmounted state.
   *Fix*: Add `if (!mounted) return;` immediately following `await showDateRangePicker(...)`.

3. **`_showGoToPathDialog` (Lines 1303–1308)**:
   ```dart
   showDialog<String>(...).then((path) {
     if (path is String && path.isNotEmpty) {
       _loadDirectory(path: path);
     }
     _focusNode.requestFocus(); // CRASH: Missing mounted check before requestFocus
   });
   ```
   *Fix*: Add `if (!mounted) return;` inside the `.then(...)` handler.

4. **`_BatchRenameDialog` Apply (Lines 4114–4124)**:
   ```dart
   for (final entry in _previewEntries) {
     await FileUtils.rename(entry.key, entry.value);
   }
   if (mounted) {
     Navigator.pop(ctx);
   }
   ```
   *Fix*: Check `if (!mounted) return;` inside the loop or ensure safety if cancelled mid-batch.

5. **`_FolderPickerDialogState._load`**:
   Uses `setState` inside synchronous catch blocks, but navigation state changes should verify `mounted`.

---

## 5. Detailed Component Specifications

### 5.1 `file_browser_types.dart`
**Purpose**: Central repository for all enums, data contracts, ValueNotifiers, and SharedPreferences persistence functions.

```dart
library file_browser_types;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../utils/file_utils.dart' show FileItem;

class PlacesRefreshNotification extends Notification {}

enum ViewMode { details, grid }
enum SortOption { name, size, date, type }
enum SortDir { asc, desc }
enum SelectionMode { none, multi }
enum FileTypeFilter { all, images, videos, audio, documents, archives, discs }
enum ArchiveFormat { zip, tar, tarGz, tarXz, tarBz2 }

final ValueNotifier<ViewMode> viewModeNotifier = ValueNotifier<ViewMode>(ViewMode.details);
final ValueNotifier<bool> showHiddenNotifier = ValueNotifier<bool>(false);
final ValueNotifier<bool> rootModeNotifier = ValueNotifier<bool>(false);

const String kViewModePref = 'swordfm_default_view';
const String kRootModePref = 'swordfm_root_mode';

Future<void> loadPersistedViewMode() async { ... }
Future<void> savePersistedViewMode(ViewMode mode) async { ... }
Future<void> loadPersistedRootMode() async { ... }
Future<void> savePersistedRootMode(bool enabled) async { ... }

const Map<FileTypeFilter, Set<String>> kTypeExtensions = { ... };

class SelectionInfo {
  final int count;
  final int totalSizeBytes;
  final List<FileItem> items;
  const SelectionInfo({required this.count, required this.totalSizeBytes, required this.items});
}

class ClipboardInfo {
  final bool hasClipboard;
  final String operation;
  final int count;
  const ClipboardInfo({required this.hasClipboard, required this.operation, required this.count});
  const ClipboardInfo.empty() : this(hasClipboard: false, operation: 'none', count: 0);
}
```

### 5.2 `file_browser_controller.dart`
**Purpose**: Dedicated `ChangeNotifier` encapsulating navigation history, folder loading, sorting, filtering, selection, marks, and in-place renaming.

- **Contract & Architecture**:
  - Extends `ChangeNotifier`.
  - Tracks `_isDisposed` flag: all async operations exit early if `_isDisposed == true`.
  - Properties:
    - `String currentPath`
    - `List<FileItem> items`
    - `bool isLoading`
    - `ViewMode viewMode`
    - `bool showHidden`
    - `SortOption sortOption`, `SortDir sortDir`
    - `SelectionMode selectionMode`
    - `Set<String> selectedPaths`, `Set<String> markedPaths`, `bool markMode`
    - `FileTypeFilter filterType`, `DateTime? dateFrom`, `DateTime? dateTo`, `bool showJunk`
    - `List<String> history`, `int historyIndex`
    - `int? renamingIndex`, `TextEditingController renameController`, `FocusNode renameFocusNode`
    - `Map<String, int> folderSizes`
  - Getters:
    - `List<FileItem> get filteredItems`: Applies junk filter, type filter, date range filter.
    - `bool get isRecursiveFilterActive`: `filterType != FileTypeFilter.all || dateFrom != null || dateTo != null`.
    - `List<String> get actionPaths`: `markedPaths.isNotEmpty ? markedPaths.toList() : selectedPaths.toList()`.
    - `bool get canGoBack => historyIndex > 0;`
    - `bool get canGoForward => historyIndex < history.length - 1;`
    - `bool get canGoUp => currentPath != '/';`
  - Public Methods:
    - `void init(String initialPath)`: subscribes to `viewModeNotifier` and `showHiddenNotifier`.
    - `Future<void> loadDirectory({String? path, bool pushHistory = true, bool suppressCallback = false})`
    - `Future<int> computeFolderSize(FileItem folder)`
    - `void sort(SortOption opt, [SortDir? dir])`
    - `void toggleSortDir()`
    - `void setFilterType(FileTypeFilter type)`
    - `void setDateRange(DateTime? from, DateTime? to)`
    - `void toggleShowJunk()`
    - `void toggleShowHidden()`
    - `void setViewMode(ViewMode mode)`
    - `void goBack()`, `void goForward()`, `void goUp()`
    - `void toggleSelection(String path)`
    - `void enterSelectMode()`, `void exitSelectMode()`, `void selectAll()`, `void deselectAll()`
    - `void toggleMarkSelection()`, `void toggleMarkItem(String path)`, `void clearMarks()`, `void markAllInFolder()`, `void invertMarks()`, `void setMarkMode(bool active)`
    - `void startInPlaceRename()`, `void initiateRename(int index)`, `void cancelInPlaceRename()`
    - `Future<void> finishInPlaceRename(BuildContext context)`
    - `Future<SelectionInfo> computeSelectionInfo()`
    - `void dispose()`: cancels listeners, disposes text controllers, sets `_isDisposed = true`.

### 5.3 `file_operations_service.dart`
**Purpose**: Orchestrates all asynchronous file operations and routing, eliminating business logic from UI widgets.

- **Public API**:
  - `Future<void> openItem(BuildContext context, FileItem item)`
  - `Future<void> showFile(BuildContext context, FileItem item)` (points check, mobile bottom sheet preview or fullscreen viewer)
  - `Future<void> openVideo(BuildContext context, FileItem item, String currentPath)`
  - `void openPdf(BuildContext context, String path)`
  - `Future<void> openAudio(BuildContext context, FileItem item, String currentPath)`
  - `Future<void> copySelected()`
  - `Future<void> cutSelected()`
  - `Future<void> pasteToCurrent(BuildContext context)`
  - `Future<void> deleteSelected(BuildContext context)`
  - `Future<void> confirmDelete(BuildContext context, FileItem item)`
  - `Future<void> sharePaths(BuildContext context, List<String> paths)`
  - `void shareFolderViaLan(BuildContext context, String path, {void Function(String)? onShareViaLan})`
  - `void showFileQrCode(BuildContext context, FileItem item)`
  - `void batchRename(BuildContext context)`
  - `Future<void> batchConvert(BuildContext context, List<String> paths)`
  - `Future<void> extractArchive(BuildContext context, String path, {bool toSubfolder = true, String? password})`
  - `Future<void> compressSelection(BuildContext context, List<String> paths)`
  - `void showProperties(BuildContext context, FileItem item)`
  - `Future<void> moveItemTo(BuildContext context, FileItem item)`
  - `Future<void> installPackage(BuildContext context, FileItem item)`
  - `void showClipboardHistory(BuildContext context)`

### 5.4 `file_browser_app_bar.dart`
**Purpose**: The top horizontal scrollable toolbar.
- **Renders**:
  - Navigation buttons: `arrow_back`, `arrow_upward`, `arrow_forward`
  - Actions (in normal mode): `create_new_folder`, `note_add`, `edit` (F2 rename)
  - Actions (in multi-select mode): `check` (Done), `delete_outline`, `copy`, `content_cut`, `edit_note` (batch rename), `archive` (compress), `transform` (convert), `share`, tune dropdown (Select/Deselect All)
  - Paste button (`content_paste`, when clipboard has items)
  - Dropdown buttons:
    - Sort button (`_buildSortButton`)
    - Type filter button (`_buildTypeFilterButton`)
    - Date filter button (`_buildDateFilterButton`)
  - Toggles: Junk files (`cleaning_services`/`auto_fix_high`), Hidden files (`visibility`/`visibility_off`)
  - Extra actions: Bookmark folder (`bookmark_add`), Folder Graph (`account_tree`), View Mode toggle (`view_list`/`grid_view`)

### 5.5 `file_action_bottom_bar.dart`
**Purpose**: Bottom marks action bar that appears when `markedPaths.isNotEmpty`.
- **Renders**:
  - Amber checkmark icon
  - Marked items count label
  - Contextual "Done" button if `markMode` is active
  - Action buttons: "Copy", "Move", "Delete", "Clear"

### 5.6 `file_list_view.dart`
**Purpose**: Responsive details list view.
- **Renders**:
  - `ListView.separated`
  - Index 0: `FileColumnHeaders` (responsive to `< 600px` screen width)
  - Index > 0:
    - Normal item row: Checkbox / spacer, Mark icon, File/Folder icon, Name (flex 4), Folder size FutureBuilder / file size (flex 2), Type (desktop only flex 1), Date Modified (flex 3).
    - In-place rename row: TextField with extension suffix when `renamingIndex == index - 1`.
  - Taps and long-presses routed to `controller` and `operations`.

### 5.7 `file_grid_view.dart`, `file_grid_item.dart`, `video_thumbnail.dart`
**Purpose**: Responsive grid presentation.
- **`file_grid_view.dart`**:
  - Uses `LayoutBuilder`: 3 columns if `< 300px`, 4 columns if `< 520px`, 6 columns otherwise.
  - Builds `GridView.builder` with 8px spacing.
- **`file_grid_item.dart`**:
  - Stack with:
    - Card container (highlighted border when selected)
    - Image thumbnail (`Image.file`), Video thumbnail (`VideoThumbnail`), or file icon
    - Item name (max 2 lines, center aligned, amber text if marked)
    - Amber checkmark in top-left if marked
    - Circular checkbox in top-right if in multi-select mode
- **`video_thumbnail.dart`**:
  - Independent StatefulWidget extracted from lines 4136–4205.
  - In-memory `static final Map<String, Uint8List?> _cache`.
  - Plays glyph overlay over generated JPEG frame.

### 5.8 `file_browser_context_menu.dart`
**Purpose**: Context menus for items, empty background space, and "Open With" submenu.
- Extracted from lines 2116–2420 and 3736–3801.
- Computes `RelativeRect` correctly from `tapPosition` and render box bounds.

### 5.9 `file_browser_keyboard_handler.dart`
**Purpose**: Hardware keyboard shortcut router.
- Handles `KeyDownEvent` inside `Focus(onKeyEvent: ...)`.
- Dispatches all desktop/hardware keys:
  - `Ctrl+C`, `Ctrl+X`, `Ctrl+V`, `Ctrl+A`, `Ctrl+L`, `Ctrl+N`, `Ctrl+H`, `Ctrl+1`, `Ctrl+2`
  - `Alt+Up`, `Alt+Left`, `Alt+Right`
  - `Space`, `F2`, `F5`, `Backspace`, `Enter`, `Delete`, `Escape`

### 5.10 Dialogs & Helpers (`dialogs/`)
- `batch_rename_dialog.dart`: Extracted `_BatchRenameDialog` (lines 3888–4131). Renamed to `BatchRenameDialog`.
- `folder_picker_dialog.dart`: Extracted `_FolderPickerDialog` (lines 4211–4356). Renamed to `FolderPickerDialog`.
- `file_properties_dialog.dart`: Extracted `_showProperties`, permissions editor, chmod quick chips, and folder size builder (lines 1936–2090).
- `file_qr_dialog.dart`: Extracted `_showFileQrCode` with `QrImageView` (lines 1450–1506).
- `compress_dialog.dart`: Extracted `_compressSelection` dialog with format choice chips (lines 1697–1815).
- `clipboard_history_dialog.dart`: Extracted `_showClipboardHistory` (lines 3802–3881).
- `file_browser_dialog_helpers.dart`: Reusable helper dialogs: `showGoToPathDialog`, `showNewFolderDialog`, `showNewFileDialog`, `confirmDeleteDialog`, `showNotEnoughPointsDialog`.

---

## 6. Target `lib/widgets/file_browser.dart` Blueprint (~280 lines)

```dart
library file_browser;

import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

// Re-export all public API symbols for 100% backwards compatibility
export 'file_browser/file_browser_types.dart';
export 'file_browser/file_browser_controller.dart' show FileBrowserController;
export 'file_browser/file_browser_app_bar.dart' show FileBrowserAppBar;
export 'file_browser/file_action_bottom_bar.dart' show FileActionBottomBar;
export 'file_browser/file_list_view.dart' show FileListView;
export 'file_browser/file_grid_view.dart' show FileGridView;

import 'file_browser/file_browser_types.dart';
import 'file_browser/file_browser_controller.dart';
import 'file_browser/file_operations_service.dart';
import 'file_browser/file_browser_app_bar.dart';
import 'file_browser/file_action_bottom_bar.dart';
import 'file_browser/file_list_view.dart';
import 'file_browser/file_grid_view.dart';
import 'file_browser/file_browser_context_menu.dart';
import 'file_browser/file_browser_keyboard_handler.dart';
import '../utils/file_utils.dart' show FileItem;

class FileBrowser extends StatefulWidget {
  final String initialPath;
  final ValueChanged<FileItem?> onItemSelected;
  final ValueChanged<SelectionInfo>? onSelectionChanged;
  final ValueChanged<ClipboardInfo>? onClipboardChanged;
  final ValueChanged<String>? onPathChanged;
  final ValueChanged<int>? onMarksChanged;
  final ValueChanged<int>? onItemCountChanged;
  final ValueChanged<String>? onBookmarkCurrentPath;
  final void Function(String path)? onShareViaLan;

  const FileBrowser({
    super.key,
    required this.initialPath,
    required this.onItemSelected,
    this.onSelectionChanged,
    this.onClipboardChanged,
    this.onPathChanged,
    this.onMarksChanged,
    this.onItemCountChanged,
    this.onBookmarkCurrentPath,
    this.onShareViaLan,
  });

  @override
  State<FileBrowser> createState() => _FileBrowserState();
}

class _FileBrowserState extends State<FileBrowser> {
  late final FileBrowserController _controller;
  late final FileOperationsService _operations;
  final FocusNode _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _controller = FileBrowserController();
    _operations = FileOperationsService(
      controller: _controller,
      onItemSelected: widget.onItemSelected,
      onShareViaLan: widget.onShareViaLan,
    );
    _controller.onPathChanged = widget.onPathChanged;
    _controller.onSelectionChanged = widget.onSelectionChanged;
    _controller.onClipboardChanged = widget.onClipboardChanged;
    _controller.onMarksChanged = widget.onMarksChanged;
    _controller.onItemCountChanged = widget.onItemCountChanged;
    _controller.onItemSelected = widget.onItemSelected;
    _controller.onShowMessage = (msg, {bool isError = false, bool isWarning = false}) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg),
          backgroundColor: isError
              ? const Color(0xFFE06C75)
              : (isWarning ? const Color(0xFFE5C07B) : const Color(0xFF98C379)),
        ),
      );
    };

    _controller.init(widget.initialPath);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void didUpdateWidget(covariant FileBrowser oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialPath != oldWidget.initialPath &&
        widget.initialPath.isNotEmpty) {
      _controller.loadDirectory(path: widget.initialPath, suppressCallback: true);
    }
  }

  @override
  void dispose() {
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _focusNode,
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent) {
          if (FileBrowserKeyboardHandler.handleKeyEvent(
            context,
            event,
            _controller,
            _operations,
          )) {
            return KeyEventResult.handled;
          }
        }
        return KeyEventResult.ignored;
      },
      child: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) {
          return Column(
            children: [
              FileBrowserAppBar(
                controller: _controller,
                operations: _operations,
                onBookmarkCurrentPath: widget.onBookmarkCurrentPath,
              ),
              if (_controller.isLoading)
                const Expanded(
                  child: Center(child: CircularProgressIndicator()),
                )
              else
                Expanded(
                  child: GestureDetector(
                    onLongPressStart: (details) {
                      FileBrowserContextMenu.showBackgroundContextMenu(
                        context,
                        _controller,
                        _operations,
                        details.globalPosition,
                        onBookmarkCurrentPath: widget.onBookmarkCurrentPath,
                      );
                    },
                    child: _controller.viewMode == ViewMode.details
                        ? FileListView(
                            controller: _controller,
                            operations: _operations,
                            onShowContextMenu: (item, pos) =>
                                FileBrowserContextMenu.showItemContextMenu(
                              context,
                              item,
                              _controller,
                              _operations,
                              pos,
                            ),
                          )
                        : FileGridView(
                            controller: _controller,
                            operations: _operations,
                            onShowContextMenu: (item, pos) =>
                                FileBrowserContextMenu.showItemContextMenu(
                              context,
                              item,
                              _controller,
                              _operations,
                              pos,
                            ),
                          ),
                  ),
                ),
              if (_controller.markedPaths.isNotEmpty)
                FileActionBottomBar(
                  controller: _controller,
                  operations: _operations,
                ),
            ],
          );
        },
      ),
    );
  }
}
```

---

## 7. Step-by-Step Implementation Roadmap for Refactoring Agent

The refactoring agent can execute this architecture in 6 safe, isolated phases:

```
Step 1: Extract file_browser_types.dart
  - Move enums, notifiers, persistence functions, DTOs into lib/widgets/file_browser/file_browser_types.dart.
  - Re-export file_browser_types.dart in lib/widgets/file_browser.dart.
  - Run `flutter test test/widget_test.dart` to verify no import breaks.

Step 2: Extract dialogs into lib/widgets/file_browser/dialogs/
  - Move BatchRenameDialog, FolderPickerDialog, FilePropertiesDialog, FileQrDialog, CompressDialog, ClipboardHistoryDialog, and helpers.
  - Import dialogs into lib/widgets/file_browser.dart.
  - Verify line count drops by ~1,200 lines immediately.

Step 3: Extract video_thumbnail.dart, file_grid_item.dart, and file_grid_view.dart
  - Extract VideoThumbnail with static frame cache.
  - Extract FileGridItem and FileGridView with adaptive LayoutBuilder columns.
  - Verify `ui_overflow_test.dart` passes.

Step 4: Extract file_list_view.dart, file_browser_app_bar.dart, and file_action_bottom_bar.dart
  - Extract FileListView with column headers and in-place rename row.
  - Extract FileBrowserAppBar with full toolbar actions and popup menus.
  - Extract FileActionBottomBar for marked items.

Step 5: Extract file_browser_controller.dart, file_operations_service.dart, and file_browser_keyboard_handler.dart
  - Extract FileBrowserController with all state, filtering, sorting, selection, marks.
  - Extract FileOperationsService with file I/O actions and routing.
  - Enforce `_isDisposed` and `context.mounted` guards on every async method.
  - Extract FileBrowserKeyboardHandler for hardware key dispatch.

Step 6: Assemble refactored lib/widgets/file_browser.dart
  - Wire FileBrowser widget using the coordinator blueprint.
  - Verify total line count is < 300 lines (target < 1,000 lines).
  - Run full test suite (`flutter test`) and verify 0 failures across all 473+ tests.
```

---

## 8. Verification & Acceptance Criteria

1. **Size Verification**:
   - `wc -l lib/widgets/file_browser.dart` must report strictly < 1,000 lines (target: ~280 lines).
   - No individual extracted file in `lib/widgets/file_browser/` exceeds 700 lines.

2. **Compile & Backward Compatibility**:
   - `lib/main.dart`, `lib/screens/settings_screen.dart`, `lib/screens/search_screen.dart`, and `lib/screens/file_picker_screen.dart` compile without modification.
   - All exported notifiers (`viewModeNotifier`, `showHiddenNotifier`, `rootModeNotifier`) maintain live synchronization.

3. **Behavioral Integrity**:
   - `PlacesRefreshNotification` is dispatched on create/rename/delete operations.
   - Responsive layout rules (grid: 3 cols <300px, 4 cols <520px, 6 cols; details: hidden columns on mobile <600px) remain identical.
   - Video and audio sibling playlists are constructed and passed to player screens.
   - Points gating (0.5 pt for view, 2 pts for archive) is strictly preserved.

4. **Safety & Zero Crashes**:
   - Every async method checking `setState()` or `ScaffoldMessenger` verifies `mounted` / `_isDisposed`.
   - Complete project test suite (473+ tests) passes with 0 failures:
     ```bash
     /home/sword/flutter/bin/flutter test
     ```
