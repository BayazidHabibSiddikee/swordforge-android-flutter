import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../theme/app_colors.dart';
import '../utils/global_file_opener.dart';
import '../utils/image_tools_service.dart';
import '../widgets/sf_design.dart';
import '../widgets/sf_buttons.dart';
import 'file_picker_screen.dart';
import 'image_viewer_screen.dart';

/// Image toolkit: batch format conversion and background removal.
///
/// Pure Dart (the `image` package) running in isolates — no native helpers
/// required. Results land next to each source file as `<stem>_converted.ext`
/// / `<stem>_nobg.png`.
class ImageToolsScreen extends StatefulWidget {
  final ImageToolMode mode;
  const ImageToolsScreen({super.key, required this.mode});

  @override
  State<ImageToolsScreen> createState() => _ImageToolsScreenState();
}

enum ImageToolMode { convert, removeBg }

class _ImageToolsScreenState extends State<ImageToolsScreen> {
  final List<String> _files = [];
  final Map<String, String?> _results = {};
  final Map<String, Future<Uint8List?>> _afterPreviews = {};

  static const Map<String, ({String ext, String desc})> _formatMeta = {
    'JPG': (ext: '.jpg', desc: 'Lossy, smallest files — photos'),
    'PNG': (ext: '.png', desc: 'Lossless, keeps transparency'),
    'WEBP': (ext: '.webp', desc: 'Modern web format, small + lossy/lossless'),
    'GIF': (ext: '.gif', desc: '256-colour palette, universal support'),
    'TIFF': (ext: '.tiff', desc: 'Print / scanner / archival'),
    'BMP': (ext: '.bmp', desc: 'Uncompressed raw bitmap'),
  };
  String _targetFormat = 'JPG';
  double _quality = 92;
  double _tolerance = 32;
  bool _running = false;

  bool get _isConvert => widget.mode == ImageToolMode.convert;

  Future<void> _pickFiles() async {
    final result = await Navigator.push<List<String>>(
      context,
      MaterialPageRoute<List<String>>(
        builder: (_) => const FilePickerScreen(allowMultiple: true),
      ),
    );
    if (!mounted || result == null) return;
    final images = result.where(ImageToolsService.isImage).toList();
    setState(() {
      _files
        ..clear()
        ..addAll(images);
      _results.clear();
    });
  }

  Future<void> _removeFile(String path) {
    setState(() {
      _files.remove(path);
      _results.remove(path);
    });
    return Future<void>.value();
  }

  /// Opens [path] in the fullscreen image viewer.
  ///
  /// When [autoCloseMs] is set the route pops itself after that delay unless
  /// the user has already navigated — this powers the "conversion preview
  /// for 5 seconds" notification flow.
  void _showFullscreenPreview(String path, {int? autoCloseMs}) {
    if (!mounted) return;
    final nav = Navigator.of(context);
    final route = MaterialPageRoute<void>(
      builder: (_) => ImageViewerScreen(filePath: path, canDelete: false),
    );
    nav.push(route);
    if (autoCloseMs != null) {
      Timer(Duration(milliseconds: autoCloseMs), () {
        if (route.isCurrent) nav.pop();
      });
    }
  }

