import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../../../theme/theme.dart';
import '../file_browser_types.dart';

class CompressDialog extends StatefulWidget {
  final List<String> paths;

  const CompressDialog({super.key, required this.paths});

  @override
  State<CompressDialog> createState() => _CompressDialogState();
}

class _CompressDialogState extends State<CompressDialog> {
  late final TextEditingController _controller;
  ArchiveFormat _format = ArchiveFormat.zip;

  static const _multiPartSuffixes = ['tar.bz2', 'tar.gz', 'tar.xz'];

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

  @override
  void initState() {
    super.initState();
    String defaultName = widget.paths.length == 1
        ? p.basenameWithoutExtension(widget.paths.first)
        : 'archive';
    defaultName += '.zip';
    _controller = TextEditingController(text: defaultName);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onFormatChanged(ArchiveFormat f) {
    final current = _controller.text;
    String base = current;
    String? matched;
    for (final s in _multiPartSuffixes) {
      if (base.endsWith('.$s')) {
        matched = s;
        break;
      }
    }
    if (matched != null) {
      base = base.substring(0, base.length - matched.length - 1);
    } else if (base.endsWith('.zip') || base.endsWith('.tar')) {
      base = base.substring(0, base.lastIndexOf('.'));
    }
    setState(() {
      _format = f;
      _controller.text = base + suffixFor(f);
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: OneDarkColors.bg,
      title: Text(
        'Compress ${widget.paths.length} item${widget.paths.length > 1 ? 's' : ''}',
        style: TextStyle(color: OneDarkColors.fg, fontSize: 15),
      ),
      content: SizedBox(
        width: 320,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _controller,
              autofocus: true,
              style: TextStyle(color: OneDarkColors.fg),
              decoration: InputDecoration(
                labelText: 'Archive name',
                border: const OutlineInputBorder(),
                labelStyle: TextStyle(color: OneDarkColors.fgDim),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Format',
              style: TextStyle(color: OneDarkColors.fgDim, fontSize: 12),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final f in ArchiveFormat.values)
                  ChoiceChip(
                    label: Text(
                      suffixFor(f),
                      style: TextStyle(
                        fontSize: 12,
                        color: _format == f ? Colors.black : OneDarkColors.fg,
                      ),
                    ),
                    selected: _format == f,
                    selectedColor: OneDarkColors.cyan,
                    onSelected: (_) => _onFormatChanged(f),
                  ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          icon: const Icon(Icons.archive, size: 16),
          onPressed: () =>
              Navigator.pop(context, (_controller.text.trim(), _format)),
          label: const Text('Create'),
        ),
      ],
    );
  }
}
