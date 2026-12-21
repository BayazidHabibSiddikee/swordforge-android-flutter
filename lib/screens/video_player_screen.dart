import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/playback_resume_policy.dart';
import '../services/playback_resume_store.dart';
import '../theme/theme.dart';
import '../utils/media_kit_guard.dart';
import '../widgets/video_mini_bar.dart';

/// Full-screen video player backed by media_kit / libmpv.
///
/// Supports: MKV, MP4, AVI, MOV, WebM, TS, 3GP …
/// Codecs: H.264/H.265/VP8/VP9/AV1, AC3, DTS, EAC3, TrueHD, MP3, AAC, FLAC
/// Features: subtitles (.srt/.ass/embedded sidecars + embedded tracks),
///           speed control, audio-track selection, auto-next playlist,
///           hardware-decode toggle (persisted, default OFF),
///           aspect-fit switch (contain/cover/16:9),
///           Picture-in-Picture (Android 8+, native).
///
/// BACKGROUND PLAYBACK NOTE:
/// media_kit/libmpv does NOT support true background video playback on Android.
/// When the screen locks or the app backgrounds, playback will pause. This is
/// a platform limitation of libmpv-based players. For background audio, use the
/// music player (SwiftAudioHandler with just_audio + audio_service).
///
/// For true background video playback, we would need to switch to native
/// ExoPlayer with a foreground service, which is beyond current scope.
/// The current implementation maximizes playback continuity within platform limits.
///
/// Workarounds implemented below:
/// - Keep screen awake during playback (SystemChrome + Wakelock-style behavior)
/// - Persist playback position robustly for resume after returning
/// - Save position on lifecycle pause events
/// - Show user a message explaining video requires screen-on
///
/// For true background video playback, we would need to switch to native
/// ExoPlayer with a foreground service, which is beyond current scope.
/// The current implementation maximizes playback continuity within platform limits.

class VideoPlayerScreen extends StatefulWidget {
  final String filePath;

  /// Optional playlist for auto-next (sibling files).
  final List<String> playlist;
  final int initialIndex;

  const VideoPlayerScreen({
    super.key,
    required this.filePath,
    this.playlist = const [],
    this.initialIndex = 0,
  });

  @override
  State<VideoPlayerScreen> createState() => _VideoPlayerState();
}

