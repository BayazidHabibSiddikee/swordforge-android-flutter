import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../../theme/theme.dart';
import '../../utils/file_utils.dart' show FileItem, FileUtils;
import '../../utils/constants.dart' show AppPaths;
import '../../services/file_open_router.dart';
import '../../services/widget_service.dart';
import '../../services/open_with_service.dart';
import '../../services/share_service.dart';
import '../../services/doc_converter.dart';
import '../../services/archive_service.dart';
import '../../services/installer_service.dart';
import '../../services/points_service.dart';
import '../../screens/video_player_screen.dart';
import '../../screens/image_viewer_screen.dart';
import '../../screens/pdf_reader_screen.dart';
import '../../screens/docx_reader_screen.dart';
import '../../screens/music_player_screen.dart';
import '../../screens/notepad_screen.dart';
import '../../screens/text_reader_screen.dart';
import '../../screens/epub_reader_screen.dart';
import '../../screens/cbz_reader_screen.dart';
import '../../screens/pptx_viewer_screen.dart';
import '../../screens/spreadsheet_viewer_screen.dart';
import '../../screens/lan_screen.dart';
import '../archive_password_prompt.dart';
import '../batch_convert_dialog.dart';
import '../preview_panel.dart';
import 'file_browser_types.dart';
import 'file_browser_controller.dart';
import 'dialogs/batch_rename_dialog.dart';
import 'dialogs/folder_picker_dialog.dart';
import 'dialogs/file_properties_dialog.dart';
import 'dialogs/file_qr_dialog.dart';
import 'dialogs/compress_dialog.dart';
import 'dialogs/clipboard_history_dialog.dart';
import 'dialogs/file_browser_dialog_helpers.dart';

class FileOperationsService {
  final FileBrowserController controller;
  final ValueChanged<FileItem?> onItemSelected;
  final void Function(String path)? onShareViaLan;

  const FileOperationsService({
    required this.controller,
    required this.onItemSelected,
    this.onShareViaLan,
  });

