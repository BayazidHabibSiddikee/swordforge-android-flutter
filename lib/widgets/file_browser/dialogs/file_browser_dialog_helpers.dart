import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../../../theme/theme.dart';
import '../../../utils/file_utils.dart';
import '../../../services/points_service.dart';
import '../../../screens/earn_points_screen.dart';

class FileBrowserDialogHelpers {
  /// Ctrl+L: jump to a typed path.
  static Future<void> showGoToPathDialog(
    BuildContext context,
    String currentPath,
    ValueChanged<String> onGo,
  ) async {
    final controller = TextEditingController(text: currentPath);
    final path = await showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: OneDarkColors.bg,
        title: Text('Go to path', style: TextStyle(color: OneDarkColors.fg)),
        content: TextField(
          controller: controller,
          autofocus: true,
          style: TextStyle(color: OneDarkColors.fg),
          decoration: const InputDecoration(
            labelText: 'Path',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (value) => Navigator.pop(context, value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Go'),
          ),
        ],
      ),
    );
    if (path != null && path.isNotEmpty) {
      onGo(path);
    }
  }

  static void showRenameDialog(
    BuildContext context,
    FileItem item, {
    required Future<void> Function(String newName) onRename,
  }) {
    final controller = TextEditingController(text: item.name);
    final ext = item.isDirectory ? '' : p.extension(item.name);
    final nameWithoutExt = item.name.substring(
      0,
      item.name.length - ext.length,
    );
    final focusNode = FocusNode();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: nameWithoutExt.length,
      );
      focusNode.requestFocus();
    });
    showDialog<void>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: OneDarkColors.bg,
        title: Text('Rename', style: TextStyle(color: OneDarkColors.fg)),
        content: TextField(
          controller: controller,
          focusNode: focusNode,
          style: TextStyle(color: OneDarkColors.fg),
          decoration: InputDecoration(
            border: const OutlineInputBorder(),
            suffixText: ext.isNotEmpty ? ext : null,
            suffixStyle: TextStyle(color: OneDarkColors.fgDim),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              final newName = controller.text.trim();
              if (newName.isNotEmpty && newName != item.name) {
                await onRename(newName);
              }
              if (dialogCtx.mounted) {
                Navigator.pop(dialogCtx);
              }
            },
            child: const Text('Rename'),
          ),
        ],
      ),
    );
  }

  static Future<String?> showDeleteDialog(
    BuildContext context,
    FileItem item,
  ) async {
    return showDialog<String>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: OneDarkColors.bg,
        title: Text(
          'Delete "${item.name}"?',
          style: TextStyle(color: OneDarkColors.fg),
        ),
        content: !item.isDirectory
            ? Text(
                'The shredder uses a blazing-fast 64KB chunked I/O pattern -- '
                'reads/writes in 64KB blocks to minimize syscalls while still '
                'securely overwriting every byte. The 3-pass pattern '
                '(random → complement → random) is the same approach used by '
                'shred on Linux.',
                style: TextStyle(
                  color: OneDarkColors.fgDim,
                  fontSize: 12,
                  height: 1.4,
                ),
              )
            : null,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, 'cancel'),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, 'trash'),
            child: const Text('Move to Trash'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, 'delete'),
            child: Text('Delete', style: TextStyle(color: OneDarkColors.red)),
          ),
          if (!item.isDirectory)
            TextButton(
              onPressed: () => Navigator.pop(dialogCtx, 'shred'),
              child: Text(
                'Shred',
                style: TextStyle(color: OneDarkColors.amber),
              ),
            ),
        ],
      ),
    );
  }

  static Future<String?> showBatchDeleteDialog(
    BuildContext context,
    int count,
  ) async {
    return showDialog<String>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: OneDarkColors.bg,
        title: Text(
          'Delete $count items?',
          style: TextStyle(color: OneDarkColors.fg),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, 'cancel'),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, 'trash'),
            child: const Text('Move to Trash'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, 'delete'),
            child: Text('Delete', style: TextStyle(color: OneDarkColors.red)),
          ),
        ],
      ),
    );
  }

  static void showNewFolderDialog(
    BuildContext context,
    String currentPath, {
    required Future<void> Function(String name) onCreate,
  }) {
    final controller = TextEditingController();
    showDialog<void>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: OneDarkColors.bg,
        title: Text('New Folder', style: TextStyle(color: OneDarkColors.fg)),
        content: TextField(
          controller: controller,
          style: TextStyle(color: OneDarkColors.fg),
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Folder name',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              final name = controller.text.trim();
              if (name.isNotEmpty) {
                await onCreate(name);
              }
              if (dialogCtx.mounted) {
                Navigator.pop(dialogCtx);
              }
            },
            child: const Text('Create'),
          ),
        ],
      ),
    );
  }

  static void showNewFileDialog(
    BuildContext context,
    String currentPath, {
    required Future<void> Function(String name) onCreate,
  }) {
    final controller = TextEditingController();
    showDialog<void>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: OneDarkColors.bg,
        title: Text('New File', style: TextStyle(color: OneDarkColors.fg)),
        content: TextField(
          controller: controller,
          style: TextStyle(color: OneDarkColors.fg),
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'File name (e.g. notes.txt)',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              final name = controller.text.trim();
              if (name.isNotEmpty) {
                await onCreate(name);
              }
              if (dialogCtx.mounted) {
                Navigator.pop(dialogCtx);
              }
            },
            child: const Text('Create'),
          ),
        ],
      ),
    );
  }

  static void showNotEnoughPointsDialog(
    BuildContext context,
    double cost,
    String action,
  ) {
    showDialog<void>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: OneDarkColors.bgDark,
        title: Row(
          children: [
            Icon(Icons.stars, color: OneDarkColors.amber, size: 20),
            const SizedBox(width: 8),
            Text(
              'Not Enough Points',
              style: TextStyle(color: OneDarkColors.fg),
            ),
          ],
        ),
        content: Text(
          'This $action costs ${cost.toStringAsFixed(0)} points.\n'
          'You have ${PointsService.instance.displayPoints} pts.\n\n'
          'Watch a short ad to earn more points!',
          style: TextStyle(color: OneDarkColors.fgDim, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx),
            child: Text('Cancel', style: TextStyle(color: OneDarkColors.fgDim)),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: OneDarkColors.cyan),
            icon: const Icon(Icons.stars, size: 16),
            label: const Text('Earn Points'),
            onPressed: () {
              Navigator.pop(dialogCtx);
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const EarnPointsScreen()),
              );
            },
          ),
        ],
      ),
    );
  }
}
