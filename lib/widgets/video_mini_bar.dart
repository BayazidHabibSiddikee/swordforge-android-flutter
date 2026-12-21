import 'package:flutter/material.dart';
import 'dart:ui' as ui;
import '../theme/theme.dart';

/// Holds the state that the video mini-bar needs to show itself.
/// [VideoPlayerScreen] writes into this notifier when it starts/stops,
/// and [main.dart] reads from it to show/hide the bar.
class VideoMiniBarState {
  final String title;
  final bool playing;
  final VoidCallback onPlayPause;
  final VoidCallback onStop;
  final VoidCallback onOpen;

  const VideoMiniBarState({
    required this.title,
    required this.playing,
    required this.onPlayPause,
    required this.onStop,
    required this.onOpen,
  });
}

/// Global notifier — null means no video is active, non-null means one is.
final ValueNotifier<VideoMiniBarState?> videoMiniBarNotifier = ValueNotifier(
  null,
);

/// Compact video "now playing" bar pinned above the bottom navigation,
/// mirroring [NowPlayingMiniBar] for audio.
///
/// Tap the row → returns to the full-screen video player.
/// ▸/❚❚ → toggles play/pause without leaving the current screen.
/// ✕ → stops the video entirely and dismisses the bar.
class VideoMiniBar extends StatelessWidget {
  const VideoMiniBar({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<VideoMiniBarState?>(
      valueListenable: videoMiniBarNotifier,
      builder: (context, state, _) {
        if (state == null) return const SizedBox.shrink();
        return ClipRect(
          child: BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
            child: Material(
              color: OneDarkColors.bg.withValues(alpha: 0.6),
              child: SafeArea(
            top: false,
            child: InkWell(
              onTap: state.onOpen,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                child: Row(
                  children: [
                    Icon(Icons.videocam, color: OneDarkColors.cyan, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        state.title,
                        style: TextStyle(color: OneDarkColors.fg, fontSize: 13),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: state.playing ? 'Pause' : 'Play',
                      icon: Icon(
                        state.playing ? Icons.pause : Icons.play_arrow,
                        color: OneDarkColors.fg,
                        size: 20,
                      ),
                      onPressed: state.onPlayPause,
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: 'Stop',
                      icon: Icon(
                        Icons.close,
                        color: OneDarkColors.fgDim,
                        size: 18,
                      ),
                      onPressed: state.onStop,
                    ),
                  ],
                ),
              ),
            ),
              ),
            ),
          ),
        );
      },
    );
  }
}