  Future<void> openItem(BuildContext context, FileItem item) async {
    if (item.isDirectory) {
      controller.loadDirectory(path: item.path);
    } else {
      onItemSelected(item);

      final target = FileOpenRouter.resolve(
        item.path,
        source: FileOpenSource.browse,
      );
      switch (target.type) {
        case FileOpenTargetType.video:
          if (!context.mounted) return;
          await openVideo(context, item);
          return;
        case FileOpenTargetType.audio:
          if (!context.mounted) return;
          await openAudio(context, item);
          return;
        case FileOpenTargetType.text:
          if (!context.mounted) return;
          // .md/.html render with the format-aware reader; the Notepad
          // editor is still available from the reader's edit action.
          final lower = item.path.toLowerCase();
          final isRichText = lower.endsWith('.md') ||
              lower.endsWith('.markdown') ||
              lower.endsWith('.html') ||
              lower.endsWith('.htm');
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => isRichText
                  ? TextReaderScreen(filePath: item.path)
                  : NotepadScreen(filePath: item.path),
            ),
          );
          return;
        case FileOpenTargetType.pdf:
          if (!context.mounted) return;
          openPdf(context, item.path);
          return;
        case FileOpenTargetType.docx:
          if (!context.mounted) return;
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => DocxReaderScreen(filePath: item.path),
            ),
          );
          WidgetService.addRecentFile(item.path);
          return;
        case FileOpenTargetType.image:
          if (!context.mounted) return;
          await _openImageViewer(context, item.path);
          WidgetService.addRecentFile(item.path);
          return;
        case FileOpenTargetType.epub:
          if (!context.mounted) return;
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => EpubReaderScreen(filePath: item.path),
            ),
          );
          WidgetService.addRecentFile(item.path);
          return;
        case FileOpenTargetType.comicBook:
          if (!context.mounted) return;
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => CbzReaderScreen(filePath: item.path),
            ),
          );
          WidgetService.addRecentFile(item.path);
          return;
        case FileOpenTargetType.spreadsheet:
          if (!context.mounted) return;
          await Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => SpreadsheetViewerScreen(filePath: item.path),
            ),
          );
          WidgetService.addRecentFile(item.path);
          return;
        case FileOpenTargetType.archive:
        case FileOpenTargetType.external:
        default:
          break;
      }
      try {
        await OpenWithService.openDefault(item.path);
      } catch (e) {
        if (context.mounted) {
          _openFailed(context, e);
        }
      }
      WidgetService.addRecentFile(item.path);
    }
  }

  Future<void> showFile(BuildContext context, FileItem item) async {
    onItemSelected(item);
    final target = FileOpenRouter.resolve(
      item.path,
      source: FileOpenSource.browse,
    );
    if (target.type == FileOpenTargetType.video) {
      if (!context.mounted) return;
      await openVideo(context, item);
      return;
    }
    if (target.type == FileOpenTargetType.audio) {
      if (!context.mounted) return;
      await openAudio(context, item);
      return;
    }
    if (!context.mounted) return;
    if (MediaQuery.of(context).size.width < 600) {
      switch (target.type) {
        case FileOpenTargetType.pdf:
          openPdf(context, item.path);
          return;
        case FileOpenTargetType.docx:
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => DocxReaderScreen(filePath: item.path),
            ),
          );
          return;
        case FileOpenTargetType.image:
          await _openImageViewer(context, item.path);
          return;
        case FileOpenTargetType.epub:
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => EpubReaderScreen(filePath: item.path),
            ),
          );
          return;
        case FileOpenTargetType.comicBook:
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => CbzReaderScreen(filePath: item.path),
            ),
          );
          return;
        case FileOpenTargetType.spreadsheet:
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => SpreadsheetViewerScreen(filePath: item.path),
            ),
          );
          return;
        case FileOpenTargetType.text:
          // Align the tap with the "Open" menu + recents—notepad behaviour;
          // .md/.html go to the format-aware reader like the browse tap.
          final lower = item.path.toLowerCase();
          final isRichText = lower.endsWith('.md') ||
              lower.endsWith('.markdown') ||
              lower.endsWith('.html') ||
              lower.endsWith('.htm');
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => isRichText
                  ? TextReaderScreen(filePath: item.path)
                  : NotepadScreen(filePath: item.path),
            ),
          );
          return;
        case FileOpenTargetType.pptx:
          // Align the tap with the "Open" menu + recents slide viewer.
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => PptxViewerScreen(filePath: item.path),
            ),
          );
          return;
        default:
          break;
      }
      if (!context.mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        backgroundColor: Colors.transparent,
        isScrollControlled: true,
        builder: (sheetContext) => DraggableScrollableSheet(
          initialChildSize: 0.6,
          minChildSize: 0.35,
          maxChildSize: 1.0,
          builder: (sheetContext, scrollController) => Container(
            decoration: BoxDecoration(
              color: OneDarkColors.bgDark,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(16),
              ),
            ),
            child: Column(
              children: [
                Container(
                  margin: const EdgeInsets.symmetric(vertical: 8),
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: OneDarkColors.fgDim,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Expanded(
                  child: PreviewPanel(
                    item: item,
                    width: double.infinity,
                    onClose: () => Navigator.pop(sheetContext),
                    onSwipe: () {
                      Navigator.pop(sheetContext);
                      openItem(context, item);
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
  }

  Future<void> openVideo(BuildContext context, FileItem item) async {
    final siblings = <String>[];
    try {
      final items = await FileUtils.listDirectory(controller.currentPath);
      for (final it in items) {
        if (FileOpenRouter.resolve(
              it.path,
              source: FileOpenSource.browse,
            ).type ==
            FileOpenTargetType.video) {
          siblings.add(it.path);
        }
      }
    } catch (_) {}
    final index = siblings.indexOf(item.path);
    if (!context.mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => VideoPlayerScreen(
          filePath: item.path,
          playlist: siblings,
          initialIndex: index < 0 ? 0 : index,
        ),
      ),
    );
  }

  void openPdf(BuildContext context, String path) {
    Navigator.of(
      context,
    ).push(PageRouteBuilder(
      pageBuilder: (context, animation, secondaryAnimation) => PdfReaderScreen(filePath: path),
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        return FadeTransition(opacity: animation, child: child);
      },
    ));
  }

  Future<void> openAudio(BuildContext context, FileItem item) async {
    final siblings = <String>[];
    try {
      final items = await FileUtils.listDirectory(controller.currentPath);
      for (final it in items) {
        if (FileOpenRouter.resolve(
              it.path,
              source: FileOpenSource.browse,
            ).type ==
            FileOpenTargetType.audio) {
          siblings.add(it.path);
        }
      }
    } catch (_) {}
    final index = siblings.indexOf(item.path);
    if (!context.mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MusicPlayerScreen(
          filePath: item.path,
          playlist: siblings,
          initialIndex: index < 0 ? 0 : index,
        ),
      ),
    );
  }

  void copySelected(BuildContext context) {
    final paths = controller.actionPaths;
    FileUtils.setClipboardMultiple(paths, 'copy');
    controller.setClipboardInfo(
      ClipboardInfo(hasClipboard: true, operation: 'copy', count: paths.length),
    );
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('${paths.length} item(s) copied'),
        backgroundColor: OneDarkColors.cyan,
      ),
    );
  }

  void cutSelected(BuildContext context) {
    final paths = controller.actionPaths;
    FileUtils.setClipboardMultiple(paths, 'cut');
    controller.setClipboardInfo(
      ClipboardInfo(hasClipboard: true, operation: 'cut', count: paths.length),
    );
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('${paths.length} item(s) cut'),
        backgroundColor: OneDarkColors.amber,
      ),
    );
  }

  Future<void> pasteToCurrent(BuildContext context) async {
    if (!FileUtils.hasClipboard) return;
    try {
      await FileUtils.paste(controller.currentPath);
      if (!context.mounted) return;
      controller.setClipboardInfo(
        FileUtils.hasClipboard
            ? ClipboardInfo(
                hasClipboard: true,
                operation: FileUtils.clipboardOperation ?? 'copy',
                count: FileUtils.clipboardCount,
              )
            : const ClipboardInfo.empty(),
      );
      controller.clearMarks();
      controller.loadDirectory();
    } catch (e) {
      if (!context.mounted) return;
      final msg = e.toString().contains('Permission denied')
          ? 'Access denied -- please grant "All files access" in Settings'
          : 'Couldn\'t paste file -- ${e.toString().split(':').last.trim()}';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg),
          backgroundColor: OneDarkColors.red,
          duration: const Duration(seconds: 3),
        ),
      );
    }
  }

  Future<void> deleteSelected(BuildContext context) async {
    final paths = controller.actionPaths;
    if (paths.isEmpty) return;

    if (!await FileUtils.loadDeleteConfirmation()) {
      for (final path in paths) {
        try {
          await FileUtils.moveToTrash(path);
        } catch (_) {}
      }
      controller.selectedPaths.clear();
      controller.markedPaths.removeAll(paths);
      controller.notifySelectionChanged();
      controller.notifyMarksChanged();
      controller.loadDirectory();
      if (context.mounted) {
        PlacesRefreshNotification().dispatch(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Moved ${paths.length} item(s) to trash'),
            backgroundColor: OneDarkColors.amber,
          ),
        );
      }
      return;
    }

    if (!context.mounted) return;
    final choice = await FileBrowserDialogHelpers.showBatchDeleteDialog(
      context,
      paths.length,
    );
    if (choice == 'trash') {
      for (final path in paths) {
        try {
          await FileUtils.moveToTrash(path);
        } catch (_) {}
      }
      controller.selectedPaths.clear();
      controller.markedPaths.removeAll(paths);
      controller.notifySelectionChanged();
      controller.notifyMarksChanged();
      controller.loadDirectory();
      if (context.mounted) {
        PlacesRefreshNotification().dispatch(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Moved ${paths.length} item(s) to trash'),
            backgroundColor: OneDarkColors.amber,
          ),
        );
      }
    } else if (choice == 'delete') {
      for (final path in paths) {
        try {
          await FileUtils.delete(path);
        } catch (_) {}
      }
      controller.selectedPaths.clear();
      controller.markedPaths.removeAll(paths);
      controller.notifySelectionChanged();
      controller.notifyMarksChanged();
      controller.loadDirectory();
      if (context.mounted) {
        PlacesRefreshNotification().dispatch(context);
      }
    }
  }

  Future<void> confirmDeleteItem(BuildContext context, FileItem item) async {
    if (!await FileUtils.loadDeleteConfirmation()) {
      try {
        await FileUtils.moveToTrash(item.path);
      } catch (_) {}
      controller.markedPaths.remove(item.path);
      controller.notifyMarksChanged();
      controller.loadDirectory();
      controller.exitSelectMode();
      if (context.mounted) {
        PlacesRefreshNotification().dispatch(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Moved to trash'),
            backgroundColor: OneDarkColors.amber,
          ),
        );
      }
      return;
    }

    if (!context.mounted) return;
    final choice = await FileBrowserDialogHelpers.showDeleteDialog(
      context,
      item,
    );
    if (choice == 'trash') {
      try {
        await FileUtils.moveToTrash(item.path);
      } catch (_) {}
      controller.markedPaths.remove(item.path);
      controller.notifyMarksChanged();
      controller.loadDirectory();
      controller.exitSelectMode();
      if (context.mounted) {
        PlacesRefreshNotification().dispatch(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Moved to trash'),
            backgroundColor: OneDarkColors.amber,
          ),
        );
      }
    } else if (choice == 'delete') {
      await FileUtils.delete(item.path);
      controller.markedPaths.remove(item.path);
      controller.notifyMarksChanged();
      controller.loadDirectory();
      controller.exitSelectMode();
      if (context.mounted) {
        PlacesRefreshNotification().dispatch(context);
      }
    } else if (choice == 'shred') {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Shredding…'),
            backgroundColor: OneDarkColors.amber,
          ),
        );
      }
      try {
        await FileUtils.secureDelete(item.path);
        controller.markedPaths.remove(item.path);
        controller.notifyMarksChanged();
        controller.loadDirectory();
        controller.exitSelectMode();
        if (context.mounted) {
          PlacesRefreshNotification().dispatch(context);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Shredded "${item.name}"'),
              backgroundColor: OneDarkColors.green,
            ),
          );
        }
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Shred failed: $e'),
              backgroundColor: OneDarkColors.red,
            ),
          );
        }
      }
    }
  }

  Future<void> sharePaths(BuildContext context, List<String> paths) async {
    final files = <String>[];
    for (final path in paths) {
      try {
        if (await FileSystemEntity.type(path) == FileSystemEntityType.file) {
          files.add(path);
        }
      } catch (_) {}
    }
    if (files.isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Only files can be shared via the share sheet'),
            backgroundColor: OneDarkColors.amber,
          ),
        );
      }
      return;
    }
    final ok = await ShareService.share(files);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok ? 'Sharing ${files.length} item(s)…' : 'Share not available here',
        ),
        backgroundColor: ok ? OneDarkColors.cyan : OneDarkColors.red,
      ),
    );
  }

  void shareFolderViaLan(BuildContext context, String path) {
    if (onShareViaLan != null) {
      onShareViaLan!(path);
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => DraggableScrollableSheet(
        initialChildSize: 0.9,
        minChildSize: 0.5,
        maxChildSize: 0.95,
        builder: (_, scrollController) => Container(
          decoration: const BoxDecoration(
            color: Color(0xFF282C34),
            borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
          ),
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.only(top: 8),
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white54,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.all(16),
                child: const Text(
                  'LAN Share',
                  style: TextStyle(
                    color: Color(0xFF61AFEF),
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              Expanded(
                child: MediaQuery.removePadding(
                  context: context,
                  removeBottom: true,
                  child: LANSharingScreen(initialShareRoot: path, server: null),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void showFileQrCode(BuildContext context, FileItem item) {
    showDialog<void>(
      context: context,
      builder: (_) => FileQrDialog(item: item),
    );
  }

  void batchRename(BuildContext context) {
    final paths = controller.actionPaths;
    if (paths.isEmpty) return;
    showDialog<void>(
      context: context,
      builder: (_) => BatchRenameDialog(selectedPaths: paths),
    ).then((_) {
      controller.clearMarks();
      controller.loadDirectory();
    });
  }

  Future<void> batchConvert(BuildContext context, List<String> paths) async {
    final files = paths.where(DocConverter.canConvert).toList();
    if (files.isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('No convertible files selected'),
            backgroundColor: OneDarkColors.amber,
          ),
        );
      }
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (_) => BatchConvertDialog(filePaths: files),
    );
    controller.loadDirectory();
    if (context.mounted) {
      PlacesRefreshNotification().dispatch(context);
    }
  }

  Future<void> extractArchive(
    BuildContext context,
    String path, {
    bool toSubfolder = true,
    String? password,
  }) async {
    final ps = PointsService.instance;
    if (!ps.canAfford(2)) {
      FileBrowserDialogHelpers.showNotEnoughPointsDialog(
        context,
        2,
        'Archive extraction',
      );
      return;
    }
    await ps.spendArchive();
    final destDir = toSubfolder
        ? p.join(p.dirname(path), p.basenameWithoutExtension(path))
        : p.dirname(path);

    if (context.mounted) {
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => AlertDialog(
          backgroundColor: OneDarkColors.bg,
          content: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(strokeWidth: 2),
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  'Extracting ${p.basename(path)}…',
                  style: TextStyle(color: OneDarkColors.fg, fontSize: 13),
                ),
              ),
            ],
          ),
        ),
      );
    }
    try {
      await ArchiveService.extract(path, destDir, password: password);
      if (context.mounted) {
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              toSubfolder
                  ? 'Extracted to ${p.basename(destDir)}'
                  : 'Extracted to current folder',
            ),
            backgroundColor: OneDarkColors.green,
          ),
        );
        controller.loadDirectory();
      }
    } catch (e) {
      if (!context.mounted) return;
      Navigator.of(context).pop();
      if (e is ArchivePasswordRequiredException) {
        final entered = await promptForArchivePassword(
          context,
          wasRejected: e.passwordWasSupplied,
        );
        if (entered != null && context.mounted) {
          await extractArchive(
            context,
            path,
            toSubfolder: toSubfolder,
            password: entered,
          );
        }
        return;
      }
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Extract failed: $e'),
            backgroundColor: OneDarkColors.red,
          ),
        );
      }
    }
  }

  Future<void> compressSelection(
    BuildContext context,
    List<String> paths,
  ) async {
    if (paths.isEmpty) return;
    final result = await showDialog<(String, ArchiveFormat)?>(
      context: context,
      builder: (_) => CompressDialog(paths: paths),
    );

    if (result == null || !context.mounted) return;
    final (rawName, fmt) = result;
    var name = rawName.trim();
    if (name.isEmpty) return;
    final suffix = CompressDialogState.suffixFor(fmt);
    if (!name.toLowerCase().endsWith(suffix)) name += suffix;
    final outputPath = p.join(p.dirname(paths.first), name);

    if (await File(outputPath).exists()) {
      if (!context.mounted) return;
      final overwrite = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          backgroundColor: OneDarkColors.bg,
          title: Text('Overwrite?', style: TextStyle(color: OneDarkColors.fg)),
          content: Text(
            '"$name" already exists. Overwrite?',
            style: TextStyle(color: OneDarkColors.fg),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Overwrite'),
            ),
          ],
        ),
      );
      if (overwrite != true) return;
    }

    if (!context.mounted) return;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      useRootNavigator: true,
      builder: (_) => Center(
        child: Card(
          color: OneDarkColors.bgDark,
          child: const Padding(
            padding: EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(),
                SizedBox(height: 16),
                Text('Compressing…'),
              ],
            ),
          ),
        ),
      ),
    );

    try {
      switch (fmt) {
        case ArchiveFormat.zip:
          await ArchiveService.createZip(
            outputPath: outputPath,
            sources: paths,
          );
          break;
        case ArchiveFormat.tar:
          await ArchiveService.createTar(
            outputPath: outputPath,
            sources: paths,
          );
          break;
        case ArchiveFormat.tarGz:
          await ArchiveService.createTarGz(
            outputPath: outputPath,
            sources: paths,
          );
          break;
        case ArchiveFormat.tarXz:
          await ArchiveService.createTarXz(
            outputPath: outputPath,
            sources: paths,
          );
          break;
        case ArchiveFormat.tarBz2:
          await ArchiveService.createTarBz2(
            outputPath: outputPath,
            sources: paths,
          );
          break;
      }
      if (context.mounted) {
        Navigator.of(context, rootNavigator: true).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Created $name'),
            backgroundColor: OneDarkColors.green,
          ),
        );
        controller.loadDirectory();
      }
    } catch (e) {
      if (context.mounted) {
        Navigator.of(context, rootNavigator: true).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Compression failed: $e'),
            backgroundColor: OneDarkColors.red,
          ),
        );
      }
    }
  }

  void showProperties(BuildContext context, FileItem item) {
    showDialog<void>(
      context: context,
      builder: (_) => FilePropertiesDialog(
        item: item,
        computeFolderSize: controller.computeFolderSize,
      ),
    );
  }

  Future<void> moveItemTo(BuildContext context, FileItem item) async {
    String current = AppPaths.home;
    try {
      final parent = p.dirname(item.path);
      if (Directory(parent).existsSync()) current = parent;
    } catch (_) {}

    final String? destDir = await showDialog<String>(
      context: context,
      builder: (_) =>
          FolderPickerDialog(startPath: current, excludePath: item.path),
    );
    if (destDir == null || destDir.isEmpty) return;
    final dest = Directory(destDir);
    if (!dest.existsSync()) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Destination not found'),
            backgroundColor: OneDarkColors.red,
          ),
        );
      }
      return;
    }
    try {
      final name = p.basename(item.path);
      final destPath = p.join(destDir, name);
      if (item.isDirectory) {
        await Directory(item.path).rename(destPath);
      } else {
        await File(item.path).rename(destPath);
      }
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Moved to $destDir'),
            backgroundColor: OneDarkColors.green,
          ),
        );
        controller.loadDirectory();
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Move failed: $e'),
            backgroundColor: OneDarkColors.red,
          ),
        );
      }
    }
  }

  Future<void> installPackage(BuildContext context, FileItem item) async {
    final error = item.extension == '.xapk'
        ? await InstallerService.installXapk(item.path)
        : await InstallerService.installApk(item.path);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(error ?? 'Installing…'),
        backgroundColor: error == null ? OneDarkColors.cyan : OneDarkColors.red,
      ),
    );
  }

  void showClipboardHistory(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (_) => ClipboardHistoryDialog(
        onRestore: (info) => controller.setClipboardInfo(info),
      ),
    );
  }

  /// Opens the pinch-zoom image viewer and reloads the current directory when
  /// the user deletes the image from inside it (the viewer pops with `true`).
  Future<void> _openImageViewer(BuildContext context, String path) async {
    final deleted = await Navigator.of(context).push<bool>(
      PageRouteBuilder(
      pageBuilder: (context, animation, secondaryAnimation) => ImageViewerScreen(filePath: path),
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        return FadeTransition(opacity: animation, child: child);
      },
    ),
    );
    if (deleted != true) return;
    controller.loadDirectory();
    if (context.mounted) {
      // Refresh the Places/home shortcuts (recent counts, folder sizes).
      PlacesRefreshNotification().dispatch(context);
    }
  }

  void _openFailed(BuildContext context, Object e) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Cannot open: $e'),
        backgroundColor: OneDarkColors.red,
      ),
    );
  }
}

extension CompressDialogState on CompressDialog {
  static String suffixFor(ArchiveFormat f) {
    switch (f) {
      case ArchiveFormat.tarGz:
        return '.tar.gz';
      case ArchiveFormat.tarXz:
        return '.tar.xz';
      case ArchiveFormat.tarBz2:
        return '.tar.bz2';
      default:
        return '.${f.name}';
    }
  }
}