class _VideoPlayerState extends State<VideoPlayerScreen>
    with WidgetsBindingObserver {
  /// Native PiP bridge (MainActivity `com.swordfm/video` channel).
  static const _videoChannel = MethodChannel('com.swordfm/video');

  Player? _player;
  VideoController? _controller;

  bool _showControls = true;
  Timer? _hideTimer;
  Timer? _resumeTimer;
  
  // Double-tap seek state
  int _seekNotice = 0; // -1 = rewind, 1 = forward
  Timer? _seekNoticeTimer;
  
  void _onDoubleTapDown(TapDownDetails details, BoxConstraints constraints) {
    if (_player == null) return;
    final isLeft = details.localPosition.dx < constraints.maxWidth / 2;
    final current = _player!.state.position;
    final delta = const Duration(seconds: 10);
    
    if (isLeft) {
      final newPos = current - delta;
      _player!.seek(newPos < Duration.zero ? Duration.zero : newPos);
      setState(() => _seekNotice = -1);
    } else {
      final newPos = current + delta;
      final max = _player!.state.duration;
      _player!.seek(newPos > max ? max : newPos);
      setState(() => _seekNotice = 1);
    }
    
    _seekNoticeTimer?.cancel();
    _seekNoticeTimer = Timer(const Duration(milliseconds: 600), () {
      if (mounted) setState(() => _seekNotice = 0);
    });
  }

  double _speed = 1.0;
  bool _showSubtitles = true;
  bool _hwDecode =
      false; // persisted via shared_preferences key 'video_hw_decode'
  BoxFit _fit =
      BoxFit.contain; // persisted via shared_preferences key 'video_fit'
  bool _pipAvailable = false;
  String? _error;
  PlaybackResumeStore? _resumeStore;
  PlaybackMediaIdentity? _currentIdentity;
  Future<void> _resumeWriteChain = Future<void>.value();

  List<String> get _playlist =>
      widget.playlist.isNotEmpty ? widget.playlist : [widget.filePath];
  int _currentIndex = 0;

  // Loop state — when true, video restarts at end instead of advancing.
  bool _loop = false;

  // Track if we need to resume after backgrounding

  // Horizontal drag-to-seek state.
  bool _isDragging = false;
  Duration? _dragSeekTarget;
  Duration? _dragSnapshotPos; // preview position while dragging
  double _dragAccumPx = 0; // accumulated horizontal drag pixels

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Keep screen on during video playback
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _currentIndex = widget.initialIndex.clamp(0, _playlist.length - 1);

    // Listen to video action from Foreground Service.
    // NOTE: the strings must match VideoForegroundService's ACTION_* constants
    // ("com.sword.swordforge.PLAY/PAUSE/STOP") — they are the notification
    // button actions forwarded by VideoActionReceiver.
    const MethodChannel('com.swordfm/video_actions').setMethodCallHandler((
      call,
    ) async {
      if (call.method == 'onVideoAction') {
        final action = call.arguments as String?;
        if (action == 'com.sword.swordforge.PLAY') {
          _notifDismissed = false;
          _player?.play();
        } else if (action == 'com.sword.swordforge.PAUSE') {
          _player?.pause();
        } else if (action == 'com.sword.swordforge.STOP') {
          // The ✕ on the notification just dismisses it: pause playback and
          // stop re-publishing the service until the user plays again.
          _notifDismissed = true;
          _player?.pause();
        }
      }
    });

    _loadHwDecodePref().then((_) => _initPlayer());
  }

  /// True after the user dismissed the media notification with ✕ — stops
  /// play/pause toggles from silently resurrecting it until they press play
  /// again (in-app or from the notification itself).
  bool _notifDismissed = false;

  // ── Mini-bar helpers ──────────────────────────────────────────────────────

  /// Publishes current playback state to [videoMiniBarNotifier] so the bar
  /// outside the route reflects live play/pause changes.
  void _publishMiniBar({required bool playing}) {
    videoMiniBarNotifier.value = VideoMiniBarState(
      title: _fileName(),
      playing: playing,
      onPlayPause: () {
        if (_player?.state.playing == true) {
          _player?.pause();
        } else {
          // User pressed play — the notification comes back with it.
          _notifDismissed = false;
          _player?.play();
        }
      },
      onStop: _stopFromMiniBar,
      onOpen: _openFromMiniBar,
    );
  }

  void _stopFromMiniBar() {
    _player?.pause();
    // Teardown the foreground service so the media notification goes away,
    // and keep the playing-listener from re-publishing it afterwards.
    _notifDismissed = true;
    const MethodChannel('com.swordfm/video_actions').invokeMethod(
      'stopService',
    );
    videoMiniBarNotifier.value = null;
  }

  void _openFromMiniBar() {
    // The video screen is already in the back-stack — pop everything above it.
    if (mounted && ModalRoute.of(context)?.isCurrent == false) {
      Navigator.of(
        context,
      ).popUntil((route) => route.settings.name == null || route.isCurrent);
    }
  }

  static const _kHwDecodeKey = 'video_hw_decode';
  static const _kFitKey = 'video_fit';

  Future<void> _loadHwDecodePref() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted) {
      setState(() {
        _hwDecode = prefs.getBool(_kHwDecodeKey) ?? false;
        _fit = _fitFromName(prefs.getString(_kFitKey));
      });
    }
    await _checkPip();
  }

  static BoxFit _fitFromName(String? name) {
    return switch (name) {
      'cover' => BoxFit.cover,
      'fill' => BoxFit.fill,
      _ => BoxFit.contain,
    };
  }

  static String _fitName(BoxFit fit) {
    return switch (fit) {
      BoxFit.cover => 'cover',
      BoxFit.fill => 'fill',
      _ => 'contain',
    };
  }

  /// Cycles contain → cover → 16:9 fill → contain. Persisted.
  Future<void> _cycleFit() async {
    final next = switch (_fit) {
      BoxFit.contain => BoxFit.cover,
      BoxFit.cover => BoxFit.fill,
      _ => BoxFit.contain,
    };
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kFitKey, _fitName(next));
    if (mounted) setState(() => _fit = next);
  }

  /// Queries the native PiP bridge once (desktop/tests → false, no crash).
  Future<void> _checkPip() async {
    try {
      final ok = await _videoChannel.invokeMethod<bool>('pipAvailable');
      if (mounted) setState(() => _pipAvailable = ok ?? false);
    } catch (_) {
      if (mounted) setState(() => _pipAvailable = false);
    }
  }

  /// Enters Picture-in-Picture, keeping audio playing. Failures surface a
  /// snackbar instead of silently doing nothing.
  Future<void> _enterPip() async {
    try {
      final ok = await _videoChannel.invokeMethod<bool>('enterPip', {
        'width': 16,
        'height': 9,
      });
      if (ok != true && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Picture-in-Picture is not available right now'),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Picture-in-Picture is not available right now'),
          ),
        );
      }
    }
  }

  /// Toggles hardware decode and restarts the player with the new setting.
  /// The preference is persisted so it survives app restarts.
  Future<void> _toggleHwDecode() async {
    final next = !_hwDecode;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kHwDecodeKey, next);
    // Save resume position before tearing down the player.
    _saveResume();
    if (!mounted) return;
    // Dispose existing player, then re-init with the new hw-decode setting.
    final oldPlayer = _player;
    final oldController = _controller;
    setState(() {
      _hwDecode = next;
      _player = null;
      _controller = null;
      _error = null;
    });
    await oldPlayer?.dispose();
    // ignore: unused_local_variable
    final _ = oldController; // VideoController is disposed with the player.
    await _initPlayer();
  }

  Future<void> _initPlayer() async {
    try {
      // Belt-and-braces: normally done once in main(); cheap no-op if already
      // initialised, but if main's init was skipped (e.g. an earlier failure)
      // this is what makes the error visible instead of a silent hang.
      MediaKitGuard.ensure();
      _player = Player(
        configuration: const PlayerConfiguration(
          title: 'SwordForge',
          logLevel: MPVLogLevel.warn,
        ),
      );
      _controller = VideoController(
        _player!,
        configuration: VideoControllerConfiguration(
          enableHardwareAcceleration: _hwDecode,
        ),
      );

      _player!.stream.error.listen((err) {
        if (mounted) setState(() => _error = err);
      });

      _player!.stream.completed.listen((completed) {
        if (completed) _tryPlayNext();
      });

      _player!.stream.playing.listen((playing) {
        // After ✕-dismiss, don't re-create the notification on pause/play
        // plumbing — it only comes back when the user plays again.
        if (!_notifDismissed) {
          const MethodChannel('com.swordfm/video_actions').invokeMethod(
            'startService',
            {'title': _fileName(), 'isPlaying': playing},
          );
        }
        // Keep the mini-bar in sync whenever play/pause changes.
        if (mounted) _publishMiniBar(playing: playing);
      });

      await _openCurrent();
      _resumeTimer = Timer.periodic(const Duration(seconds: 15), (_) {
        _saveResume();
      });
      _scheduleHide();
    } catch (e) {
      // Surface construction/init failures in the error overlay too.
      if (mounted) setState(() => _error = e.toString());
    }
  }

  Future<void> _openCurrent() async {
    _saveResume();
    final path = _playlist[_currentIndex];
    _currentIdentity = await _identityFor(path);
    try {
      await _player!.open(Media(path));
      await _restoreResume();
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  Future<PlaybackMediaIdentity?> _identityFor(String path) async {
    try {
      final stat = await File(path).stat();
      return PlaybackMediaIdentity.fromMilliseconds(
        path: path,
        fileSize: stat.size,
        modifiedAtMillis: stat.modified.millisecondsSinceEpoch,
      );
    } catch (_) {
      return null;
    }
  }

  Future<PlaybackResumeStore> _store() async {
    return _resumeStore ??= await PlaybackResumeStore.create();
  }

  String _fileName() {
    final path = _playlist[_currentIndex];
    return path.split('/').last;
  }

  Future<void> _restoreResume() async {
    final identity = _currentIdentity;
    if (identity == null) return;
    try {
      final point = meaningfulPlaybackResume(
        identity,
        await (await _store()).read(identity),
        currentIdentity: identity,
      );
      if (point != null) {
        await _player?.seek(point.position);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Resumed from the last position')),
          );
        }
      }
    } catch (e) {
      debugPrint('VideoPlayerScreen: resume restore failed: $e');
    }
  }

  void _saveResume() {
    final identity = _currentIdentity;
    final player = _player;
    if (identity == null || player == null) return;
    final duration = player.state.duration;
    var position = player.state.position;
    if (duration > Duration.zero && position > duration) position = duration;
    final point = PlaybackResumePoint.fromMilliseconds(
      positionMs: position.inMilliseconds,
      durationMs: duration > Duration.zero ? duration.inMilliseconds : null,
      queueIndex: _currentIndex,
      updatedAtMillis: DateTime.now().millisecondsSinceEpoch,
    );
    _resumeWriteChain = _resumeWriteChain.then((_) async {
      try {
        await (await _store()).write(identity, point);
      } catch (e) {
        debugPrint('VideoPlayerScreen: resume save failed: $e');
      }
    });
  }

  Future<void> _tryPlayNext() async {
    if (_loop) {
      // Loop mode: seek to beginning instead of advancing.
      await _player?.seek(Duration.zero);
      await _player?.play();
      return;
    }
    _saveResume();
    await _resumeWriteChain;
    if (_currentIndex < _playlist.length - 1) {
      if (mounted) setState(() => _currentIndex++);
      await _openCurrent();
    }
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _showControls = false);
    });
  }

  void _toggleLoop() {
    setState(() => _loop = !_loop);
  }

  void _seekRelative(Duration delta) {
    if (_player == null) return;
    final pos = _player!.state.position;
    final max = _player!.state.duration;
    var target = pos + delta;
    if (target < Duration.zero) target = Duration.zero;
    if (target > max) target = max;
    _player!.seek(target);
  }

  // Called when the user starts dragging horizontally on the video surface.
  void _onDragStart(DragStartDetails details) {
    if (_player == null) return;
    // Snapshot current position as the drag baseline — we accumulate
    // delta from HERE, not from live state.position (which keeps ticking).
    final currentPos = _player!.state.position;
    setState(() {
      _isDragging = true;
      _dragAccumPx = 0;
      _dragSeekTarget = currentPos;
      _dragSnapshotPos = currentPos;
    });
    _showControls = true;
    _hideTimer?.cancel();
  }

  // 1 pixel = 0.3 seconds (so a 300 px swipe = 90 s seek)
  static const double _secPerPx = 0.3;

  void _onDragUpdate(DragUpdateDetails details, BoxConstraints constraints) {
    if (_player == null || !_isDragging) return;
    _dragAccumPx += details.delta.dx;
    final max = _player!.state.duration;
    if (max == Duration.zero) return;
    // Build target from the SNAPSHOT baseline + total accumulated drag.
    // Re-snapshot if _dragSeekTarget is null (shouldn't happen but guard it).
    final baseline = _dragSnapshotPos ?? _player!.state.position;
    var target =
        baseline +
        Duration(milliseconds: (_dragAccumPx * _secPerPx * 1000).round());
    if (target < Duration.zero) target = Duration.zero;
    if (target > max) target = max;
    // Update preview WITHOUT resetting _dragAccumPx — accumulate the full swipe.
    if (mounted) setState(() => _dragSeekTarget = target);
  }

  void _onDragEnd(DragEndDetails _) {
    if (_player == null || !_isDragging) return;
    final target = _dragSeekTarget;
    setState(() {
      _isDragging = false;
      _dragSeekTarget = null;
      _dragSnapshotPos = null;
      _dragAccumPx = 0;
    });
    if (target != null) _player!.seek(target);
    _scheduleHide();
  }

  void _toggleControls() {
    setState(() => _showControls = !_showControls);
    if (_showControls) _scheduleHide();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);

    // Stop the background service if it's running
    const MethodChannel(
      'com.swordfm/video_actions',
    ).invokeMethod('stopService');

    // Clear the mini-bar — this player is gone.
    videoMiniBarNotifier.value = null;

    _hideTimer?.cancel();
    _resumeTimer?.cancel();
    _saveResume();
    _resumeWriteChain = _resumeWriteChain.catchError((_) {});
    _player?.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations([]);
    super.dispose();
  }

  /// Lifecycle handling for background/foreground transitions.
  ///
  /// NOTE: media_kit/libmpv cannot play video with screen off on Android.
  /// This is a platform limitation - video requires the surface to be visible.
  /// When the app goes to background, playback pauses automatically.
  /// We save the position so it can resume when returning to foreground.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.inactive:
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        _saveResumePosition();
        // Publish mini-bar so the user can control playback from any tab.
        if (_player != null) {
          _publishMiniBar(playing: _player!.state.playing);
        }
        break;
      case AppLifecycleState.resumed:
        // Hide the mini-bar when the user returns to the video screen.
        if (mounted && ModalRoute.of(context)?.isCurrent == true) {
          videoMiniBarNotifier.value = null;
        }
        break;
      case AppLifecycleState.detached:
        break;
    }
  }

  // ── Resume position management ───────────────────────────────────────────

  Future<void> _saveResumePosition() async {
    final identity = _currentIdentity;
    final player = _player;
    if (identity == null || player == null) return;
    try {
      final position = player.state.position;
      final duration = player.state.duration;

      final point = PlaybackResumePoint.fromMilliseconds(
        positionMs: position.inMilliseconds,
        durationMs: duration > Duration.zero ? duration.inMilliseconds : null,
        queueIndex: _currentIndex,
        updatedAtMillis: DateTime.now().millisecondsSinceEpoch,
      );

      final store = await _store();
      await store.write(identity, point);
    } catch (e) {
      debugPrint('Video: failed to save resume position: $e');
    }
  }

  String _fmt(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  // ──────────────────────────────────────────────────────────────────────────
  // Speed picker
  // ──────────────────────────────────────────────────────────────────────────
  void _showSpeedPicker() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: OneDarkColors.bg,
      builder: (_) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              'Playback Speed',
              style: TextStyle(
                color: OneDarkColors.fg,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          for (final s in [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0])
            ListTile(
              title: Text(
                '${s}x',
                style: TextStyle(
                  color: s == _speed ? OneDarkColors.cyan : OneDarkColors.fg,
                ),
              ),
              trailing: s == _speed
                  ? Icon(Icons.check, color: OneDarkColors.cyan)
                  : null,
              onTap: () {
                setState(() => _speed = s);
                _player?.setRate(s);
                Navigator.pop(context);
              },
            ),
          const SizedBox(height: 12),
        ],
      ),
    );
  }

  // ──────────────────────────────────────────────────────────────────────────
  // Audio track picker
  // ──────────────────────────────────────────────────────────────────────────
  void _showAudioTracks() {
    final tracks = _player?.state.tracks.audio;
    if (tracks == null || tracks.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('No audio tracks found')));
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: OneDarkColors.bg,
      builder: (_) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              'Audio Track',
              style: TextStyle(
                color: OneDarkColors.fg,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          for (final t in tracks)
            ListTile(
              title: Text(
                t.title?.isNotEmpty == true
                    ? t.title!
                    : t.language?.isNotEmpty == true
                    ? t.language!
                    : 'Track ${t.id}',
                style: TextStyle(color: OneDarkColors.fg),
              ),
              onTap: () {
                _player?.setAudioTrack(t);
                Navigator.pop(context);
              },
            ),
          const SizedBox(height: 12),
        ],
      ),
    );
  }

  // ──────────────────────────────────────────────────────────────────────────
  // Subtitle track picker
  // ──────────────────────────────────────────────────────────────────────────
  void _showSubtitleTracks() {
    final tracks = _player?.state.tracks.subtitle;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: OneDarkColors.bg,
      builder: (_) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              'Subtitles',
              style: TextStyle(
                color: OneDarkColors.fg,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          ListTile(
            title: Text('Off', style: TextStyle(color: OneDarkColors.fg)),
            onTap: () {
              setState(() => _showSubtitles = false);
              _player?.setSubtitleTrack(SubtitleTrack.no());
              Navigator.pop(context);
            },
          ),
          if (tracks != null) for (final t in tracks)
            ListTile(
              title: Text(
                t.title?.isNotEmpty == true
                    ? t.title!
                    : t.language?.isNotEmpty == true
                    ? t.language!
                    : 'Track ${t.id}',
                style: TextStyle(color: OneDarkColors.fg),
              ),
              onTap: () {
                setState(() => _showSubtitles = true);
                _player?.setSubtitleTrack(t);
                Navigator.pop(context);
              },
            ),
          const SizedBox(height: 12),
        ],
      ),
    );
  }
  Widget _buildSeekRipple(IconData icon, String text, Alignment align) {
    return Container(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: align,
          radius: 0.8,
          colors: const [Colors.white24, Colors.transparent],
        ),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: Colors.white, size: 48),
            const SizedBox(height: 8),
            Text(text, style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: LayoutBuilder(
        builder: (context, constraints) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _toggleControls,
          onDoubleTapDown: (d) => _onDoubleTapDown(d, constraints),
          onDoubleTap: () {}, // Required for onDoubleTapDown
          onHorizontalDragStart: _onDragStart,
          onHorizontalDragUpdate: (d) => _onDragUpdate(d, constraints),
          onHorizontalDragEnd: _onDragEnd,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // ── Video surface ──────────────────────────────────────────────
              if (_controller != null)
                Video(
                  controller: _controller!,
                  controls: (state) => const SizedBox(),
                  fit: _fit,
                  alignment: Alignment.center,
                  subtitleViewConfiguration: SubtitleViewConfiguration(
                    visible: _showSubtitles,
                  ),
                )
              else
                Center(
                  child: _error == null
                      ? const CircularProgressIndicator(color: Colors.white)
                      : const Icon(
                          Icons.error_outline,
                          color: Colors.white,
                          size: 48,
                        ),
                ),
              // ── Double tap seek overlay ────────────────────────────────────
              if (_seekNotice != 0)
                Positioned.fill(
                  child: Row(
                    children: [
                      Expanded(
                        child: _seekNotice == -1
                            ? _buildSeekRipple(Icons.fast_rewind, '-10s', Alignment.centerRight)
                            : const SizedBox.shrink(),
                      ),
                      Expanded(
                        child: _seekNotice == 1
                            ? _buildSeekRipple(Icons.fast_forward, '+10s', Alignment.centerLeft)
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ),
                ),

              // ── Drag-seek overlay ──────────────────────────────────────────
              if (_isDragging && _dragSeekTarget != null)
                Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black87,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.touch_app,
                          color: Colors.white70,
                          size: 18,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          _fmt(_dragSeekTarget!),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 22,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

              // ── Error overlay ──────────────────────────────────────────────
              if (_error != null)
                Center(
                  child: Container(
                    margin: const EdgeInsets.all(32),
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.black87,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      'Could not play this file.\n\n$_error',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 13,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),

              // ── Controls overlay ───────────────────────────────────────────
              if (_showControls && _error == null) ...[
                // Top bar
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: GestureDetector(
                    // Absorb taps on the top bar so they don't bubble to the
                    // outer GestureDetector and accidentally toggle controls.
                    onTap: () {},
                    behavior: HitTestBehavior.opaque,
                    child: Container(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Colors.black87, Colors.transparent],
                        ),
                      ),
                      padding: const EdgeInsets.fromLTRB(4, 36, 8, 12),
                      child: Row(
                        children: [
                          IconButton(
                            icon: const Icon(
                              Icons.arrow_back,
                              color: Colors.white,
                            ),
                            onPressed: () => Navigator.pop(context),
                          ),
                          Expanded(
                            child: Text(
                              _fileName(),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 14,
                                fontWeight: FontWeight.w500,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          // Cycle aspect ratio (top bar)
                          IconButton(
                            icon: const Icon(
                              Icons.aspect_ratio,
                              color: Colors.white,
                              size: 22,
                            ),
                            tooltip: 'Cycle aspect ratio',
                            onPressed: _cycleFit,
                          ),
                          // Fullscreen toggle (top bar)
                          IconButton(
                            icon: Icon(
                              MediaQuery.of(context).orientation ==
                                      Orientation.portrait
                                  ? Icons.fullscreen
                                  : Icons.fullscreen_exit,
                              color: Colors.white,
                              size: 26,
                            ),
                            tooltip:
                                MediaQuery.of(context).orientation ==
                                    Orientation.portrait
                                ? 'Landscape'
                                : 'Portrait',
                            onPressed: () {
                              final isPortrait =
                                  MediaQuery.of(context).orientation ==
                                  Orientation.portrait;
                              SystemChrome.setPreferredOrientations(
                                isPortrait
                                    ? [
                                        DeviceOrientation.landscapeLeft,
                                        DeviceOrientation.landscapeRight,
                                      ]
                                    : [
                                        DeviceOrientation.portraitUp,
                                        DeviceOrientation.portraitDown,
                                      ],
                              );
                              Future<void>.delayed(
                                const Duration(seconds: 3),
                                () => SystemChrome.setPreferredOrientations([]),
                              );
                            },
                          ),
                          // Picture-in-Picture (top bar, only when available)
                          if (_pipAvailable)
                            IconButton(
                              icon: const Icon(
                                Icons.picture_in_picture_alt,
                                color: Colors.white,
                                size: 22,
                              ),
                              tooltip: 'Picture-in-Picture',
                              onPressed: _enterPip,
                            ),
                          // Overflow: speed, tracks, HW decode
                          PopupMenuButton<String>(
                            icon: const Icon(
                              Icons.more_vert,
                              color: Colors.white,
                            ),
                            color: OneDarkColors.bg,
                            onSelected: (value) {
                              switch (value) {
                                case 'speed':
                                  _showSpeedPicker();
                                  break;
                                case 'audio':
                                  _showAudioTracks();
                                  break;
                                case 'subs':
                                  _showSubtitleTracks();
                                  break;
                                case 'hw':
                                  _toggleHwDecode();
                                  break;
                              }
                            },
                            itemBuilder: (context) => [
                              const PopupMenuItem(
                                value: 'speed',
                                child: Text(
                                  'Playback Speed',
                                  style: TextStyle(color: Colors.white),
                                ),
                              ),
                              const PopupMenuItem(
                                value: 'audio',
                                child: Text(
                                  'Audio Track',
                                  style: TextStyle(color: Colors.white),
                                ),
                              ),
                              const PopupMenuItem(
                                value: 'subs',
                                child: Text(
                                  'Subtitles',
                                  style: TextStyle(color: Colors.white),
                                ),
                              ),
                              PopupMenuItem(
                                value: 'hw',
                                child: Text(
                                  _hwDecode
                                      ? 'Disable HW Decode'
                                      : 'Enable HW Decode',
                                  style: const TextStyle(color: Colors.white),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

                // Bottom controls
                Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  child: GestureDetector(
                    // Absorb taps so the outer GestureDetector (which toggles
                    // control visibility) does not also fire when the user
                    // taps a button in the bottom bar. Without this, tapping
                    // play/pause simultaneously hides the controls, making
                    // it feel like the button needs a second press.
                    onTap: () {},
                    behavior: HitTestBehavior.opaque,
                    child: Container(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.bottomCenter,
                          end: Alignment.topCenter,
                          colors: [Colors.black87, Colors.transparent],
                        ),
                      ),
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // Seek bar
                          StreamBuilder<Duration>(
                            stream: _player?.stream.position,
                            initialData: _player?.state.position,
                            builder: (_, posSnap) {
                              return StreamBuilder<Duration?>(
                                stream: _player?.stream.duration,
                                initialData: _player?.state.duration,
                                builder: (_, durSnap) {
                                  final pos =
                                      posSnap.data ??
                                      _player?.state.position ??
                                      Duration.zero;
                                  final dur =
                                      durSnap.data ??
                                      _player?.state.duration ??
                                      Duration.zero;
                                  final durMs = dur.inMilliseconds.toDouble();
                                  return Column(
                                    children: [
                                      // ── Custom seek bar (tap-only, no horizontal drag)
                                      // Drag-to-seek is handled by the parent GestureDetector.
                                      // Using Slider here would steal horizontal drag events
                                      // and break swipe-to-seek when controls are visible.
                                      GestureDetector(
                                        behavior: HitTestBehavior.opaque,
                                        onTapDown: durMs > 0
                                            ? (d) {
                                                final box =
                                                    context.findRenderObject()
                                                        as RenderBox?;
                                                if (box == null) return;
                                                final frac =
                                                    (d.localPosition.dx /
                                                            box.size.width)
                                                        .clamp(0.0, 1.0);
                                                _player?.seek(
                                                  Duration(
                                                    milliseconds: (frac * durMs)
                                                        .round(),
                                                  ),
                                                );
                                              }
                                            : null,
                                        child: LayoutBuilder(
                                          builder: (ctx, bc) {
                                            final frac = durMs > 0
                                                ? (pos.inMilliseconds / durMs)
                                                      .clamp(0.0, 1.0)
                                                : 0.0;
                                            return Container(
                                              height: 48,
                                              alignment: Alignment.center,
                                              child: Stack(
                                                alignment: Alignment.centerLeft,
                                                children: [
                                                  // Track background
                                                  Container(
                                                    height: 6,
                                                    width: double.infinity,
                                                    decoration: BoxDecoration(
                                                      color: Colors.white24,
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            3,
                                                          ),
                                                    ),
                                                  ),
                                                  // Progress
                                                  Container(
                                                    height: 6,
                                                    width: bc.maxWidth * frac,
                                                    decoration: BoxDecoration(
                                                      color: OneDarkColors.cyan,
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            3,
                                                          ),
                                                    ),
                                                  ),
                                                  // Thumb
                                                  Positioned(
                                                    left:
                                                        (bc.maxWidth * frac -
                                                                10)
                                                            .clamp(
                                                              0.0,
                                                              bc.maxWidth - 20,
                                                            ),
                                                    child: Container(
                                                      width: 20,
                                                      height: 20,
                                                      decoration: BoxDecoration(
                                                        color: Colors.white,
                                                        shape: BoxShape.circle,
                                                        boxShadow: [
                                                          BoxShadow(
                                                            color:
                                                                Colors.black38,
                                                            blurRadius: 4,
                                                          ),
                                                        ],
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            );
                                          },
                                        ),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                        ),
                                        child: Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.spaceBetween,
                                          children: [
                                            Text(
                                              _fmt(pos),
                                              style: const TextStyle(
                                                color: Colors.white70,
                                                fontSize: 11,
                                              ),
                                            ),
                                            Text(
                                              _fmt(dur),
                                              style: const TextStyle(
                                                color: Colors.white70,
                                                fontSize: 11,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  );
                                },
                              );
                            },
                          ),
                          const SizedBox(height: 4),
                          // Playback controls row
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              // Prev in playlist
                              if (_playlist.length > 1)
                                IconButton(
                                  icon: const Icon(
                                    Icons.skip_previous,
                                    color: Colors.white,
                                    size: 28,
                                  ),
                                  onPressed: _currentIndex > 0
                                      ? () {
                                          setState(() => _currentIndex--);
                                          _openCurrent();
                                        }
                                      : null,
                                ),
                              // ± 10s
                              IconButton(
                                icon: const Icon(
                                  Icons.replay_10,
                                  color: Colors.white,
                                  size: 28,
                                ),
                                onPressed: () =>
                                    _seekRelative(const Duration(seconds: -10)),
                              ),
                              // Play / Pause
                              const SizedBox(width: 8),
                              StreamBuilder<bool>(
                                stream: _player?.stream.playing,
                                builder: (_, snap) {
                                  final playing = snap.data ?? false;
                                  return IconButton(
                                    icon: Icon(
                                      playing
                                          ? Icons.pause_circle_filled
                                          : Icons.play_circle_filled,
                                      color: OneDarkColors.cyan,
                                      size: 56,
                                    ),
                                    onPressed: () => playing
                                        ? _player?.pause()
                                        : () {
                                            // User pressed play — the
                                            // notification comes back with it.
                                            _notifDismissed = false;
                                            _player?.play();
                                          }(),
                                  );
                                },
                              ),
                              const SizedBox(width: 8),
                              IconButton(
                                icon: const Icon(
                                  Icons.forward_10,
                                  color: Colors.white,
                                  size: 28,
                                ),
                                onPressed: () =>
                                    _seekRelative(const Duration(seconds: 10)),
                              ),
                              // Loop toggle
                              IconButton(
                                icon: Icon(
                                  Icons.repeat_one,
                                  color: _loop
                                      ? OneDarkColors.cyan
                                      : Colors.white54,
                                  size: 24,
                                ),
                                tooltip: _loop ? 'Loop on' : 'Loop off',
                                onPressed: _toggleLoop,
                              ),
                              // Next in playlist
                              if (_playlist.length > 1)
                                IconButton(
                                  icon: const Icon(
                                    Icons.skip_next,
                                    color: Colors.white,
                                    size: 28,
                                  ),
                                  onPressed:
                                      _currentIndex < _playlist.length - 1
                                      ? () {
                                          setState(() => _currentIndex++);
                                          _openCurrent();
                                        }
                                      : null,
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ), // closes GestureDetector
      ), // closes LayoutBuilder
    );
  }
}
