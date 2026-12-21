import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../../theme/theme.dart';
import '../../utils/file_utils.dart' show FileUtils;
import '../../screens/folder_graph_screen.dart';
import 'file_browser_types.dart';
import 'file_browser_controller.dart';
import 'file_operations_service.dart';
import 'dialogs/file_browser_dialog_helpers.dart';

class FileBrowserAppBar extends StatelessWidget {
  final FileBrowserController controller;
  final FileOperationsService operations;
  final ValueChanged<String>? onBookmarkCurrentPath;

  const FileBrowserAppBar({
    super.key,
    required this.controller,
    required this.operations,
    this.onBookmarkCurrentPath,
  });

  @override
  Widget build(BuildContext context) {
    final inSelectMode = controller.selectionMode == SelectionMode.multi || controller.markMode;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      decoration: BoxDecoration(
        color: OneDarkColors.bgDark,
        border: const Border(bottom: BorderSide(color: Color(0xFF282C34), width: 1)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          // Left Group: Navigation & File Creation
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (inSelectMode) ...[
                IconButton(
                  icon: Icon(Icons.close, color: OneDarkColors.red),
                  onPressed: () {
                    controller.exitSelectMode();
                    controller.setMarkMode(false);
                    controller.clearMarks();
                  },
                  tooltip: 'Cancel',
                ),
                Text(
                  '${controller.selectedPaths.length + controller.markedPaths.length}',
                  style: TextStyle(color: OneDarkColors.fg, fontWeight: FontWeight.bold),
                ),
                const SizedBox(width: 8),
              ] else ...[
                IconButton(
                  icon: Icon(
                    Icons.arrow_back,
                    color: controller.canGoBack ? OneDarkColors.fg : OneDarkColors.fgDim.withValues(alpha: 0.4),
                  ),
                  onPressed: controller.canGoBack ? controller.goBack : null,
                  tooltip: 'Back',
                ),
                IconButton(
                  icon: Icon(
                    Icons.arrow_upward,
                    color: controller.canGoUp ? OneDarkColors.fg : OneDarkColors.fgDim.withValues(alpha: 0.4),
                  ),
                  onPressed: controller.canGoUp ? controller.goUp : null,
                  tooltip: 'Go up one level',
                ),
                IconButton(
                  icon: Icon(Icons.create_new_folder, color: OneDarkColors.cyan),
                  onPressed: () => FileBrowserDialogHelpers.showNewFolderDialog(
                    context,
                    controller.currentPath,
                    onCreate: (name) async {
                      try {
                        await FileUtils.createDirectory(
                          p.join(controller.currentPath, name),
                        );
                        controller.loadDirectory();
                        if (context.mounted) {
                          PlacesRefreshNotification().dispatch(context);
                        }
                      } catch (_) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: const Text(
                                'Create folder failed -- try again later',
                              ),
                              backgroundColor: OneDarkColors.red,
                            ),
                          );
                        }
                      }
                    },
                  ),
                  tooltip: 'New Folder',
                ),
                if (FileUtils.hasClipboard)
                  IconButton(
                    icon: Icon(Icons.content_paste, color: OneDarkColors.green),
                    onPressed: () => operations.pasteToCurrent(context),
                    tooltip: 'Paste',
                  ),
              ],
            ],
          ),

          // Right Group: Tools & Overflow
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              reverse: !inSelectMode, // aligns to the right normally, but starts at 0 in select mode
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
              if (!inSelectMode) ...[
                IconButton(
                  icon: Icon(Icons.checklist, color: OneDarkColors.fgDim),
                  onPressed: () => controller.setMarkMode(true),
                  tooltip: 'Mark Items',
                ),
                _buildMoreMenu(context),
            ] else ...[
              IconButton(
                icon: Icon(Icons.check, color: OneDarkColors.green),
                onPressed: () {
                  controller.exitSelectMode();
                  controller.setMarkMode(false);
                },
                tooltip: 'Done',
              ),
              IconButton(
                icon: Icon(Icons.select_all, color: OneDarkColors.cyan),
                onPressed: controller.selectAll,
                tooltip: 'Select All',
              ),
              IconButton(
                icon: Icon(Icons.delete_outline, color: OneDarkColors.red),
                onPressed: () => operations.deleteSelected(context),
                tooltip: 'Delete selected',
              ),
              IconButton(
                icon: Icon(Icons.copy, color: OneDarkColors.cyan),
                onPressed: () => operations.copySelected(context),
                tooltip: 'Copy selected',
              ),
              IconButton(
                icon: Icon(Icons.content_cut, color: OneDarkColors.amber),
                onPressed: () => operations.cutSelected(context),
                tooltip: 'Cut selected',
              ),
              IconButton(
                icon: Icon(Icons.edit_note, color: OneDarkColors.cyan),
                onPressed: () => operations.batchRename(context),
                tooltip: 'Batch rename',
              ),
              IconButton(
                icon: Icon(Icons.archive, color: OneDarkColors.green),
                onPressed: () => operations.compressSelection(
                  context,
                  controller.actionPaths,
                ),
                tooltip: 'Compress…',
              ),
              IconButton(
                icon: Icon(Icons.transform, color: OneDarkColors.cyan),
                onPressed: () =>
                    operations.batchConvert(context, controller.actionPaths),
                tooltip: 'Convert…',
              ),
              IconButton(
                icon: Icon(Icons.share, color: OneDarkColors.cyan),
                onPressed: () =>
                    operations.sharePaths(context, controller.actionPaths),
                tooltip: 'Share…',
              ),
            ],
          ],
        ),
      ),
    ),
      ],
    ),
  );
  }

  void _showSortDialog(BuildContext context) {
    const icons = {
      SortOption.name: Icons.sort_by_alpha,
      SortOption.size: Icons.data_usage,
      SortOption.date: Icons.calendar_today,
      SortOption.type: Icons.category,
    };
    const labels = {
      SortOption.name: 'Name',
      SortOption.size: 'Size',
      SortOption.date: 'Date Modified',
      SortOption.type: 'File Type',
    };
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: OneDarkColors.bgDark,
        title: Text('Sort by', style: TextStyle(color: OneDarkColors.fg, fontSize: 16)),
        contentPadding: const EdgeInsets.symmetric(vertical: 8),
        content: Material(
          color: Colors.transparent,
          child: Column(
            mainAxisSize: MainAxisSize.min,
          children: SortOption.values.map((opt) {
            final isSelected = controller.sortOption == opt;
            return ListTile(
              leading: Icon(
                icons[opt],
                color: isSelected ? OneDarkColors.cyan : OneDarkColors.fgDim,
              ),
              title: Text(
                labels[opt]!,
                style: TextStyle(
                  color: isSelected ? OneDarkColors.cyan : OneDarkColors.fg,
                  fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
                ),
              ),
              trailing: isSelected
                  ? Icon(
                      controller.sortDir == SortDir.asc
                          ? Icons.arrow_upward
                          : Icons.arrow_downward,
                      color: OneDarkColors.cyan,
                    )
                  : null,
              onTap: () {
                if (controller.sortOption == opt) {
                  controller.toggleSortDir();
                } else {
                  controller.setSortOption(opt);
                }
                Navigator.pop(ctx);
              },
            );
          }).toList(),
        ),
      ),
    ),
  );
}

  Widget _buildMoreMenu(BuildContext context) {
    return PopupMenuButton<String>(
      icon: Icon(Icons.more_vert, color: OneDarkColors.fgDim),
      color: OneDarkColors.bgDark,
      tooltip: 'More options',
      onSelected: (val) async {
        switch (val) {
          case 'refresh':
            controller.loadDirectory();
            break;
          case 'new_file':
            FileBrowserDialogHelpers.showNewFileDialog(
              context,
              controller.currentPath,
              onCreate: (name) async {
                try {
                  await File(p.join(controller.currentPath, name)).create();
                  controller.loadDirectory();
                  if (context.mounted) {
                    PlacesRefreshNotification().dispatch(context);
                  }
                } catch (_) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: const Text('Create file failed -- try again later'),
                        backgroundColor: OneDarkColors.red,
                      ),
                    );
                  }
                }
              },
            );
            break;
          case 'sort':
            _showSortDialog(context);
            break;
          case 'view_mode':
            controller.setViewMode(
              controller.viewMode == ViewMode.details ? ViewMode.grid : ViewMode.details,
            );
            break;
          case 'rename':
            controller.startInPlaceRename();
            break;
          case 'type_filter':
            _showTypeFilterDialog(context);
            break;
          case 'date_filter':
            final now = DateTime.now();
            final picked = await showDateRangePicker(
              context: context,
              firstDate: DateTime(2000),
              lastDate: now,
              initialDateRange: controller.dateFrom != null && controller.dateTo != null
                  ? DateTimeRange(start: controller.dateFrom!, end: controller.dateTo!)
                  : null,
            );
            if (context.mounted && picked != null) {
              controller.setDateRange(picked.start, picked.end);
            }
            break;
          case 'clear_date':
            controller.setDateRange(null, null);
            break;
          case 'hidden':
            controller.toggleShowHidden();
            break;
          case 'junk':
            controller.toggleShowJunk();
            break;
          case 'bookmark':
            onBookmarkCurrentPath?.call(controller.currentPath);
            break;
          case 'graph':
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => FolderGraphScreen(startPath: controller.currentPath),
              ),
            );
            break;
          case 'copy_path':
            await Clipboard.setData(ClipboardData(text: controller.currentPath));
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('Path copied: ${controller.currentPath}'),
                  duration: const Duration(seconds: 2),
                ),
              );
            }
            break;
        }
      },
      itemBuilder: (_) => [
        PopupMenuItem(
          value: 'refresh',
          child: Row(
            children: [
              Icon(Icons.refresh, size: 16, color: OneDarkColors.cyan),
              const SizedBox(width: 8),
              Expanded(
                child: Text('Refresh',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: OneDarkColors.fg)),
              ),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'new_file',
          child: Row(
            children: [
              Icon(Icons.note_add, size: 16, color: OneDarkColors.cyan),
              const SizedBox(width: 8),
              Expanded(
                child: Text('New File',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: OneDarkColors.fg)),
              ),
            ],
          ),
        ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: 'sort',
          child: Row(
            children: [
              Icon(Icons.sort, size: 16, color: OneDarkColors.cyan),
              const SizedBox(width: 8),
              Expanded(
                child: Text('Sort by...',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: OneDarkColors.fg)),
              ),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'view_mode',
          child: Row(
            children: [
              Icon(
                controller.viewMode == ViewMode.details ? Icons.grid_view : Icons.view_list,
                size: 16,
                color: OneDarkColors.cyan,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  controller.viewMode == ViewMode.details ? 'Grid View' : 'List View',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: OneDarkColors.fg),
                ),
              ),
            ],
          ),
        ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: 'rename',
          child: Row(
            children: [
              Icon(Icons.edit, size: 16, color: OneDarkColors.cyan),
              const SizedBox(width: 8),
              Expanded(
                child: Text('Rename',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: OneDarkColors.fg)),
              ),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'type_filter',
          child: Row(
            children: [
              Icon(Icons.filter_list, size: 16, color: OneDarkColors.cyan),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Filter by Type',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: OneDarkColors.fg),
                ),
              ),
            ],
          ),
        ),
        PopupMenuItem(
          value: controller.dateFrom != null ? 'clear_date' : 'date_filter',
          child: Row(
            children: [
              Icon(Icons.calendar_month, size: 16, color: OneDarkColors.cyan),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  controller.dateFrom != null ? 'Clear date filter' : 'Filter by date…',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: OneDarkColors.fg),
                ),
              ),
            ],
          ),
        ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: 'hidden',
          child: Row(
            children: [
              Icon(
                controller.showHidden ? Icons.visibility : Icons.visibility_off,
                size: 16,
                color: controller.showHidden ? OneDarkColors.cyan : OneDarkColors.fgDim,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  controller.showHidden ? 'Hide hidden files' : 'Show hidden files',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: OneDarkColors.fg),
                ),
              ),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'junk',
          child: Row(
            children: [
              Icon(
                controller.showJunk ? Icons.cleaning_services : Icons.auto_fix_high,
                size: 16,
                color: controller.showJunk ? OneDarkColors.amber : OneDarkColors.fgDim,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  controller.showJunk ? 'Hide junk files' : 'Show junk files',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: OneDarkColors.fg),
                ),
              ),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'bookmark',
          child: Row(
            children: [
              Icon(Icons.bookmark_add, size: 16, color: OneDarkColors.amber),
              const SizedBox(width: 8),
              Expanded(
                child: Text('Bookmark folder',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: OneDarkColors.fg)),
              ),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'graph',
          child: Row(
            children: [
              Icon(Icons.account_tree, size: 16, color: OneDarkColors.cyan),
              const SizedBox(width: 8),
              Expanded(
                child: Text('Folder graph',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: OneDarkColors.fg)),
              ),
            ],
          ),
        ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: 'copy_path',
          child: Row(
            children: [
              Icon(Icons.copy, size: 16, color: OneDarkColors.fgDim),
              const SizedBox(width: 8),
              Expanded(
                child: Text('Copy path',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: OneDarkColors.fg)),
              ),
            ],
          ),
        ),
      ],
    );
  }

  void _showTypeFilterDialog(BuildContext context) {
    const labels = {
      FileTypeFilter.all: 'All Types',
      FileTypeFilter.images: 'Images',
      FileTypeFilter.videos: 'Videos',
      FileTypeFilter.audio: 'Audio',
      FileTypeFilter.documents: 'Documents',
      FileTypeFilter.archives: 'Archives',
      FileTypeFilter.discs: 'Discs/ISO',
    };
    const icons = {
      FileTypeFilter.all: Icons.filter_list,
      FileTypeFilter.images: Icons.image,
      FileTypeFilter.videos: Icons.movie,
      FileTypeFilter.audio: Icons.music_note,
      FileTypeFilter.documents: Icons.description,
      FileTypeFilter.archives: Icons.archive,
      FileTypeFilter.discs: Icons.storage,
    };

    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: OneDarkColors.bgDark,
        title: Text('Filter by File Type', style: TextStyle(color: OneDarkColors.fg)),
        content: Material(
          color: Colors.transparent,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: FileTypeFilter.values.map((t) {
              final isSelected = controller.filterType == t;
              return ListTile(
                leading: Icon(icons[t], color: isSelected ? OneDarkColors.cyan : OneDarkColors.fgDim),
                title: Text(
                  labels[t]!,
                  style: TextStyle(
                    color: isSelected ? OneDarkColors.cyan : OneDarkColors.fg,
                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
                  ),
                ),
                trailing: isSelected ? Icon(Icons.check, color: OneDarkColors.cyan, size: 18) : null,
                onTap: () {
                  controller.setFilterType(t);
                  Navigator.pop(ctx);
                },
              );
            }).toList(),
          ),
        ),
      ),
    );
  }
}
