import 'package:flutter/material.dart';
import '../../../theme/theme.dart';
import '../../../utils/file_utils.dart';

class FilePropertiesDialog extends StatelessWidget {
  final FileItem item;
  final Future<int> Function(FileItem folder)? computeFolderSize;

  const FilePropertiesDialog({
    super.key,
    required this.item,
    this.computeFolderSize,
  });

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: OneDarkColors.bg,
      title: Text(item.name, style: TextStyle(color: OneDarkColors.fg)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _propRow('Name', item.name),
            _propRow('Type', item.isDirectory ? 'Folder' : item.mimeType),
            _propRow('Size', item.formattedSize),
            _propRow('Modified', item.formattedDate),
            _propRow('Path', item.path),
            _buildPermissionsEditor(item),
            if (item.isDirectory) ...[
              const SizedBox(height: 4),
              _buildFolderSizeFutureBuilder(item),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }

  Widget _buildPermissionsEditor(FileItem item) {
    return StatefulBuilder(
      builder: (ctx, setDialogState) {
        return FutureBuilder<String>(
          future: item.permissions,
          builder: (context, snap) {
            final perms = snap.data ?? '';
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _propRow('Permissions', perms),
                Padding(
                  padding: const EdgeInsets.only(bottom: 8, left: 80),
                  child: Wrap(
                    spacing: 8,
                    children: [644, 755, 777].map((mode) {
                      return ActionChip(
                        label: Text('chmod $mode'),
                        labelStyle: const TextStyle(fontSize: 11),
                        backgroundColor: OneDarkColors.dim,
                        onPressed: () async {
                          final ok = await FileUtils.setPermissions(
                            item.path,
                            mode,
                          );
                          if (!ctx.mounted) return;
                          setDialogState(() {});
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            SnackBar(
                              content: Text(
                                ok
                                    ? 'Permissions set to $mode'
                                    : 'chmod failed (read-only or FAT storage)',
                              ),
                              backgroundColor: ok
                                  ? OneDarkColors.green
                                  : OneDarkColors.amber,
                            ),
                          );
                        },
                      );
                    }).toList(),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildFolderSizeFutureBuilder(FileItem folder) {
    return FutureBuilder<int>(
      future: computeFolderSize != null
          ? computeFolderSize!(folder)
          : FileItem.getTotalSize(folder),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return Row(
            children: [
              SizedBox(
                width: 80,
                child: Text(
                  'Size',
                  style: TextStyle(color: OneDarkColors.fgDim, fontSize: 12),
                ),
              ),
              Expanded(
                child: Row(
                  children: [
                    const SizedBox(
                      width: 10,
                      height: 10,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Calculating...',
                      style: TextStyle(
                        color: OneDarkColors.fgDim,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        }
        final size = snapshot.hasData && snapshot.data! >= 0
            ? snapshot.data!
            : folder.size;
        return Row(
          children: [
            SizedBox(
              width: 80,
              child: Text(
                'Size',
                style: TextStyle(color: OneDarkColors.fgDim, fontSize: 12),
              ),
            ),
            Expanded(
              child: Text(
                _formatBytes(size),
                style: TextStyle(color: OneDarkColors.fg, fontSize: 12),
              ),
            ),
          ],
        );
      },
    );
  }

  static String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
    }
    return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(1)} GB';
  }

  static Widget _propRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 80,
            child: Text(
              label,
              style: TextStyle(color: OneDarkColors.fgDim, fontSize: 12),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(color: OneDarkColors.fg, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}
