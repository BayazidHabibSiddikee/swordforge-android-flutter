import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import '../../theme/theme.dart';
import '../../utils/file_utils.dart';
import '../../services/archive_service.dart';
import '../../services/doc_converter.dart';
import '../../services/open_with_service.dart';
import '../../screens/archive_browser_screen.dart';
import '../../screens/notepad_screen.dart';
import '../convert_dialog.dart';
import '../batch_convert_dialog.dart';
import 'file_browser_types.dart';
import 'file_browser_controller.dart';
import 'file_operations_service.dart';
import 'dialogs/file_browser_dialog_helpers.dart';

class FileBrowserContextMenu {
  /// Image extensions the batch converter can turn into PDF/TXT.
  static const _imageExts = {
    '.png', '.jpg', '.jpeg', '.webp', '.bmp', '.gif',
  };

  static bool _isImageFile(String path) =>
      _imageExts.contains(p.extension(path).toLowerCase());

  static void showItemContextMenu(
    BuildContext context,
    FileItem item,
    FileBrowserController controller,
    FileOperationsService operations, [
    Offset? tapPosition,
  ]) {
    final box = context.findRenderObject() as RenderBox?;
    final RenderBox? parentBox = box?.parent as RenderBox?;
    RelativeRect? position;
    if (tapPosition != null && parentBox != null) {
      position = RelativeRect.fromLTRB(
        tapPosition.dx,
        tapPosition.dy,
        parentBox.paintBounds.width - tapPosition.dx,
        parentBox.paintBounds.height - tapPosition.dy,
      );
    } else if (box != null && parentBox != null) {
      final offset = box.localToGlobal(Offset.zero);
      position = RelativeRect.fromLTRB(
        offset.dx,
        offset.dy,
        parentBox.paintBounds.width - offset.dx - 200,
        parentBox.paintBounds.height - offset.dy - 240,
      );
    }

    showMenu(
      context: context,
      position: position,
      items: <PopupMenuEntry<Object?>>[
        _menuItem(
          'Open',
          Icons.open_in_new,
          () => operations.openItem(context, item),
        ),
        if (!item.isDirectory)
          _menuItem(
            'Open With…',
            Icons.open_with,
            () => showOpenWithMenu(context, item, tapPosition),
          ),
        if (item.isDirectory)
          _menuItem(
            'Share via LAN…',
            Icons.wifi,
            () => operations.shareFolderViaLan(context, item.path),
          )
        else
          _menuItem(
            'Share…',
            Icons.share,
            () => operations.sharePaths(context, [item.path]),
          ),
        if (!item.isDirectory)
          _menuItem(
            'Show QR Code',
            Icons.qr_code,
            () => operations.showFileQrCode(context, item),
          ),
        const PopupMenuDivider(),
        _menuItem('Copy', Icons.copy, () {
          FileUtils.setClipboard(item.path, 'copy');
          controller.setClipboardInfo(
            const ClipboardInfo(
              hasClipboard: true,
              operation: 'copy',
              count: 1,
            ),
          );
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Copied: ${item.name}'),
              backgroundColor: OneDarkColors.cyan,
            ),
          );
        }),
        _menuItem('Cut', Icons.content_cut, () {
          FileUtils.setClipboard(item.path, 'cut');
          controller.setClipboardInfo(
            const ClipboardInfo(hasClipboard: true, operation: 'cut', count: 1),
          );
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Cut: ${item.name}'),
              backgroundColor: OneDarkColors.amber,
            ),
          );
        }),
        if (FileUtils.hasClipboard)
          _menuItem('Paste here', Icons.content_paste, () async {
            final destDir = item.isDirectory ? item.path : p.dirname(item.path);
            try {
              await FileUtils.paste(destDir);
              if (context.mounted) {
                controller.setClipboardInfo(
                  FileUtils.hasClipboard
                      ? ClipboardInfo(
                          hasClipboard: true,
                          operation: FileUtils.clipboardOperation ?? 'copy',
                          count: FileUtils.clipboardCount,
                        )
                      : const ClipboardInfo.empty(),
                );
                controller.loadDirectory();
              }
            } catch (e) {
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: const Text("Couldn't paste file"),
                    backgroundColor: OneDarkColors.red,
                  ),
                );
              }
            }
          }),
        const PopupMenuDivider(),
        if (controller.markedPaths.contains(item.path))
          _menuItem(
            'Unmark',
            Icons.check_circle,
            () => controller.toggleMarkItem(item.path),
          )
        else
          _menuItem('Mark', Icons.check_circle_outline, () {
            controller.setMarkMode(true);
            controller.toggleMarkItem(item.path);
          }),
        _menuItem(
          'Mark all in folder',
          Icons.done_all,
          controller.markAllInFolder,
        ),
        _menuItem('Invert marks in folder', Icons.flip, controller.invertMarks),
        if (controller.markedPaths.isNotEmpty)
          _menuItem(
            'Clear ${controller.markedPaths.length} marks',
            Icons.clear_all,
            controller.clearMarks,
          ),
        if (controller.markedPaths.length > 1)
          _menuItem(
            'Batch Rename (${controller.markedPaths.length})',
            Icons.drive_file_rename_outline,
            () => operations.batchRename(context),
          ),
        const PopupMenuDivider(),
        _menuItem(
          'Move to…',
          Icons.drive_file_move,
          () => operations.moveItemTo(context, item),
        ),
        _menuItem(
          'Rename',
          Icons.edit,
          () => FileBrowserDialogHelpers.showRenameDialog(
            context,
            item,
            onRename: (newName) async {
              try {
                await FileUtils.rename(item.path, newName);
                controller.loadDirectory();
                if (context.mounted) {
                  PlacesRefreshNotification().dispatch(context);
                }
              } catch (e) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('Rename failed: $e'),
                      backgroundColor: OneDarkColors.red,
                    ),
                  );
                }
              }
            },
          ),
        ),
        _menuItem(
          'Delete',
          Icons.delete,
          () => operations.confirmDeleteItem(context, item),
        ),
        if (ArchiveService.isArchive(item.path)) ...[
          _menuItem('Browse Archive…', Icons.folder_special, () {
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => ArchiveBrowserScreen(archivePath: item.path),
              ),
            );
          }),
          _menuItem(
            'Extract Here',
            Icons.folder_open,
            () => operations.extractArchive(
              context,
              item.path,
              toSubfolder: false,
            ),
          ),
          _menuItem(
            'Extract to Subfolder…',
            Icons.create_new_folder,
            () => operations.extractArchive(
              context,
              item.path,
              toSubfolder: true,
            ),
          ),
        ],
        _menuItem(
          'Compress…',
          Icons.archive,
          () => operations.compressSelection(context, [item.path]),
        ),
        if (item.extension == '.apk' || item.extension == '.xapk')
          _menuItem(
            'Install',
            Icons.system_update_alt,
            () => operations.installPackage(context, item),
          ),
        const PopupMenuDivider(),
        if (DocConverter.canConvert(item.path))
          _menuItem('Convert…', Icons.transform, () {
            showDialog<void>(
              context: context,
              builder: (_) => ConvertDialog(filePath: item.path),
            );
          }),
        if (_isImageFile(item.path))
          _menuItem('Convert…', Icons.transform, () {
            showDialog<void>(
              context: context,
              builder: (_) => BatchConvertDialog(filePaths: [item.path]),
            );
          }),
        _menuItem(
          'Properties',
          Icons.info_outline,
          () => operations.showProperties(context, item),
        ),
      ],
    );
  }

  static void showBackgroundContextMenu(
    BuildContext context,
    FileBrowserController controller,
    FileOperationsService operations,
    Offset position, {
    ValueChanged<String>? onBookmarkCurrentPath,
  }) {
    final box = context.findRenderObject() as RenderBox?;
    final RenderBox? parentBox = box?.parent as RenderBox?;
    if (box == null || parentBox == null) return;
    final offset = box.localToGlobal(Offset.zero);
    if (position.dy < offset.dy + box.size.height * 0.8) return;

    showMenu(
      context: context,
      position: RelativeRect.fromLTRB(
        position.dx,
        position.dy,
        parentBox.paintBounds.width - position.dx,
        parentBox.paintBounds.height - position.dy,
      ),
      items: <PopupMenuEntry<Object?>>[
        _menuItem(
          'Bookmark This Folder',
          Icons.bookmark_add,
          () => onBookmarkCurrentPath?.call(controller.currentPath),
        ),
        const PopupMenuDivider(),
        _menuItem(
          'New Folder',
          Icons.create_new_folder,
          () => FileBrowserDialogHelpers.showNewFolderDialog(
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
        ),
        _menuItem(
          'New File',
          Icons.note_add,
          () => FileBrowserDialogHelpers.showNewFileDialog(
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
                      content: const Text(
                        'Create file failed -- try again later',
                      ),
                      backgroundColor: OneDarkColors.red,
                    ),
                  );
                }
              }
            },
          ),
        ),
        _menuItem('New Note', Icons.sticky_note_2, () {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => const NotepadScreen(filePath: null),
            ),
          );
        }),
        const PopupMenuDivider(),
        if (FileUtils.hasClipboard)
          _menuItem(
            'Paste',
            Icons.content_paste,
            () => operations.pasteToCurrent(context),
          ),
        if (FileUtils.clipboardHistory.isNotEmpty)
          _menuItem(
            'Clipboard History',
            Icons.history,
            () => operations.showClipboardHistory(context),
          ),
        _menuItem('Select All', Icons.select_all, controller.selectAll),
        _menuItem('Refresh', Icons.refresh, controller.loadDirectory),
      ],
    );
  }

  static void showOpenWithMenu(
    BuildContext context,
    FileItem item, [
    Offset? tapPosition,
  ]) {
    final box = context.findRenderObject() as RenderBox?;
    final RenderBox? parentBox = box?.parent as RenderBox?;
    if (box == null || parentBox == null) return;
    RelativeRect? position;
    if (tapPosition != null) {
      position = RelativeRect.fromLTRB(
        tapPosition.dx,
        tapPosition.dy,
        parentBox.paintBounds.width - tapPosition.dx,
        parentBox.paintBounds.height - tapPosition.dy,
      );
    } else {
      final offset = box.localToGlobal(Offset.zero);
      position = RelativeRect.fromLTRB(
        offset.dx,
        offset.dy,
        parentBox.paintBounds.width - offset.dx - 200,
        parentBox.paintBounds.height - offset.dy - 240,
      );
    }

    final entries = <PopupMenuEntry<String>>[
      PopupMenuItem(
        value: 'default',
        child: Row(
          children: [
            Icon(Icons.open_in_new, size: 16, color: OneDarkColors.fg),
            const SizedBox(width: 8),
            const Text('Open with default app'),
          ],
        ),
      ),
      PopupMenuItem(
        value: 'chooser',
        child: Row(
          children: [
            Icon(Icons.apps, size: 16, color: OneDarkColors.fg),
            const SizedBox(width: 8),
            const Text('Choose another app…'),
          ],
        ),
      ),
      const PopupMenuDivider(),
      PopupMenuItem(
        value: 'copy',
        child: Row(
          children: [
            Icon(Icons.copy, size: 16, color: OneDarkColors.fg),
            const SizedBox(width: 8),
            const Text('Copy file path'),
          ],
        ),
      ),
    ];

    showMenu<String>(context: context, position: position, items: entries).then(
      (value) async {
        if (value == null || !context.mounted) return;
        switch (value) {
          case 'default':
            try {
              await OpenWithService.openDefault(item.path);
            } catch (e) {
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('Cannot open: $e'),
                    backgroundColor: OneDarkColors.red,
                  ),
                );
              }
            }
            break;
          case 'chooser':
            try {
              await OpenWithService.openWithChooser(item.path);
            } catch (e) {
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('Cannot open: $e'),
                    backgroundColor: OneDarkColors.red,
                  ),
                );
              }
            }
            break;
          case 'copy':
            await Clipboard.setData(ClipboardData(text: item.path));
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: const Text('Path copied'),
                backgroundColor: OneDarkColors.green,
              ),
            );
            break;
        }
      },
    );
  }

  static PopupMenuItem<Object?> _menuItem(
    String title,
    IconData icon,
    VoidCallback onTap,
  ) {
    return PopupMenuItem<Object?>(
      onTap: onTap,
      child: Row(
        children: [
          Icon(icon, size: 18, color: OneDarkColors.fg),
          const SizedBox(width: 12),
          Text(title, style: TextStyle(color: OneDarkColors.fg)),
        ],
      ),
    );
  }
}
