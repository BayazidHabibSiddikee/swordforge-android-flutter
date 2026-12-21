import re

with open('lib/screens/video_player_screen.dart', 'r') as f:
    content = f.read()

# Replace toolbar
toolbar_pattern = r"// Speed\s+IconButton\([\s\S]*?// Bottom controls"
replacement_toolbar = """// More options
                      PopupMenuButton<String>(
                        icon: const Icon(Icons.more_vert, color: Colors.white),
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
                            case 'fit':
                              _cycleFit();
                              break;
                            case 'pip':
                              _enterPip();
                              break;
                          }
                        },
                        itemBuilder: (context) => [
                          const PopupMenuItem(
                            value: 'speed',
                            child: Text('Playback Speed', style: TextStyle(color: Colors.white)),
                          ),
                          const PopupMenuItem(
                            value: 'audio',
                            child: Text('Audio Track', style: TextStyle(color: Colors.white)),
                          ),
                          const PopupMenuItem(
                            value: 'subs',
                            child: Text('Subtitles', style: TextStyle(color: Colors.white)),
                          ),
                          PopupMenuItem(
                            value: 'hw',
                            child: Text(_hwDecode ? 'Disable HW Decode' : 'Enable HW Decode', style: const TextStyle(color: Colors.white)),
                          ),
                          PopupMenuItem(
                            value: 'fit',
                            child: Text('Aspect Ratio: $_fitLabel', style: const TextStyle(color: Colors.white)),
                          ),
                          if (_pipAvailable)
                            const PopupMenuItem(
                              value: 'pip',
                              child: Text('Picture-in-Picture', style: TextStyle(color: Colors.white)),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),

              // Bottom controls"""
content = re.sub(toolbar_pattern, replacement_toolbar, content)

# Replace Seek bar
seekbar_pattern = r"height: 28,[\s\S]*?left: \(bc\.maxWidth \* frac - 7\)\.clamp\(0\.0, bc\.maxWidth - 14\),[\s\S]*?width: 14,[\s\S]*?height: 14,"
replacement_seekbar = """height: 48,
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
                                                  borderRadius: BorderRadius.circular(3),
                                                ),
                                              ),
                                              // Progress
                                              Container(
                                                height: 6,
                                                width: bc.maxWidth * frac,
                                                decoration: BoxDecoration(
                                                  color: OneDarkColors.cyan,
                                                  borderRadius: BorderRadius.circular(3),
                                                ),
                                              ),
                                              // Thumb
                                              Positioned(
                                                left: (bc.maxWidth * frac - 10).clamp(0.0, bc.maxWidth - 20),
                                                child: Container(
                                                  width: 20,
                                                  height: 20,"""
content = re.sub(seekbar_pattern, replacement_seekbar, content)

# Add Fullscreen toggle to Playback controls row
row_pattern = r"// Next in playlist"
replacement_row = """// Fullscreen toggle
                          IconButton(
                            icon: Icon(
                              MediaQuery.of(context).orientation == Orientation.portrait ? Icons.fullscreen : Icons.fullscreen_exit,
                              color: Colors.white,
                              size: 28,
                            ),
                            onPressed: () {
                              final isPortrait = MediaQuery.of(context).orientation == Orientation.portrait;
                              if (isPortrait) {
                                SystemChrome.setPreferredOrientations([
                                  DeviceOrientation.landscapeLeft,
                                  DeviceOrientation.landscapeRight,
                                ]);
                              } else {
                                SystemChrome.setPreferredOrientations([
                                  DeviceOrientation.portraitUp,
                                  DeviceOrientation.portraitDown,
                                ]);
                              }
                              // We let the OS handle rotation afterwards by resetting to default after a delay if needed
                              // Actually, if we force orientation, we might need to allow both again, or just stick to the forced one.
                              Future.delayed(const Duration(seconds: 3), () {
                                SystemChrome.setPreferredOrientations([]);
                              });
                            },
                          ),
                          // Next in playlist"""
content = re.sub(row_pattern, replacement_row, content)

# Dispose reset orientation
dispose_pattern = r"SystemChrome\.setEnabledSystemUIMode\(SystemUiMode\.edgeToEdge\);"
replacement_dispose = """SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations([]);"""
content = re.sub(dispose_pattern, replacement_dispose, content)

with open('lib/screens/video_player_screen.dart', 'w') as f:
    f.write(content)

