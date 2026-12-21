import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../../../theme/theme.dart';
import '../../../utils/file_utils.dart';
import '../file_browser_types.dart';

class ClipboardHistoryDialog extends StatelessWidget {
  final ValueChanged<ClipboardInfo> onRestore;

  const ClipboardHistoryDialog({super.key, required this.onRestore});

  @override
  Widget build(BuildContext context) {
    final history = FileUtils.clipboardHistory;
    return AlertDialog(
      backgroundColor: OneDarkColors.bg,
      title: Text(
        'Clipboard History',
        style: TextStyle(color: OneDarkColors.fg),
      ),
      content: SizedBox(
        width: double.maxFinite,
        height: 300,
        child: history.isEmpty
            ? Center(
                child: Text(
                  'No history',
                  style: TextStyle(color: OneDarkColors.fgDim),
                ),
              )
            : ListView.separated(
                itemCount: history.length,
                separatorBuilder: (_, i) => const Divider(height: 1),
                itemBuilder: (_, i) {
                  final entry = history[i];
                  final paths = List<String>.from((entry['paths'] as List<dynamic>?) ?? []);
                  final op = entry['op'] as String? ?? '?';
                  final ts = entry['timestamp'] as int? ?? 0;
                  final date = DateTime.fromMillisecondsSinceEpoch(ts);
                  final timeStr =
                      '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
                  final name = paths.length == 1
                      ? p.basename(paths.first)
                      : '${paths.length} items';
                  return ListTile(
                    dense: true,
                    leading: Icon(
                      op == 'copy' ? Icons.copy : Icons.cut,
                      size: 18,
                      color: op == 'copy'
                          ? OneDarkColors.cyan
                          : OneDarkColors.amber,
                    ),
                    title: Text(
                      name,
                      style: TextStyle(color: OneDarkColors.fg, fontSize: 13),
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                    ),
                    subtitle: Text(
                      '$op \u2022 $timeStr',
                      style: TextStyle(
                        color: OneDarkColors.fgDim,
                        fontSize: 10,
                      ),
                    ),
                    trailing: IconButton(
                      icon: Icon(
                        Icons.content_paste,
                        size: 18,
                        color: OneDarkColors.green,
                      ),
                      tooltip: 'Restore',
                      onPressed: () {
                        FileUtils.restoreFromHistory(i);
                        onRestore(
                          ClipboardInfo(
                            hasClipboard: true,
                            operation: FileUtils.clipboardOperation ?? 'copy',
                            count: FileUtils.clipboardCount,
                          ),
                        );
                        Navigator.pop(context);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('Restored ${paths.length} item(s)'),
                            backgroundColor: OneDarkColors.green,
                          ),
                        );
                      },
                    ),
                  );
                },
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
        if (history.isNotEmpty)
          TextButton(
            onPressed: () async {
              await FileUtils.clearClipboardHistory();
              if (context.mounted) {
                Navigator.pop(context);
              }
            },
            child: Text(
              'Clear History',
              style: TextStyle(color: OneDarkColors.red),
            ),
          ),
      ],
    );
  }
}
