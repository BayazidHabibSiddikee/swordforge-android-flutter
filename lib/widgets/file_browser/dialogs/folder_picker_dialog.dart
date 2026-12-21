import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../../../theme/theme.dart';
import '../../../utils/constants.dart' show AppPaths;

class FolderPickerDialog extends StatefulWidget {
  final String startPath;
  final String excludePath;
  const FolderPickerDialog({
    super.key,
    required this.startPath,
    required this.excludePath,
  });

  @override
  State<FolderPickerDialog> createState() => _FolderPickerDialogState();
}

class _FolderPickerDialogState extends State<FolderPickerDialog> {
  late String _current;
  List<FileSystemEntity> _dirs = [];

  @override
  void initState() {
    super.initState();
    _current = widget.startPath;
    _load();
  }

  void _load() {
    try {
      final d = Directory(_current);
      final entries =
          d
              .listSync()
              .whereType<Directory>()
              .where(
                (e) =>
                    !p.basename(e.path).startsWith('.') &&
                    e.path != widget.excludePath,
              )
              .toList()
            ..sort(
              (a, b) => p
                  .basename(a.path)
                  .toLowerCase()
                  .compareTo(p.basename(b.path).toLowerCase()),
            );
      if (mounted) {
        setState(() => _dirs = entries);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _dirs = []);
      }
    }
  }

  void _navigate(String path) {
    setState(() => _current = path);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final isRoot =
        _current == '/storage' ||
        _current == AppPaths.home ||
        RegExp(r'^/storage/emulated(/\d+)?$').hasMatch(_current);
    final canGoUp =
        !isRoot && _current.length > 1 && p.dirname(_current) != _current;
    return Dialog(
      backgroundColor: OneDarkColors.bgDark,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: SizedBox(
        width: double.maxFinite,
        height: MediaQuery.of(context).size.height * 0.65,
        child: Column(
          children: [
            // Header
            Container(
              padding: const EdgeInsets.fromLTRB(16, 14, 8, 10),
              decoration: BoxDecoration(
                color: OneDarkColors.bg,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(14),
                ),
              ),
              child: Row(
                children: [
                  if (canGoUp)
                    IconButton(
                      icon: Icon(
                        Icons.arrow_back,
                        color: OneDarkColors.cyan,
                        size: 20,
                      ),
                      onPressed: () => _navigate(p.dirname(_current)),
                      tooltip: 'Go up',
                    )
                  else
                    const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      p.basename(_current).isEmpty
                          ? _current
                          : p.basename(_current),
                      style: TextStyle(
                        color: OneDarkColors.fg,
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    icon: Icon(
                      Icons.close,
                      color: OneDarkColors.fgDim,
                      size: 20,
                    ),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            // Path breadcrumb
            Container(
              color: OneDarkColors.bg,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Text(
                _current,
                style: TextStyle(color: OneDarkColors.fgDim, fontSize: 11),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            // Folder list
            Expanded(
              child: _dirs.isEmpty
                  ? Center(
                      child: Text(
                        'No subfolders',
                        style: TextStyle(color: OneDarkColors.fgDim),
                      ),
                    )
                  : ListView.builder(
                      itemCount: _dirs.length,
                      itemBuilder: (_, i) {
                        final name = p.basename(_dirs[i].path);
                        return ListTile(
                          dense: true,
                          leading: Icon(
                            Icons.folder,
                            color: OneDarkColors.amber,
                            size: 22,
                          ),
                          title: Text(
                            name,
                            style: TextStyle(
                              color: OneDarkColors.fg,
                              fontSize: 13,
                            ),
                          ),
                          trailing: Icon(
                            Icons.chevron_right,
                            color: OneDarkColors.fgDim,
                            size: 18,
                          ),
                          onTap: () => _navigate(_dirs[i].path),
                        );
                      },
                    ),
            ),
            // Actions
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Move here: ${p.basename(_current)}',
                      style: TextStyle(
                        color: OneDarkColors.fgDim,
                        fontSize: 12,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(
                      'Cancel',
                      style: TextStyle(color: OneDarkColors.fgDim),
                    ),
                  ),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: OneDarkColors.cyan,
                    ),
                    onPressed: () => Navigator.pop(context, _current),
                    child: const Text('Move Here'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
