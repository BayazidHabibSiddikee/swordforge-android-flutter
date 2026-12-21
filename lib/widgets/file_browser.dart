import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

// Re-export all public types, notifiers, persistence functions, and DTOs
export 'file_browser/file_browser_types.dart';
export 'file_browser/file_browser_controller.dart' show FileBrowserController;
export 'file_browser/file_browser_app_bar.dart' show FileBrowserAppBar;
export 'file_browser/file_action_bottom_bar.dart' show FileActionBottomBar;
export 'file_browser/file_list_view.dart' show FileListView;
export 'file_browser/file_grid_view.dart' show FileGridView;
export 'file_browser/video_thumbnail.dart' show VideoThumbnail;
export 'file_browser/file_operations_service.dart' show FileOperationsService;

import '../utils/file_utils.dart' show FileItem;
import 'file_browser/file_browser_types.dart';
import 'file_browser/file_browser_controller.dart';
import 'file_browser/file_operations_service.dart';
import 'file_browser/file_browser_app_bar.dart';
import 'file_browser/file_action_bottom_bar.dart';
import 'file_browser/file_list_view.dart';
import 'file_browser/file_grid_view.dart';
import 'file_browser/file_browser_context_menu.dart';
import 'file_browser/file_browser_keyboard_handler.dart';

class FileBrowser extends StatefulWidget {
  final String initialPath;
  final ValueChanged<FileItem?> onItemSelected;
  final ValueChanged<SelectionInfo>? onSelectionChanged;
  final ValueChanged<ClipboardInfo>? onClipboardChanged;

  /// Called when the browser navigates to a new path (for breadcrumb/sidebar sync).
  final ValueChanged<String>? onPathChanged;

  /// Called when the mark count changes (for status bar indicator).
  final ValueChanged<int>? onMarksChanged;

  /// Called when the number of items in the current directory changes
  /// (for the sidebar item-count status).
  final ValueChanged<int>? onItemCountChanged;

  /// Called when the user bookmarks the current folder (toolbar star /
  /// context-menu "Bookmark This Folder"). Receives the folder path.
  final ValueChanged<String>? onBookmarkCurrentPath;

  /// Called when a folder's 'Share via LAN' context menu is selected.
  /// If provided, the parent can handle switching to the LAN tab instead of showing a modal sheet.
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
    _controller
        .onShowMessage = (msg, {bool isError = false, bool isWarning = false}) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg),
          backgroundColor: isError
              ? const Color(0xFFE06C75)
              : (isWarning ? const Color(0xFFE5C07B) : const Color(0xFF98C379)),
          duration: Duration(seconds: isError ? 4 : 3),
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
    // When the parent changes initialPath (sidebar/breadcrumb navigation),
    // navigate internally without destroying state -- preserves history.
    if (widget.initialPath != oldWidget.initialPath &&
        widget.initialPath.isNotEmpty) {
      _controller.loadDirectory(
        path: widget.initialPath,
        suppressCallback: true,
      );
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
