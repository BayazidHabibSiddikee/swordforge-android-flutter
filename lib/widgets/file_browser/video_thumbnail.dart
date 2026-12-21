import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../../utils/file_utils.dart' show FileItem;
import '../../utils/video_thumb_cache.dart';

/// Grid-tile video thumbnail: shows the cached frame extracted by
/// [VideoThumbCache] (persisted across sessions) with a play glyph overlay.
/// Falls back to the generic video icon when extraction fails.
class VideoThumbnail extends StatefulWidget {
  final String path;
  final FileItem item;
  const VideoThumbnail({super.key, required this.path, required this.item});

  @override
  State<VideoThumbnail> createState() => _VideoThumbnailState();
}

class _VideoThumbnailState extends State<VideoThumbnail> {
  late final Future<Uint8List?> _future = VideoThumbCache.load(widget.path);

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 72,
      height: 72,
      child: Stack(
        fit: StackFit.expand,
        children: [
          FutureBuilder<Uint8List?>(
            future: _future,
            builder: (context, snap) {
              final bytes = snap.data;
              if (bytes != null) {
                return Image.memory(
                  bytes,
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                );
              }
              return Container(
                color: Colors.black26,
                child: Icon(
                  widget.item.icon,
                  size: 32,
                  color: widget.item.iconColor,
                ),
              );
            },
          ),
          const Center(
            child: Icon(Icons.play_circle, size: 36, color: Colors.white70),
          ),
        ],
      ),
    );
  }
}
