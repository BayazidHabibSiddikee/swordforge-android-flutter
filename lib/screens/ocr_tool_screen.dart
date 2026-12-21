import 'dart:async';
import 'dart:io' show File;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;

import '../services/ocr_service.dart';
import '../services/share_service.dart';
import '../theme/app_colors.dart';
import '../utils/global_file_opener.dart';
import '../utils/image_tools_service.dart' show ImageToolsService;
import '../utils/text_export_service.dart';
import '../widgets/sf_design.dart';
import '../widgets/sf_buttons.dart';
import 'file_picker_screen.dart';

/// OCR tool: camera capture, scanned documents or picked images/PDFs → text.
///
/// Per-file queue with status; expandable results with copy / share /
/// save-as-txt / re-OCR / open-original actions.
class OcrToolScreen extends StatefulWidget {
  const OcrToolScreen({super.key});

  @override
  State<OcrToolScreen> createState() => _OcrToolScreenState();
}

class _OcrFileState {
  final String path;
  String? text;
  String? error;
  bool processing = false;

  _OcrFileState(this.path);
}

class _OcrToolScreenState extends State<OcrToolScreen> {
  final Map<String, _OcrFileState> _queue = {};
  List<String> _order = [];
  bool _running = false;
  bool _picking = false;
  String? _openResult;

  bool _isSupported(String path) =>
      ImageToolsService.isImage(path) || path.toLowerCase().endsWith('.pdf');