  Future<void> _run() async {
    if (_files.isEmpty || _running) return;
    setState(() => _running = true);
    for (final file in _files) {
      String? out;
      if (_isConvert) {
        out = await ImageToolsService.convertImage(
          file,
          targetExt: _formatMeta[_targetFormat]!.ext,
          quality: _quality.round(),
        );
      } else {
        out = await ImageToolsService.removeBackground(
          file,
          tolerance: _tolerance.round(),
        );
      }
      if (mounted) {
        setState(() => _results[file] = out ?? '(failed)');
      }
    }
    if (mounted) {
      setState(() => _running = false);
      final okPaths = _results.entries
          .where((e) => e.value != null && e.value != '(failed)')
          .map((e) => e.value!)
          .toList();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _isConvert
                ? 'Converted ${okPaths.length}/${_files.length} images → $_targetFormat'
                : 'Cleared background on ${okPaths.length}/${_files.length} images (PNG saved)',
          ),
          backgroundColor: context.appBgDark,
        ),
      );
      // Auto fullscreen preview: a single successful result is shown for 5
      // seconds (tap somewhere / wait — the route closes itself). With
      // multiple results the first one opens without auto-close until the
      // user navigates back themselves.
      if (okPaths.length == 1) {
        _showFullscreenPreview(okPaths.first, autoCloseMs: 5000);
      } else if (okPaths.isNotEmpty) {
        _showFullscreenPreview(okPaths.first);
      }
    }
  }

  /// Before / After preview rows for the convert mode — original on the
  /// left, live preview re-encoded in the currently selected target format
  /// on the right (the real converted file once a conversion finished).
  Widget _buildBeforeAfterPreview(BuildContext colors) {
    final targetExt = _formatMeta[_targetFormat]!.ext;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        children: [
          for (final f in _files)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _BeforeAfterRow(
                beforePath: f,
                afterPath: () {
                  final res = _results[f];
                  if (res != null && res != '(failed)') return res;
                  return null;
                }(),
                livePreview: _afterPreviews.putIfAbsent(
                  '$f|$targetExt',
                  () => ImageToolsService.encodePreviewBytes(
                    f,
                    targetExt: targetExt,
                    quality: 80,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Horizontal thumbnail strip of the selected images. Each chip shows a
  /// real preview, can be dismissed with ✕ and tapped to open fullscreen.
  Widget _buildFileStrip(BuildContext colors) {    return SizedBox(
      height: 104,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(vertical: 4),
        itemCount: _files.length,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (context, i) {
          final f = _files[i];
          final res = _results[f];
          final failed = res == '(failed)';
          final done = res != null && !failed;
          return Stack(
            clipBehavior: Clip.none,
            children: [
              GestureDetector(
                onTap: done
                    ? () => _showFullscreenPreview(res!)
                    : () => GlobalFileOpener.open(context, f),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    width: 92,
                    height: 92,
                    color: Colors.black26,
                    child: failed
                        ? Icon(Icons.broken_image_rounded,
                            size: 28, color: colors.appFgDim)
                        : Image.file(
                            File(res ?? f),
                            width: 92,
                            height: 92,
                            fit: BoxFit.cover,
                            cacheWidth: 256,
                            errorBuilder: (context, error, stackTrace) =>
                                Icon(Icons.broken_image_rounded,
                                    size: 28, color: colors.appFgDim),
                          ),
                  ),
                ),
              ),
              Positioned(
                top: 2,
                right: 2,
                child: GestureDetector(
                  onTap: _running ? null : () => _removeFile(f),
                  child: Container(
                    decoration: const BoxDecoration(
                      color: Colors.black87,
                      shape: BoxShape.circle,
                    ),
                    padding: const EdgeInsets.all(3),
                    child: Icon(Icons.close_rounded,
                        size: 14, color: Colors.white),
                  ),
                ),
              ),
              if (done)
                Positioned(
                  left: 4,
                  bottom: 4,
                  child: Icon(Icons.check_circle_rounded,
                      size: 16, color: const Color(0xFF3BC774)),
                ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context;
    return Scaffold(
      backgroundColor: colors.appBg,
      appBar: AppBar(
        backgroundColor: colors.appBg,
        foregroundColor: colors.appFg,
        title: Text(
          _isConvert ? 'Convert Images' : 'Remove Background',
          style: TextStyle(
            color: colors.appHeading,
            fontSize: 20,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
          children: [
            Row(
              children: [
                Icon(
                  _isConvert
                      ? Icons.swap_horiz_rounded
                      : Icons.auto_fix_high_rounded,
                  size: 18,
                  color: colors.appAccent,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _isConvert
                        ? 'Batch-convert images between JPG, PNG, WEBP, GIF, TIFF and BMP. Output is saved next to each source image.'
                        : 'Flood-fills uniform (solid/gradient-ish) backgrounds to transparent. Output is always PNG.',
                    style: TextStyle(color: colors.appFgDim, fontSize: 13),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            SfSectionLabel('Images (${_files.length})'),
            if (_files.isNotEmpty) _buildFileStrip(colors),
            if (_isConvert && _files.isNotEmpty) _buildBeforeAfterPreview(colors),
            if (_files.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Column(
                  children: [
                    Icon(Icons.image_rounded,
                        size: 56, color: colors.appFgDim.withOpacity(0.5)),
                    const SizedBox(height: 12),
                    Text(
                      'No images selected yet',
                      style: TextStyle(color: colors.appFgDim, fontSize: 14),
                    ),
                  ],
                ),
              )
            else
              ..._files.map((f) {
                final res = _results[f];
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _ResultTile(
                    path: f,
                    resultPath: res,
                    onOpen: res != null && res != '(failed)'
                        ? () => GlobalFileOpener.open(context, res)
                        : null,
                  ),
                );
              }),
            const SizedBox(height: 12),
            if (_isConvert)
              Card(
                color: colors.appBgDim,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(color: colors.appBorder),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.save_as_rounded,
                              size: 16, color: colors.appAccent),
                          const SizedBox(width: 8),
                          Text('Target format',
                              style: TextStyle(
                                  color: colors.appFg,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600)),
                        ],
                      ),
                      const SizedBox(height: 10),
                      DropdownButtonFormField<String>(
                        initialValue: _targetFormat,
                        isExpanded: true,
                        dropdownColor: colors.appBgDark,
                        iconEnabledColor: colors.appAccent,
                        decoration: InputDecoration(
                          filled: true,
                          fillColor: colors.appBg,
                          enabledBorder: OutlineInputBorder(
                            borderSide:
                                BorderSide(color: colors.appBorder),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderSide:
                                BorderSide(color: colors.appAccent),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 6),
                        ),
                        items: _formatMeta.keys
                            .map((f) => DropdownMenuItem<String>(
                                  value: f,
                                  child: Text(
                                    _formatMeta[f]!.ext.substring(1).toUpperCase(),
                                    style: TextStyle(
                                        color: colors.appFg,
                                        fontWeight: FontWeight.w600),
                                  ),
                                ))
                            .toList(),
                        onChanged: (f) =>
                            setState(() => _targetFormat = f ?? 'JPG'),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '${_formatMeta[_targetFormat]!.ext.toUpperCase()} — ${_formatMeta[_targetFormat]!.desc}',
                        style: TextStyle(
                            color: colors.appFgDim, fontSize: 12),
                      ),
                      if (_targetFormat == 'JPG') ...[
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Text('Quality',
                                style: TextStyle(
                                    color: colors.appFg, fontSize: 13)),
                            Expanded(
                              child: Slider(
                                value: _quality,
                                min: 40,
                                max: 100,
                                divisions: 12,
                                activeColor: colors.appAccent,
                                label: '${_quality.round()}',
                                onChanged: (v) =>
                                    setState(() => _quality = v),
                              ),
                            ),
                            SizedBox(
                              width: 30,
                              child: Text('${_quality.round()}',
                                  textAlign: TextAlign.right,
                                  style: TextStyle(
                                      color: colors.appFg,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600)),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              )
            else
              Card(
                color: colors.appBgDim,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(color: colors.appBorder),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text('Background strictness',
                              style:
                                  TextStyle(color: colors.appFg, fontSize: 14)),
                          const Spacer(),
                          Text(_tolerance.round().toString(),
                              style: TextStyle(
                                  color: colors.appAccent,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700)),
                        ],
                      ),
                      Slider(
                        value: _tolerance,
                        min: 8,
                        max: 96,
                        divisions: 22,
                        onChanged: (v) => setState(() => _tolerance = v),
                      ),
                      Text(
                        'Higher values also catch soft edges, but may erase subject pixels.',
                        style: TextStyle(color: colors.appFgDim, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: SfGlassButton(
                    label: 'Pick Images',
                    icon: Icons.add_photo_alternate_outlined,
                    onPressed: _running ? null : _pickFiles,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _running
                      ? Container(
                          height: 46,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: colors.appBgDark,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: colors.appBorder),
                          ),
                          child: const SfPulseLoader(),
                        )
                      : SfPrimaryButton(
                          label: _isConvert ? 'Convert' : 'Remove',
                          icon: _isConvert
                              ? Icons.swap_horiz_rounded
                              : Icons.auto_fix_high_rounded,
                          onPressed:
                              _files.isEmpty ? null : _run,
                        ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ResultTile extends StatelessWidget {
  final String path;
  final String? resultPath;
  final VoidCallback? onOpen;

  const _ResultTile({
    required this.path,
    required this.resultPath,
    this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context;
    final failed = resultPath == '(failed)';
    final done = resultPath != null && !failed;
    return SfGlowCard(
      radius: 14,
      child: ListTile(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        leading: done
            ? const Icon(Icons.check_circle_rounded, color: Color(0xFF3BC774))
            : failed
                ? const Icon(Icons.error_rounded, color: Color(0xFFE5533C))
                : Icon(Icons.hourglass_bottom_rounded, color: colors.appFgDim),
        title: Text(
          p.basename(path),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: colors.appFg, fontSize: 14),
        ),
        subtitle: Text(
          done ? 'Saved: ${p.basename(resultPath!)}' : (failed ? 'Conversion failed' : 'Queued'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: colors.appFgDim, fontSize: 12),
        ),
        trailing: done
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Before / after',
                    icon: Icon(Icons.compare_rounded,
                        color: colors.appAccent, size: 20),
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder:
                          (_) => _BeforeAfterDialog(
                            beforePath: path,
                            afterPath: resultPath!,
                          ),
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.open_in_new_rounded,
                        color: colors.appAccent, size: 20),
                    onPressed: onOpen,
                  ),
                ],
              )
            : (onOpen != null
                ? IconButton(
                    icon: Icon(Icons.open_in_new_rounded,
                        color: colors.appAccent, size: 20),
                    onPressed: onOpen,
                  )
                : null),
      ),
    );
  }
}

/// Inline before/after row for the convert screen — BEFORE shows the
/// original file, AFTER shows either the real converted result or a live
/// in-memory preview re-encoded in the selected target format.
class _BeforeAfterRow extends StatelessWidget {
  final String beforePath;
  final String? afterPath;
  final Future<Uint8List?>? livePreview;

  const _BeforeAfterRow({
    required this.beforePath,
    required this.afterPath,
    required this.livePreview,
  });

  Widget _pane({
    required Widget Function(BuildContext) builder,
    required String label,
    required BuildContext colors,
  }) {
    return Expanded(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Container(
              height: 120,
              width: double.infinity,
              color: Colors.black26,
              child: builder(colors),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            style: TextStyle(
              color: colors.appFgDim,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.8,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _pane(
          colors: colors,
          label: 'BEFORE',
          builder: (c) => Image.file(
            File(beforePath),
            fit: BoxFit.contain,
            width: double.infinity,
            cacheWidth: 512,
            errorBuilder: (context, error, stackTrace) => Center(
              child: Icon(
                Icons.broken_image_rounded,
                color: c.appFgDim,
                size: 28,
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Icon(
            Icons.arrow_forward_rounded,
            size: 18,
            color: colors.appAccent,
          ),
        ),
        Expanded(
          child: _pane(
            colors: colors,
            label: 'AFTER',
            builder: (c) {
              if (afterPath != null) {
                return Image.file(
                  File(afterPath!),
                  fit: BoxFit.contain,
                  width: double.infinity,
                  cacheWidth: 512,
                  errorBuilder: (context, error, stackTrace) => Center(
                    child: Icon(
                      Icons.broken_image_rounded,
                      color: c.appFgDim,
                      size: 28,
                    ),
                  ),
                );
              }
              return FutureBuilder<Uint8List?>(
                future: livePreview,
                builder: (context, snap) {
                  if (snap.connectionState == ConnectionState.waiting) {
                    return const Center(
                      child: SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    );
                  }
                  final bytes = snap.data;
                  if (bytes == null) {
                    return Center(
                      child: Icon(
                        Icons.image_not_supported_rounded,
                        color: c.appFgDim,
                        size: 28,
                      ),
                    );
                  }
                  return Image.memory(
                    bytes,
                    fit: BoxFit.contain,
                    width: double.infinity,
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Side-by-side before/after checkerboard preview for a processed image.
class _BeforeAfterDialog extends StatelessWidget {  final String beforePath;
  final String afterPath;

  const _BeforeAfterDialog({
    required this.beforePath,
    required this.afterPath,
  });

  Widget _pane(String path, String label, BuildContext context) {
    return Expanded(
      child: Column(
        children: [
          Text(
            label,
            style: TextStyle(
              color: context.appFgDim,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.6,
            ),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Container(
                color: Colors.black26,
                child: Image.file(
                  File(path),
                  fit: BoxFit.contain,
                  errorBuilder: (context, error, stackTrace) => Center(
                    child: Icon(Icons.broken_image_rounded,
                        color: context.appFgDim),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: context.appBgDark,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
      ),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 480),
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Before / After',
                    style: TextStyle(
                      color: context.appHeading,
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                IconButton(
                  icon: Icon(Icons.close_rounded, color: context.appFg),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 320,
              child: Row(
                children: [
                  _pane(beforePath, 'BEFORE', context),
                  const SizedBox(width: 10),
                  _pane(afterPath, 'AFTER', context),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
