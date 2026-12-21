import 'dart:io';
import 'package:flutter/material.dart';
import 'dart:ui' as ui;
import '../services/open_with_service.dart';
import '../theme/theme.dart';
import '../utils/file_utils.dart' show FileUtils;

/// Formats that Flutter's codec can decode natively on Android.
/// SVG, HEIC, AVIF, TIFF, JXL, RAW etc. are NOT in this list — those need
/// native system apps or a codec plugin.
const _kNativeDecodable = {
  '.png',
  '.jpg',
  '.jpeg',
  '.gif',
  '.webp',
  '.bmp',
  '.ico',
  '.wbmp',
};

/// Full-screen pinch-zoom image viewer.
///
/// - Natively decodable formats (JPEG, PNG, WebP, BMP, GIF): full pinch-zoom
///   with double-tap to toggle 3×, rotate button, zoom indicator.
/// - Non-decodable formats (SVG, HEIC, AVIF, TIFF, etc.): shows the file info
///   and an "Open with…" button to hand off to a system app.
/// - Delete (trash icon): moves the image to the app-local trash or deletes it
///   permanently. The confirmation dialog honours the app-wide
///   "ask before delete" preference, and the route pops with `true` once the
///   file is gone so the caller can refresh its listing.
/// - Black background so photos read clearly in dark rooms.
class ImageViewerScreen extends StatefulWidget {
  final String filePath;

  /// Whether the delete action is offered.
  ///
  /// Set to false when the path handed over is only a throwaway copy of a file
  /// the user does not actually own at that location — e.g. documents
  /// materialised from a SAF tree into the app cache dir (`SafService`
  /// `openDocument`). Deleting the cache copy would look like a delete while
  /// the original file stays untouched.
  final bool canDelete;

  const ImageViewerScreen({
    super.key,
    required this.filePath,
    this.canDelete = true,
  });

  @override
  State<ImageViewerScreen> createState() => _ImageViewerScreenState();
}

class _ImageViewerScreenState extends State<ImageViewerScreen> {
  final TransformationController _transform = TransformationController();
  TapDownDetails? _doubleTapDetails;
  double _rotationTurns = 0.0;
  bool _loadError = false;

  /// True while a delete (trash/erase) is in flight — disables the action so a
  /// double tap can't fire two concurrent deletes.
  bool _deleting = false;

  String get _fileName => widget.filePath.split('/').last;
  String get _ext => _fileName.contains('.')
      ? '.${_fileName.split('.').last.toLowerCase()}'
      : '';

  bool get _isNativeDecodable => _kNativeDecodable.contains(_ext);

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  double get _currentScale => _transform.value.getMaxScaleOnAxis();

  void _handleDoubleTap() {
    final position = _doubleTapDetails?.localPosition;
    if (_currentScale > 1.5) {
      _transform.value = Matrix4.identity();
      return;
    }
    final scale = 3.0 / _currentScale;
    _transform.value = Matrix4.identity()
      ..translateByDouble(position?.dx ?? 0.0, position?.dy ?? 0.0, 0.0, 1.0)
      ..scaleByDouble(scale, scale, 1.0, 1.0)
      ..translateByDouble(
        -(position?.dx ?? 0.0),
        -(position?.dy ?? 0.0),
        0.0,
        1.0,
      );
  }

  void _reset() {
    setState(() => _rotationTurns = 0.0);
    _transform.value = Matrix4.identity();
  }

  // ─── Delete ───────────────────────────────────────────────────────────────

  /// Asks for confirmation (unless the user turned the "ask before delete"
  /// preference off) and then trashes or permanently erases the image.
  Future<void> _confirmDelete() async {
    if (_deleting) return;

    // Default matches the file browser: deleting means "move to trash" unless
    // the user explicitly picks the permanent option.
    var permanent = false;
    if (await FileUtils.loadDeleteConfirmation()) {
      if (!mounted) return;
      final choice = await _showDeleteDialog();
      if (choice == null || choice == 'cancel') return;
      permanent = choice == 'delete';
    }
    if (!mounted) return;
    await _deleteFile(permanent: permanent);
  }