  Future<void> _addFromPicker() async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      final result = await Navigator.push<List<String>>(
        context,
        MaterialPageRoute<List<String>>(
          builder: (_) => const FilePickerScreen(allowMultiple: true),
        ),
      );
      if (!mounted || result == null) return;
      final files = result.where(_isSupported).toList();
      if (files.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Pick images (JPG/PNG/…) or PDF documents'),
            backgroundColor: context.appBgDark,
          ),
        );
        return;
      }
      setState(() {
        for (final f in files) {
          if (!_queue.containsKey(f)) {
            _queue[f] = _OcrFileState(f);
          }
        }
        _order = _queue.keys.toList();
      });
      unawaited(_runAll());
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _addFromCamera() async {
    if (_picking || _running) return;
    setState(() => _picking = true);
    try {
      final shot = await ImagePicker().pickImage(
        source: ImageSource.camera,
        imageQuality: 92,
      );
      if (shot == null) return;
      final path = shot.path;
      if (!File(path).existsSync()) return;
      setState(() {
        if (!_queue.containsKey(path)) {
          _queue[path] = _OcrFileState(path);
        }
        _order = _queue.keys.toList();
      });
      unawaited(_runAll());
    } catch (e) {
      debugPrint('OcrTool camera pick failed: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Camera failed: $e'),
            backgroundColor: context.appBgDark,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _runAll() async {
    if (_running) return;
    setState(() => _running = true);
    try {
      await OcrService.ensureReady();
      for (final path in List<String>.of(_queue.keys)) {
        final state = _queue[path]!;
        if (state.text != null || state.error != null) continue;
        setState(() => state.processing = true);
        try {
          final text = await OcrService.extractFromDocument(
            path,
            onProgress: (a, b) {},
          );
          final clean = text.trim();
          setState(() {
            state
              ..text = clean.isEmpty ? null : text
              ..error = clean.isEmpty ? 'No text recognised' : null
              ..processing = false;
            if (clean.isNotEmpty && _openResult == null) {
              _openResult = path;
            }
          });
        } catch (e) {
          setState(() {
            state
              ..error = e.toString()
              ..processing = false;
          });
        }
      }
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  void _reRun(String path) {
    final state = _queue[path];
    if (state == null) return;
    setState(() {
      state
        ..text = null
        ..error = null
        ..processing = true;
    });
    unawaited(_runAll());
  }

  void _remove(String path) {
    setState(() {
      _queue.remove(path);
      _order = _queue.keys.toList();
      if (_openResult == path) {
        _openResult = _queue.keys.isEmpty ? null : _queue.keys.first;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.appBg,
      appBar: AppBar(
        backgroundColor: context.appBg,
        foregroundColor: context.appFg,
        title: Text(
          'Extract Text',
          style: TextStyle(
            color: context.appHeading,
            fontSize: 20,
            fontWeight: FontWeight.w800,
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 14),
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: context.appAccentSoft,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  OcrService.languageLabels[OcrService.effectiveLanguage] ??
                      'eng',
                  style: TextStyle(
                    fontSize: 12,
                    letterSpacing: 0.5,
                    fontWeight: FontWeight.w600,
                    color: context.appAccent,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
              child: Row(
                children: [
                  Expanded(
                    child: SfPrimaryButton(
                      label: 'Camera',
                      icon: Icons.photo_camera_outlined,
                      onPressed: _picking || _running ? null : _addFromCamera,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: SfPrimaryButton(
                      label: 'Docs & Images',
                      icon: Icons.photo_library_outlined,
                      onPressed: _picking || _running ? null : _addFromPicker,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            SfSectionLabel(
              _running ? 'Extracting text…' : 'Sources (${_queue.length})',
            ),
            Expanded(
              child: _queue.isEmpty
                  ? _EmptySources(
                      onCamera: _addFromCamera,
                      onPick: _addFromPicker,
                    )
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                      children: [
                        for (final path in _order)
                          _OcrResultTile(
                            state: _queue[path]!,
                            onRemove: () => _remove(path),
                            onRetry: () => _reRun(path),
                            onOpenSource: () =>
                                GlobalFileOpener.open(context, path),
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

class _EmptySources extends StatelessWidget {
  final VoidCallback onCamera;
  final VoidCallback onPick;

  const _EmptySources({required this.onCamera, required this.onPick});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.document_scanner_outlined,
            size: 56,
            color: context.appFgDim.withValues(alpha: 0.55),
          ),
          const SizedBox(height: 12),
          Text(
            'Scan or choose documents / images,\nthen extract editable text.',
            textAlign: TextAlign.center,
            style: TextStyle(color: context.appFgDim, fontSize: 13.5),
          ),
          const SizedBox(height: 18),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SfGlassButton(
                label: 'Camera',
                icon: Icons.photo_camera_outlined,
                height: 42,
                onPressed: onCamera,
              ),
              const SizedBox(width: 10),
              SfGlassButton(
                label: 'Browse files',
                icon: Icons.folder_outlined,
                height: 42,
                onPressed: onPick,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _OcrResultTile extends StatelessWidget {
  final _OcrFileState state;
  final VoidCallback onRemove;
  final VoidCallback onRetry;
  final VoidCallback onOpenSource;

  const _OcrResultTile({
    required this.state,
    required this.onRemove,
    required this.onRetry,
    required this.onOpenSource,
  });

  static const _green = Color(0xFF3BC774);
  static const _red = Color(0xFFE5533C);

  bool get hasResult => state.text != null;

  Future<void> _copy(BuildContext context) async {
    if (state.text == null) return;
    await Clipboard.setData(ClipboardData(text: state.text!));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Text copied'),
          backgroundColor: context.appBgDark,
        ),
      );
    }
  }

  Future<void> _export(BuildContext context, String format) async {
    if (state.text == null) return;
    final messenger = ScaffoldMessenger.of(context);
    final out = await TextExportService.export(
      sourcePath: state.path,
      text: state.text!,
      format: format,
    );
    if (out == null) {
      messenger.showSnackBar(
        SnackBar(
          content: Text('Save as $format failed'),
          backgroundColor: context.appBgDark,
        ),
      );
      return;
    }
    messenger.showSnackBar(
      SnackBar(
        content: Text('Saved as $format → $out'),
        backgroundColor: context.appBgDark,
      ),
    );
  }

  Future<String> _writeTxt() async => (await TextExportService.export(
        sourcePath: state.path,
        text: state.text!,
        format: 'TXT',
      ))!;

  Future<void> _shareTxt(BuildContext context) async {
    if (state.text == null) return;
    final out = await _writeTxt();
    await ShareService.share([out]);
  }

  @override
  Widget build(BuildContext context) {
    final name = p.basename(state.path);
    final isPdf = state.path.toLowerCase().endsWith('.pdf');
    final hasText = state.text != null;

    return SfGlowCard(
      radius: 14,
      tint: state.processing
          ? context.appAccent
          : hasText
          ? _green
          : _red,
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          tilePadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          title: Row(
            children: [
              if (state.processing)
                const Padding(
                  padding: EdgeInsets.only(right: 10),
                  child: SfPulseLoader(size: 8),
                )
              else
                Icon(
                  hasText ? Icons.check_circle_rounded : Icons.error_rounded,
                  color: hasText ? _green : _red,
                  size: 20,
                ),
              if (state.processing) const SizedBox(width: 0),
              if (!state.processing) const SizedBox(width: 10),
              Expanded(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: context.appFg,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (isPdf)
                Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: Icon(
                    Icons.picture_as_pdf_outlined,
                    size: 16,
                    color: context.appRed,
                  ),
                ),
            ],
          ),
          subtitle: Text(
            state.processing
                ? 'Running OCR…'
                : (hasText
                      ? '${state.text!.length} characters extracted'
                      : (state.error ?? '')),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: context.appFgDim, fontSize: 12),
          ),
          children: [
            if (hasText)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 6),
                child: Container(
                  width: double.infinity,
                  constraints: const BoxConstraints(maxHeight: 220),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: context.appBgDim,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: SingleChildScrollView(
                    child: SelectableText(
                      state.text!,
                      style: TextStyle(
                        color: context.appFg,
                        fontSize: 12.5,
                        height: 1.45,
                      ),
                    ),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
              child: Wrap(
                spacing: 2,
                runSpacing: 0,
                children: [
                  if (hasText)
                    _MiniAction(
                      icon: Icons.copy_rounded,
                      label: 'Copy',
                      onPressed: () async {
                        await _copy(context);
                      },
                    ),
                  if (hasText)
                    _MiniAction(
                      icon: Icons.share_rounded,
                      label: 'Share',
                      onPressed: () async {
                        await _shareTxt(context);
                      },
                    ),
                  _MiniAction(
                    icon: Icons.open_in_new_rounded,
                    label: 'Open source',
                    onPressed: onOpenSource,
                  ),
                  _MiniAction(
                    icon: Icons.refresh_rounded,
                    label: 'Re-OCR',
                    onPressed: onRetry,
                  ),
                  _MiniAction(
                    icon: Icons.delete_outline_rounded,
                    label: 'Remove',
                    onPressed: onRemove,
                  ),
                ],
              ),
            ),
            if (hasText)
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(left: 6, bottom: 6),
                      child: Text(
                        'Save as',
                        style: TextStyle(
                          color: context.appFgDim,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.4,
                        ),
                      ),
                    ),
                    SizedBox(
                      height: 36,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: TextExportService.formats.length,
                        separatorBuilder: (_, _) =>
                            const SizedBox(width: 8),
                        itemBuilder: (context, index) {
                          final f = TextExportService.formats[index];
                          return ActionChip(
                            label: Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 6),
                              child: Text(
                                f,
                                style: TextStyle(
                                  color: context.appAccent,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            backgroundColor: context.appAccentSoft,
                            side: BorderSide(
                              color: context.appAccent.withValues(alpha: 0.35),
                            ),
                            onPressed: () => _export(context, f),
                          );
                        },
                      ),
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

class _MiniAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  const _MiniAction({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: label,
      child: TextButton.icon(
        style: TextButton.styleFrom(
          foregroundColor: context.appAccent,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          minimumSize: const Size(0, 34),
        ),
        onPressed: onPressed,
        icon: Icon(icon, size: 16),
        label: Text(label, style: const TextStyle(fontSize: 12, height: 1)),
      ),
    );
  }
}
