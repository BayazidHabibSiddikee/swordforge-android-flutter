import 'package:flutter/material.dart';
import '../../theme/theme.dart';
import '../../utils/file_utils.dart' show FileUtils;
import 'file_browser_types.dart';
import 'file_browser_controller.dart';
import 'file_operations_service.dart';

class FileActionBottomBar extends StatelessWidget {
  final FileBrowserController controller;
  final FileOperationsService operations;

  const FileActionBottomBar({
    super.key,
    required this.controller,
    required this.operations,
  });

  @override
  Widget build(BuildContext context) {
    final paths = controller.markedPaths.toList();
    return Container(
      color: OneDarkColors.bgDark,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            Icon(Icons.check_circle, size: 16, color: OneDarkColors.amber),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                controller.markMode
                    ? '${paths.length} marked -- tap more documents to mark'
                    : '${paths.length} marked',
                style: TextStyle(color: OneDarkColors.fg, fontSize: 13),
                overflow: TextOverflow.ellipsis,
                maxLines: 2,
              ),
            ),
            if (controller.markMode)
              TextButton.icon(
                onPressed: () => controller.setMarkMode(false),
                icon: const Icon(Icons.check, size: 16),
                label: const Text('Done'),
              ),
            TextButton.icon(
              onPressed: () {
                FileUtils.setClipboardMultiple(paths, 'copy');
                controller.setClipboardInfo(
                  ClipboardInfo(
                    hasClipboard: true,
                    operation: 'copy',
                    count: paths.length,
                  ),
                );
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      '${paths.length} item(s) copied -- use Paste',
                    ),
                    backgroundColor: OneDarkColors.green,
                  ),
                );
              },
              icon: const Icon(Icons.content_copy, size: 16),
              label: const Text('Copy'),
            ),
            TextButton.icon(
              onPressed: () {
                FileUtils.setClipboardMultiple(paths, 'cut');
                controller.setClipboardInfo(
                  ClipboardInfo(
                    hasClipboard: true,
                    operation: 'cut',
                    count: paths.length,
                  ),
                );
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      '${paths.length} item(s) cut -- use Paste to move',
                    ),
                    backgroundColor: OneDarkColors.amber,
                  ),
                );
              },
              icon: const Icon(Icons.content_cut, size: 16),
              label: const Text('Move'),
            ),
            TextButton.icon(
              onPressed: () => operations.deleteSelected(context),
              icon: Icon(
                Icons.delete_outline,
                size: 16,
                color: OneDarkColors.red,
              ),
              label: Text('Delete', style: TextStyle(color: OneDarkColors.red)),
            ),
            TextButton.icon(
              onPressed: controller.clearMarks,
              icon: const Icon(Icons.clear_all, size: 16),
              label: const Text('Clear'),
            ),
          ],
        ),
      ),
    );
  }
}