  Future<String?> _showDeleteDialog() {
    return showDialog<String>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: OneDarkColors.bg,
        title: Text(
          'Delete "$_fileName"?',
          style: TextStyle(color: OneDarkColors.fg),
        ),
        content: Text(
          'Move to Trash keeps a restorable copy inside the app. '
          'Delete erases the file for good.',
          style: TextStyle(
            color: OneDarkColors.fgDim,
            fontSize: 12,
            height: 1.4,
          ),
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

  /// Trashes ([permanent] = false) or erases the file, then leaves the viewer.
  ///
  /// The route pops with `true` so callers know the file is gone and can
  /// refresh their listing.
  Future<void> _deleteFile({required bool permanent}) async {
    // Capture before the awaits so a disposing screen is never touched.
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    if (!mounted) return;
    setState(() => _deleting = true);
    try {
      if (permanent) {
        await FileUtils.delete(widget.filePath);
      } else {
        await FileUtils.moveToTrash(widget.filePath);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _deleting = false);
      messenger.showSnackBar(
        SnackBar(
          content: Text(_deleteFailureMessage(e)),
          backgroundColor: OneDarkColors.red,
        ),
      );
      return;
    }
    if (!mounted) return;
    messenger.showSnackBar(
      SnackBar(
        content: Text(permanent ? 'Deleted "$_fileName"' : 'Moved to trash'),
        backgroundColor: permanent ? OneDarkColors.red : OneDarkColors.amber,
      ),
    );
    // Nothing left to show — the caller refreshes its own listing.
    navigator.pop(true);
  }

  static String _deleteFailureMessage(Object e) {
    final msg = e.toString();
    if (msg.contains('Permission denied') || msg.contains('EACCES')) {
      return 'Access denied — grant "All files access" in Settings, then retry';
    }
    if (msg.contains('No such file') || msg.contains('ENOENT')) {
      return 'File not found — it may already be deleted';
    }
    return 'Delete failed: ${msg.split(':').last.trim()}';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final zoomed = _currentScale > 1.05 || _rotationTurns != 0.0;

    return Scaffold(
      backgroundColor: Colors.black,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.black.withValues(alpha: 0.5),
        elevation: 0,
        flexibleSpace: ClipRect(
          child: BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: 10, sigmaY: 10),
            child: Container(color: Colors.transparent),
          ),
        ),
        foregroundColor: Colors.white,
        iconTheme: const IconThemeData(color: Colors.white),
        title: Text(
          _fileName,
          style: const TextStyle(fontSize: 13, color: Colors.white),
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          if (_isNativeDecodable && !_loadError) ...[
            if (zoomed)
              Center(
                child: Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: Text(
                    '${(_currentScale * 100).toStringAsFixed(0)}%'
                    '${_rotationTurns == 0.0 ? '' : ' · ${(_rotationTurns.abs() * 90).toStringAsFixed(0)}°'}',
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                ),
              ),
            IconButton(
              icon: const Icon(Icons.rotate_90_degrees_ccw, size: 20),
              tooltip: 'Rotate',
              onPressed: () => setState(() {
                _rotationTurns = ((_rotationTurns + 0.25) % 1.0 + 1.0) % 1.0;
              }),
            ),
            IconButton(
              icon: const Icon(Icons.refresh, size: 20),
              tooltip: 'Reset',
              onPressed: zoomed ? _reset : null,
            ),
          ],
          IconButton(
            icon: const Icon(Icons.open_in_new, size: 20),
            tooltip: 'Open with…',
            onPressed: () {
              try {
                OpenWithService.openDefault(widget.filePath);
              } catch (_) {}
            },
          ),
          if (widget.canDelete)
            _deleting
                ? const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 14),
                    child: Center(
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  )
                : IconButton(
                    icon: const Icon(Icons.delete_outline, size: 20),
                    tooltip: 'Delete',
                    onPressed: _confirmDelete,
                  ),
        ],
      ),
      body: _isNativeDecodable && !_loadError
          ? _buildZoomableImage(cs)
          : _buildUnsupportedFallback(cs),
    );
  }

  Widget _buildZoomableImage(ColorScheme cs) {
    return GestureDetector(
      onDoubleTapDown: (d) => _doubleTapDetails = d,
      onDoubleTap: _handleDoubleTap,
      child: InteractiveViewer(
        transformationController: _transform,
        minScale: 0.5,
        maxScale: 8.0,
        panEnabled: true,
        child: Center(
          child: RotatedBox(
            quarterTurns: (_rotationTurns * 4).round() % 4,
            child: Hero(
              tag: widget.filePath,
              child: Image.file(
                File(widget.filePath),
              fit: BoxFit.contain,
              // No cacheWidth cap — full resolution for sharp pinch-zoom at 8×.
              errorBuilder: (context2, err, stack) {
                // Rendering failed for a format that Flutter claimed to support;
                // switch to the unsupported fallback.
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) setState(() => _loadError = true);
                });
                return const SizedBox.shrink();
              },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildUnsupportedFallback(ColorScheme cs) {
    final file = File(widget.filePath);
    final size = file.existsSync()
        ? _formatSize(file.lengthSync())
        : 'unknown size';
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.image_not_supported,
              size: 72,
              color: Colors.white.withValues(alpha: 0.4),
            ),
            const SizedBox(height: 20),
            Text(
              _fileName,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              '${_ext.toUpperCase().replaceAll('.', '')} · $size',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.6),
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _ext == '.svg'
                  ? 'SVG files require a dedicated viewer app.'
                  : _ext == '.heic' || _ext == '.heif'
                  ? 'HEIC/HEIF files require a system gallery app.'
                  : _ext == '.avif'
                  ? 'AVIF files require a dedicated viewer app.'
                  : 'This image format cannot be rendered in-app.',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.5),
                fontSize: 12,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: () {
                try {
                  OpenWithService.openDefault(widget.filePath);
                } catch (e) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('No app found to open $_ext files'),
                      backgroundColor: cs.error,
                    ),
                  );
                }
              },
              icon: const Icon(Icons.open_in_new),
              label: const Text('Open with…'),
            ),
          ],
        ),
      ),
    );
  }

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}
