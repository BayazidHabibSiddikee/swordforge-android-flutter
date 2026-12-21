import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../../../theme/theme.dart';
import '../../../utils/file_utils.dart';

class BatchRenameDialog extends StatefulWidget {
  final List<String> selectedPaths;
  const BatchRenameDialog({super.key, required this.selectedPaths});

  @override
  State<BatchRenameDialog> createState() => _BatchRenameDialogState();
}

class _BatchRenameDialogState extends State<BatchRenameDialog> {
  final _prefixController = TextEditingController();
  final _suffixController = TextEditingController();
  String _mode = 'prefix'; // 'prefix', 'suffix', 'regex', 'number'
  final _regexController = TextEditingController();
  final _replacementController = TextEditingController();
  final _numberStartController = TextEditingController(text: '1');
  final _numberPadController = TextEditingController(text: '2');
  bool _numberBeforeExt = true;

  List<MapEntry<String, String>> get _previewEntries {
    final start = int.tryParse(_numberStartController.text) ?? 1;
    final pad = int.tryParse(_numberPadController.text) ?? 2;
    return widget.selectedPaths.asMap().entries.map((entry) {
      final path = entry.value;
      final name = p.basename(path);
      final ext = p.extension(name);
      final base = p.basenameWithoutExtension(name);
      String newName;
      if (_mode == 'prefix') {
        newName = '${_prefixController.text}$name';
      } else if (_mode == 'suffix') {
        newName = '$name${_suffixController.text}';
      } else if (_mode == 'number') {
        final num = (start + entry.key).toString().padLeft(pad, '0');
        newName = _numberBeforeExt ? '${num}_$name' : '${base}_$num$ext';
      } else {
        try {
          newName = name.replaceAll(
            RegExp(_regexController.text),
            _replacementController.text,
          );
        } catch (_) {
          newName = name;
        }
      }
      return MapEntry(path, newName);
    }).toList();
  }

  @override
  void dispose() {
    _prefixController.dispose();
    _suffixController.dispose();
    _regexController.dispose();
    _replacementController.dispose();
    _numberStartController.dispose();
    _numberPadController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: OneDarkColors.bg,
      title: Text(
        'Batch Rename (${widget.selectedPaths.length})',
        style: TextStyle(color: OneDarkColors.fg),
      ),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(
                    value: 'prefix',
                    label: Text('Prefix'),
                    icon: Icon(Icons.text_fields, size: 16),
                  ),
                  ButtonSegment(
                    value: 'suffix',
                    label: Text('Suffix'),
                    icon: Icon(Icons.text_format, size: 16),
                  ),
                  ButtonSegment(
                    value: 'regex',
                    label: Text('Regex'),
                    icon: Icon(Icons.functions, size: 16),
                  ),
                  ButtonSegment(
                    value: 'number',
                    label: Text('Number'),
                    icon: Icon(Icons.pin, size: 16),
                  ),
                ],
                selected: {_mode},
                onSelectionChanged: (v) => setState(() => _mode = v.first),
              ),
              const SizedBox(height: 12),
              if (_mode == 'prefix') ...[
                TextField(
                  controller: _prefixController,
                  decoration: const InputDecoration(
                    labelText: 'Prefix',
                    border: OutlineInputBorder(),
                  ),
                  style: TextStyle(color: OneDarkColors.fg),
                ),
              ] else if (_mode == 'suffix') ...[
                TextField(
                  controller: _suffixController,
                  decoration: const InputDecoration(
                    labelText: 'Suffix',
                    border: OutlineInputBorder(),
                  ),
                  style: TextStyle(color: OneDarkColors.fg),
                ),
              ] else if (_mode == 'number') ...[
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _numberStartController,
                        decoration: const InputDecoration(
                          labelText: 'Start at',
                          border: OutlineInputBorder(),
                        ),
                        style: TextStyle(color: OneDarkColors.fg),
                        keyboardType: TextInputType.number,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _numberPadController,
                        decoration: const InputDecoration(
                          labelText: 'Pad to',
                          border: OutlineInputBorder(),
                        ),
                        style: TextStyle(color: OneDarkColors.fg),
                        keyboardType: TextInputType.number,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Checkbox(
                      value: _numberBeforeExt,
                      onChanged: (v) =>
                          setState(() => _numberBeforeExt = v ?? true),
                    ),
                    const Text('Number before original name'),
                  ],
                ),
              ] else ...[
                TextField(
                  controller: _regexController,
                  decoration: const InputDecoration(
                    labelText: 'Regex pattern',
                    border: OutlineInputBorder(),
                  ),
                  style: TextStyle(color: OneDarkColors.fg),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _replacementController,
                  decoration: const InputDecoration(
                    labelText: 'Replacement',
                    border: OutlineInputBorder(),
                  ),
                  style: TextStyle(color: OneDarkColors.fg),
                ),
              ],
              const SizedBox(height: 12),
              Text(
                'Preview:',
                style: TextStyle(color: OneDarkColors.cyan, fontSize: 12),
              ),
              const Divider(height: 1),
              ..._previewEntries.map(
                (e) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          p.basename(e.key),
                          style: TextStyle(
                            color: OneDarkColors.fgDim,
                            fontSize: 11,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Icon(
                        Icons.arrow_forward,
                        size: 14,
                        color: OneDarkColors.fgDim,
                      ),
                      Expanded(
                        child: Text(
                          e.value,
                          style: TextStyle(
                            color: OneDarkColors.green,
                            fontSize: 11,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () async {
            for (final entry in _previewEntries) {
              if (p.basename(entry.key) != entry.value) {
                try {
                  await FileUtils.rename(entry.key, entry.value);
                } catch (_) {}
              }
            }
            if (context.mounted) {
              Navigator.pop(context);
            }
          },
          child: const Text('Apply'),
        ),
      ],
    );
  }
}
