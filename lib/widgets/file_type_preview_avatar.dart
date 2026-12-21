import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../utils/video_thumb_cache.dart';

/// Type-aware leading preview for file rows.
///
/// - images: real image bytes
/// - videos: cached extracted frame (VideoThumbCache, persisted)
/// - everything else: type-colored icon on a soft tinted disc
///
/// Never blocks the list — image/video failures fall back to the icon.
class FileTypePreviewAvatar extends StatefulWidget {
  final String path;
  final String? name;
  final double size;

  const FileTypePreviewAvatar({
    super.key,
    required this.path,
    this.name,
    this.size = 44,
  });

  @override
  State<FileTypePreviewAvatar> createState() => _FileTypePreviewAvatarState();
}

class _FileTypePreviewAvatarState extends State<FileTypePreviewAvatar> {
  Future<Uint8List?>? _videoFuture;
  bool _isVideo = false;
  bool _isImage = false;

  @override
  void initState() {
    super.initState();
    final ext = _extensionOf(widget.name ?? widget.path);
    _isImage = const [
      '.jpg', '.jpeg', '.png', '.gif', '.webp', '.bmp', '.heic',
    ].contains(ext);
    _isVideo = const ['.mp4', '.mkv', '.avi', '.mov', '.webm'].contains(ext);
    if (_isVideo) {
      _videoFuture = VideoThumbCache.load(widget.path);
    }
  }

  static String _extensionOf(String p) {
    final last = p.split(Platform.pathSeparator).last;
    final dot = last.lastIndexOf('.');
    if (dot < 0) return '';
    return last.substring(dot).toLowerCase();
  }

  @override
  Widget build(BuildContext context) {
    if (_isImage) {
      return SizedBox(
        width: widget.size,
        height: widget.size,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(widget.size * 0.22),
          child: Image.file(
            File(widget.path),
            fit: BoxFit.cover,
            cacheWidth: (widget.size * 2).round(),
            errorBuilder: (_, _, _) => _iconFallback(context),
          ),
        ),
      );
    }
    if (_isVideo) {
      return SizedBox(
        width: widget.size,
        height: widget.size,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(widget.size * 0.22),
          child: FutureBuilder<Uint8List?>(
            future: _videoFuture,
            builder: (context, snap) {
              final bytes = snap.data;
              if (bytes != null) {
                return Image.memory(
                  bytes,
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                );
              }
              return _iconFallback(context);
            },
          ),
        ),
      );
    }
    return _iconFallback(context);
  }

  Widget _iconFallback(BuildContext context) {
    final ext = _extensionOf(widget.name ?? widget.path);
    final color = sfFileTypeColor(ext, context);
    final icon = sfFileTypeIcon(ext);
    return Container(
      width: widget.size,
      height: widget.size,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(widget.size * 0.22),
      ),
      child: Icon(icon, color: color, size: widget.size * 0.5),
    );
  }
}
