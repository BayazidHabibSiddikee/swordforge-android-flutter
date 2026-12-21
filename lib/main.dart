import 'dart:io';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:flutter/services.dart';
import 'package:firebase_core/firebase_core.dart';
import 'firebase_options.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'theme/theme.dart';
import 'package:dynamic_color/dynamic_color.dart';
import 'utils/app_paths.dart' show StoragePermissions;
import 'widgets/file_browser.dart';
import 'utils/file_utils.dart' show FileItem, FileUtils;
import 'utils/storage_switcher.dart';
import 'utils/audio_playlist_helper.dart';
import 'screens/browse_screen.dart';
import 'services/file_open_router.dart';
import 'widgets/now_playing_mini_bar.dart';
import 'widgets/video_mini_bar.dart';
import 'screens/trash_screen.dart';
import 'screens/lan_screen.dart';
import 'screens/more_screen.dart';
import 'screens/home_dashboard_screen.dart';


import 'screens/tools_screen.dart';
import 'screens/recent_files_screen.dart';
import 'screens/notepad_screen.dart';
import 'screens/document_scanner_screen.dart';
import 'screens/cloud_browser_screen.dart';
import 'screens/network_screen.dart';
import 'screens/pdf_reader_screen.dart';
import 'screens/docx_reader_screen.dart';
import 'screens/video_player_screen.dart';
import 'screens/music_player_screen.dart';
import 'screens/image_viewer_screen.dart';
import 'screens/text_reader_screen.dart';
import 'screens/epub_reader_screen.dart';
import 'screens/cbz_reader_screen.dart';
import 'screens/spreadsheet_viewer_screen.dart';
import 'package:app_links/app_links.dart';
import 'dart:async';
import 'services/dropbox_service.dart';
import 'screens/saf_browser_screen.dart';
import 'services/widget_service.dart';
import 'services/device_service.dart';
import 'services/bookmarks_service.dart';
import 'services/audio_handler.dart';
import 'services/points_service.dart';
import 'package:audio_service/audio_service.dart';
import 'utils/constants.dart' show AppPaths;
import 'package:media_kit/media_kit.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MobileAds.instance.initialize();
  // media_kit (video player) — MUST be initialised before any Player() is
  // constructed, otherwise libmpv is never loaded and every video open
  // throws "MediaKit.ensureInitialized must be called before using any API".
  try {
    MediaKit.ensureInitialized();
  } catch (e) {
    debugPrint('MediaKit init skipped: $e');
  }
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
  } catch (e) {
    debugPrint('Firebase init failed: $e');
  }
  // Request storage/media permissions before app starts
  try {
    await StoragePermissions.ensurePermissions();
  } catch (e) {
    debugPrint('Permission request failed: $e');
  }
  // Initialize dynamic storage paths
  try {
    await AppPaths.init();
  } catch (e) {
    debugPrint('AppPaths init skipped: $e');
  }
  // Load saved theme mode and view mode
  await loadThemeMode();
  await loadPersistedViewMode();
  await loadPersistedRootMode();
  await loadPersistedShowHidden();
  await loadPersistedSortOption();
  // Background audio handler — keeps music playing when the screen locks
  // or the app is backgrounded. Initialised before runApp() so the lock-
  // screen media controls and notification are wired before any UI shows.
  // Errors are non-fatal: the app still runs, just without lock-screen
  // media controls where the service init is rejected.
  try {
    swiftAudioHandler = await AudioService.init(
      builder: () => SwiftAudioHandler(),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.swordfm.audio',
        androidNotificationChannelName: 'SwordForge playback',
        androidNotificationChannelDescription:
            'SwordForge music playback controls',
        // Do NOT set androidNotificationOngoing: true — that hides the
        // notification entirely on some Android 13+ devices. Let the
        // foreground service manage the ongoing state instead.
        androidStopForegroundOnPause: true,
        // Tapping the media notification in the notification centre must
        // reopen the app (so the user lands back on the player).
        androidNotificationClickStartsActivity: true,
        androidShowNotificationBadge: true,
        notificationColor: Color(0xFF61AFEF),
      ),
    );
  } catch (e) {
    debugPrint('AudioService init skipped: $e');
  }
  try {
    await PointsService.instance.init();
  } catch (e) {
    debugPrint('PointsService init skipped: $e');
  }
  runApp(const SwordForge());
}

class SwordForge extends StatelessWidget {
  const SwordForge({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: themeNotifier,
      builder: (context, _, _) {
        return DynamicColorBuilder(
          builder: (ColorScheme? lightDynamic, ColorScheme? darkDynamic) {
            final baseTheme = isDarkTheme
                ? buildOneDarkTheme()
                : buildCreamTheme();
            // Blend the matching dynamic palette: dark scheme for dark mode,
            // light scheme for cream/light mode.
            final dynamicScheme = isDarkTheme ? darkDynamic : lightDynamic;
            final theme = dynamicScheme != null
                ? baseTheme.copyWith(
                    colorScheme: baseTheme.colorScheme.copyWith(
                      primary: dynamicScheme.primary,
                      secondary: dynamicScheme.secondary,
                      error: dynamicScheme.error,
                    ),
                  )
                : baseTheme;
            return MaterialApp(
                title: 'SwordForge',
                debugShowCheckedModeBanner: false,
                theme: theme,
                home: const MainScreen(),
              );
          },
        );
      },
    );
  }
}

/// What the user chose in the storage-access prompt: grant broad
/// "All files access", grant individual folders via SAF, or defer.
enum _StorageChoice { fullAccess, pickFolders, notNow }

/// Main app screen with responsive layout matching Linux SwordForge.
/// - Left sidebar: places, bookmarks, devices
/// - Center: file browser
/// - Right (collapsible): preview panel
class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> with WidgetsBindingObserver {
  /// The bottom navigation bar's tabs, in display order — the single source of
  /// truth for the bar. Every index that reaches it is clamped to
  /// `length - 1`, because an out-of-range index trips NavigationBar's
  /// `0 <= selectedIndex && selectedIndex < destinations.length` assertion and
  /// red-screens the whole app.
  static const List<NavigationDestination> _navDestinations = [
    NavigationDestination(icon: Icon(Icons.home), label: 'Home'),
    NavigationDestination(icon: Icon(Icons.handyman), label: 'Tools'),
    NavigationDestination(icon: Icon(Icons.folder), label: 'Browse'),
    NavigationDestination(icon: Icon(Icons.more_horiz), label: 'More'),
  ];

  int _selectedIndex = 0;

  /// Restored in initState: when the Android system kills the process while
  /// the app is backgrounded (common on Infinix/Xiaomi devices), reopening
  /// lands on the tab the user left instead of restarting at Home.
  static const _lastTabKey = 'sf_last_tab';

  Future<void> _restoreLastTab() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final tab = prefs.getInt(_lastTabKey) ?? 0;
      if (mounted && tab >= 0 && tab <= 3) {
        setState(() => _selectedIndex = tab);
      }
    } catch (_) {}
  }

  Future<void> _rememberLastTab() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_lastTabKey, _selectedIndex);
    } catch (_) {}
  }
  bool _sidebarVisible = true;

  /// Collapsible sidebar sections (SwordForge-style headers with chevrons).
  /// 'places' starts open; the rest are collapsed until tapped.
  final Set<String> _openSections = {'places'};
  String _currentPath = ''; // resolved in initState for Android
  FileItem? _selectedItem;

  final int _itemCount = 0; // item count in the current directory


  /// When a tool from the left sidebar (Scanner, Notepad, Cast)
  /// is opened, it is embedded here inside the Files tab so the bottom
  /// navigation bar stays visible instead of being covered by a pushed full
  /// screen route. LAN/Network/Cloud map to their existing bottom-bar tabs.
  Widget? _sidebarTool;
  bool _toolFullscreen = false;

  // "All files access" grant prompt is shown at most once per session.
  bool _storagePromptShown = false;

  /// True once MANAGE_EXTERNAL_STORAGE is confirmed granted. Gates the
  /// "Shared folders" (SAF fallback) sidebar entry — with full access the
  /// browser already sees everything, so the fallback route would be noise.
  bool _hasFullAccess = false;

  // ignore: prefer_final_fields — mutated via setState
  List<String> _bookmarks =
      []; // loaded/persisted via BookmarksService (bookmarks.json)
  final Set<int> _hoveredIndex = {}; // tracks which sidebar item is hovered

  // Storage volumes from Android device service (null until loaded)
  List<StorageVolume>? _volumes;

  // Real directories found in the home folder
  List<FileSystemEntity> _homeDirs = [];
  bool _homeDirsLoaded = false;

  StreamSubscription<dynamic>? _appLinksSub;
  late final AppLinks _appLinks;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    
    _appLinks = AppLinks();
    _appLinksSub = _appLinks.uriLinkStream.listen((uri) {
      if (uri.scheme == 'storagesfm' && uri.host == 'dropbox-callback') {
        DropboxService().handleRedirect(uri);
      }
    });

    // Listen for files opened from external apps (PDF viewer, file manager, etc.)
    const MethodChannel('com.swordfm/file_intents').setMethodCallHandler((
      call,
    ) async {
      if (call.method == 'onFileOpened') {
        final path = call.arguments['path'] as String? ?? '';
        if (path.isNotEmpty && mounted) {
          await _openFileFromIntent(path);
        }
      }
    });
    // On Android, resolve the actual storage root synchronously after first frame
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _restoreLastTab();
      if (mounted) setState(() => _currentPath = AppPaths.home);
      _loadVolumes();
      _loadBookmarks();
      _loadHomeDirs();
      _ensureStorageAccess();
      FileUtils.autoEmptyTrashFromPrefs();
      FileUtils.loadClipboardHistory();
      checkAutoTheme();
      _syncWidgetBookmarks();
    });
  }

  @override
  void dispose() {
    _appLinksSub?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // After the user returns from the system "All files access" settings
    // screen, re-check the grant and refresh storage volumes / home dirs so
    // the real (e.g. 120GB) storage shows instead of the scoped sandbox.
    if (state == AppLifecycleState.resumed) {
      _ensureStorageAccess();
      _loadVolumes();
      _loadHomeDirs();
      checkAutoTheme();
    }
  }

  /// On Android, "All files access" unlocks the phone's real storage
  /// (120GB in the user's case) instead of the ~1.5GB scoped sandbox.
  /// Fire-and-forget: surface the system grant screen only once per launch.
  ///
  /// When the user declines, the Storage Access Framework fallback still lets
  /// them grant individual folders — so declining no longer means an empty
  /// file manager. The dialog now says so explicitly.
  Future<void> _ensureStorageAccess() async {
    if (kIsWeb) return;
    try {
      final granted = await allFilesAccessGranted();
      // Only rebuild when the grant actually changed — resuming used to
      // setState twice on every return-to-app for nothing.
      if (mounted && _hasFullAccess != granted) {
        setState(() => _hasFullAccess = granted);
      }
      if (granted) return;
      if (_storagePromptShown) return; // don't nag on every resume
      _storagePromptShown = true;
      // Ask the user (non-blocking) so they can grant full storage access
      // once, which also fixes paste / duplicate-scan permission errors.
      final choice = await _promptStorageAccess();
      if (choice == _StorageChoice.fullAccess) {
        await requestAllFilesAccess();
      } else if (choice == _StorageChoice.pickFolders && mounted) {
        Navigator.of(
          context,
        ).push(MaterialPageRoute(builder: (_) => const SafBrowserScreen()));
      }
    } catch (_) {}
  }

  /// Opens a file received from an external intent (e.g. "Open with" from
  /// another app). Routes to the correct reader screen based on extension.
  Future<void> _openFileFromIntent(String path) async {
    // 1. Basic sanity: reject empty, traversal, null bytes
    if (path.isEmpty ||
        path.contains('..') ||
        path.contains(String.fromCharCode(0))) {
      debugPrint('Blocked intent: invalid path characters');
      return;
    }

    final file = File(path);
    if (!file.existsSync()) return;

    // 2. SEC-03: Canonical containment validation
    try {
      final canonical = file.resolveSymbolicLinksSync();
      final lowerCanonical = canonical.toLowerCase();

      // Unconditionally reject internal private app storage targets
      if (lowerCanonical.contains('/shared_prefs') ||
          lowerCanonical.contains('/databases') ||
          lowerCanonical.contains('/no_backup')) {
        debugPrint('Blocked intent: targeting sensitive internal app storage');
        return;
      }

      // Android-specific storage root containment
      if (Platform.isAndroid) {
        if (lowerCanonical.startsWith('/data/user/') ||
            lowerCanonical.startsWith('/data/data/')) {
          // Only permit the legitimate opened intent cache folder created by MainActivity
          if (!lowerCanonical.contains('/cache/opened/')) {
            debugPrint(
              'Blocked intent: unauthorized internal sandbox target: $canonical',
            );
            return;
          }
        } else {
          // Verify target resides within safe, user-facing shared storage roots
          final allowedRoots = <String>{
            '/storage/emulated/',
            '/sdcard/',
            '/storage/',
            AppPaths.home,
            ...?_volumes?.map((v) => v.path),
          };
          final isAllowed = allowedRoots.any((root) {
            if (root.isEmpty) return false;
            final normalized = root.endsWith('/') ? root : '$root/';
            return canonical.startsWith(normalized) || canonical == root;
          });
          if (!isAllowed) {
            debugPrint(
              'Blocked intent: outside allowed shared storage roots: $canonical',
            );
            return;
          }
        }
      }
    } catch (e) {
      debugPrint('Failed to resolve intent canonical path: $e');
      return;
    }

    final target = FileOpenRouter.resolve(
      path,
      source: FileOpenSource.externalIntent,
    );
    final item = FileItem(
      entity: file,
      name: p.basename(path),
      path: path,
      isDirectory: false,
      size: file.lengthSync(),
      lastModified: file.lastModifiedSync(),
    );
    switch (target.type) {
      case FileOpenTargetType.pdf:
        Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => PdfReaderScreen(filePath: path)),
        );
        return;
      case FileOpenTargetType.docx:
        Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => DocxReaderScreen(filePath: path)),
        );
        return;
      case FileOpenTargetType.video:
        Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => VideoPlayerScreen(filePath: path)),
        );
        return;
      case FileOpenTargetType.audio:
        final playlist = await AudioPlaylistHelper.playlistFor(path);
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => MusicPlayerScreen(
              filePath: path,
              playlist: playlist,
              initialIndex: AudioPlaylistHelper.indexOf(playlist, path),
            ),
          ),
        );
        return;
      case FileOpenTargetType.image:
        Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => ImageViewerScreen(filePath: path)),
        );
        return;
      case FileOpenTargetType.text:
        Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => TextReaderScreen(filePath: path)),
        );
        return;
      case FileOpenTargetType.epub:
        Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => EpubReaderScreen(filePath: path)),
        );
        return;
      case FileOpenTargetType.comicBook:
        Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => CbzReaderScreen(filePath: path)),
        );
        return;
      case FileOpenTargetType.spreadsheet:
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => SpreadsheetViewerScreen(filePath: path),
          ),
        );
        return;
      case FileOpenTargetType.archive:
      case FileOpenTargetType.external:
      default:
        break;
    }
    {
      // Unknown type — navigate to its directory and select for preview panel.
      setState(() {
        _currentPath = p.dirname(path);
        _selectedItem = item;
      });
    }
  }

  /// Collapses the left panel to compact mode — the single canonical action
  /// for this transition, reused by the compact button, the file browser,
  /// the preview panel, and the tool view.
  ///
  /// Calling this is equivalent to the user pressing the hamburger/compact
  /// button: it sets [_sidebarVisible] to false and triggers a rebuild.
  /// No-op when the sidebar is already hidden.

  /// Opens the full music player for whatever the handler already has
  /// loaded, without restarting playback.
  void _openNowPlaying() {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const MusicPlayerScreen()));
  }

  /// Stops background audio from anywhere in the app (kills the
  /// notification and the mini bar with it).
  Future<void> _stopNowPlaying() async {
    await swiftAudioHandler?.stop();
    if (mounted) setState(() {});
  }

  /// What the user chose in the storage-access prompt.
  Future<_StorageChoice> _promptStorageAccess() async {
    final messenger = ScaffoldMessenger.of(context);
    final ok = await showDialog<_StorageChoice>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: OneDarkColors.bg,
        title: Text(
          'Allow full storage access?',
          style: TextStyle(color: OneDarkColors.fg, fontSize: 16),
        ),
        content: Text(
          'To browse all folders, view your real storage capacity, paste files '
          'and scan duplicates, SwordForge needs "Files & media → All files access". '
          'You can grant it in the next screen — or pick individual folders '
          'instead, without full access.',
          style: TextStyle(color: OneDarkColors.fg, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () =>
                Navigator.pop(dialogContext, _StorageChoice.notNow),
            child: const Text('Not now'),
          ),
          TextButton(
            onPressed: () =>
                Navigator.pop(dialogContext, _StorageChoice.pickFolders),
            child: const Text('Pick folders'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(dialogContext, _StorageChoice.fullAccess),
            child: const Text('Allow'),
          ),
        ],
      ),
    );
    if (messenger.mounted) messenger.hideCurrentSnackBar();
    return ok ?? _StorageChoice.notNow;
  }

  Future<void> _loadBookmarks() async {
    final bookmarks = await BookmarksService.load();
    if (mounted) {
      setState(() => _bookmarks = bookmarks);
      WidgetService.syncBookmarks(bookmarks);
    }
  }

  Future<void> _syncWidgetBookmarks() async {
    final bookmarks = await BookmarksService.load();
    WidgetService.syncBookmarks(bookmarks);
  }

  Future<void> _loadHomeDirs() async {
    try {
      final home = Directory(AppPaths.home);
      if (await home.exists()) {
        final entities = await home.list().toList();
        final dirs = entities.whereType<Directory>().toList()
          ..sort((a, b) => a.path.compareTo(b.path));
        // Skip the rebuild when the directory set is unchanged (the common
        // case on resume) — previously every resume re-setState'd the whole
        // 4-tab IndexedStack.
        if (mounted) {
          final same =
              dirs.length == _homeDirs.length &&
              List.generate(
                dirs.length,
                (i) => dirs[i].path == _homeDirs[i].path,
              ).every((b) => b);
          if (same) return;
          setState(() {
            _homeDirs = dirs;
            _homeDirsLoaded = true;
          });
        }
      }
    } catch (_) {
      if (mounted) setState(() => _homeDirsLoaded = true);
    }
  }

  IconData _iconForDir(String name) {
    switch (name.toLowerCase()) {
      case 'dcim':
        return Icons.camera_alt;
      case 'download':
      case 'downloads':
        return Icons.download;
      case 'music':
        return Icons.music_note;
      case 'pictures':
        return Icons.image;
      case 'movies':
      case 'videos':
        return Icons.movie;
      case 'documents':
        return Icons.description;
      case 'android':
        return Icons.android;
      case 'alarms':
        return Icons.alarm;
      case 'notifications':
        return Icons.notifications;
      case 'podcasts':
        return Icons.podcasts;
      case 'ringtones':
        return Icons.music_note;
      default:
        return Icons.folder;
    }
  }

  Future<void> _loadVolumes() async {
    final volumes = await getStorageVolumes();
    if (!mounted) return;
    // Only rebuild on actual changes (SD insert/remove, permission grant).
    final signature = volumes.map((v) => '${v.path}|${v.label}|${v.isRemovable}').join(';;');
    if (signature == _lastVolumesSignature) return;
    _lastVolumesSignature = signature;
    setState(() => _volumes = volumes);
  }

  String _lastVolumesSignature = '';

  Widget _buildSidebarContent(BuildContext context, {required bool inDrawer}) {
    final cs = Theme.of(context).colorScheme;
    final onSurface = cs.onSurface;
    final onSurfaceDim = cs.onSurfaceVariant;

    return Column(
      children: [
        if (inDrawer)
          Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: cs.outlineVariant.withValues(alpha: 0.3),
                  width: 0.5,
                ),
              ),
            ),
            child: Row(
              children: [
                Icon(Icons.folder_special, color: cs.primary, size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Places & Tools',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: onSurface,
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                    ),
                  ),
                ),
                IconButton(
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  icon: const Icon(Icons.close, size: 20),
                  onPressed: () => Navigator.of(context).pop(),
                  tooltip: 'Close Drawer',
                ),
              ],
            ),
          ),

        // Sidebar header — collapsible "Places"
        _sectionHeader('places', 'Places', Icons.folder_special),

        // Places list — scrolls when the drawer/sidebar is short
        Expanded(
          child: ListView(
            padding: EdgeInsets.zero,
            children: [
              if (_openSections.contains('places')) ...[
                _sidebarTile(
                  0,
                  Icons.home,
                  'Home',
                  AppPaths.home,
                  onTap: () {
                    if (inDrawer) Navigator.of(context).pop();
                    setState(() => _currentPath = AppPaths.home);
                  },
                ),
                _SidebarTile(
                  icon: Icons.history,
                  label: 'Recent',
                  iconColor: cs.primary,
                  onTap: () {
                    if (inDrawer) Navigator.of(context).pop();
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const RecentFilesScreen(),
                      ),
                    );
                  },
                ),
                if (_homeDirsLoaded)
                  ..._homeDirs
                      .where((d) {
                        final name = d.path.split('/').last;
                        return !name.startsWith('.');
                      })
                      .take(15)
                      .toList()
                      .asMap()
                      .entries
                      .map((entry) {
                        final i = entry.key;
                        final dir = entry.value;
                        final name = dir.path.split('/').last;
                        final icon = _iconForDir(name);
                        final tileIndex = 100 + i;
                        return _sidebarTile(
                          tileIndex,
                          icon,
                          name,
                          dir.path,
                          onTap: () {
                            if (inDrawer) Navigator.of(context).pop();
                            setState(() => _currentPath = dir.path);
                          },
                        );
                      })
                else
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    child: SizedBox(
                      height: 16,
                      child: Center(
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  ),
                const Divider(),
                _SidebarTile(
                  icon: Icons.delete_outline,
                  label: 'Trash',
                  iconColor: onSurfaceDim,
                  textColor: onSurfaceDim,
                  onTap: () {
                    if (inDrawer) Navigator.of(context).pop();
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const TrashScreen(),
                      ),
                    );
                  },
                ),
                if (!_hasFullAccess)
                  _SidebarTile(
                    icon: Icons.folder_shared,
                    label: 'Shared folders',
                    iconColor: OneDarkColors.cyan,
                    onTap: () {
                      if (inDrawer) Navigator.of(context).pop();
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const SafBrowserScreen(),
                        ),
                      );
                    },
                  ),
              ], // places
              const Divider(),

              // ── Tools section ──────────────────────
              _sectionHeader('tools', 'Tools', Icons.build_rounded),
              if (_openSections.contains('tools')) ...[
                _sidebarAction(
                  Icons.document_scanner,
                  'Scanner',
                  () => _openSidebarTool(
                    const DocumentScannerScreen(),
                    inDrawer: inDrawer,
                  ),
                ),
                _sidebarAction(
                  Icons.note_add,
                  'Notepad',
                  () => _openSidebarTool(
                    const NotepadScreen(),
                    inDrawer: inDrawer,
                  ),
                ),
              ], // tools
              const Divider(),

              // ── Network section ─────────────────────
              _sectionHeader('network', 'Network', Icons.lan_rounded),
              if (_openSections.contains('network')) ...[
                _sidebarAction(
                  Icons.wifi,
                  'LAN Sharing',
                  () {
                    if (inDrawer) Navigator.of(context).pop();
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const LANSharingScreen(),
                      ),
                    );
                  },
                ),
                _sidebarAction(
                  Icons.cloud,
                  'Network (FTP/WebDAV)',
                  () => _openSidebarTool(
                    const NetworkScreen(),
                    inDrawer: inDrawer,
                  ),
                ),
              ], // network
              const Divider(),

              // ── Devices section ──────────────────────
              _sectionHeader('devices', 'Devices', Icons.storage_rounded),
              if (_openSections.contains('devices')) ...[
                if (_volumes == null)
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    child: SizedBox(
                      height: 16,
                      child: Center(
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  )
                else if (_volumes!.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    child: Text(
                      'No removable devices',
                      style: TextStyle(
                        color: onSurfaceDim,
                        fontSize: 12,
                      ),
                    ),
                  )
                else
                  ..._volumes!.map(
                    (vol) => _SidebarTile(
                      icon: vol.isRemovable
                          ? Icons.sd_storage
                          : Icons.storage,
                      label: vol.label.isNotEmpty ? vol.label : 'Storage',
                      subtitle: _shortPath(vol.path),
                      iconColor: OneDarkColors.cyan,
                      tooltip: vol.path,
                      onTap: () {
                        if (inDrawer) Navigator.of(context).pop();
                        setState(() => _currentPath = vol.path);
                      },
                    ),
                  ),
              ], // devices
              const Divider(),

              // ── Cloud Storage section ──────────────────
              _sectionHeader('cloud', 'Cloud', Icons.cloud_rounded),
              if (_openSections.contains('cloud')) ...[
                _sidebarAction(
                  Icons.cloud,
                  'Cloud Storage',
                  () => _openSidebarTool(
                    const CloudBrowserScreen(),
                    inDrawer: inDrawer,
                  ),
                ),
              ], // cloud
              const Divider(),

              // ── Bookmarks section ──────────────────────
              _sectionHeader('bookmarks', 'Bookmarks', Icons.bookmark_rounded),
              if (_openSections.contains('bookmarks')) ...[
                _SidebarTile(
                  icon: Icons.bookmark_add,
                  label: 'Add Bookmark',
                  iconColor: onSurfaceDim,
                  textColor: onSurfaceDim,
                  onTap: _addBookmark,
                ),
                ..._bookmarks.map(
                  (path) => _SidebarTile(
                    icon: Icons.bookmark,
                    label: _shortPath(path),
                    tooltip: path,
                    iconColor: OneDarkColors.amber,
                    onTap: () {
                      if (inDrawer) Navigator.of(context).pop();
                      setState(() => _currentPath = path);
                    },
                    onLongPress: () => _confirmRemoveBookmark(path),
                  ),
                ),
              ], // bookmarks
            ],
          ),
        ),

        // Bottom status row
        Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            children: [
              Icon(Icons.info_outline, size: 14, color: onSurfaceDim),
              const SizedBox(width: 4),
              Text(
                '$_itemCount items',
                style: TextStyle(color: onSurfaceDim, fontSize: 11),
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final isMobile = MediaQuery.of(context).size.width < 700;
    final cs = Theme.of(context).colorScheme;
    final surfaceHighest = cs.surfaceContainerHighest;
    final onSurface = cs.onSurface;
    final onSurfaceDim = cs.onSurfaceVariant;

    return PopScope(
      canPop: _selectedIndex == 0 && _sidebarTool == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          if (_sidebarTool != null) {
            setState(() => _sidebarTool = null);
          } else if (_selectedIndex != 0) {
            setState(() => _selectedIndex = 0);
          }
        }
      },
      child: Scaffold(
        extendBody: false,
        drawer: isMobile
            ? Drawer(
                backgroundColor: surfaceHighest,
                child: SafeArea(
                  child: _buildSidebarContent(context, inDrawer: true),
                ),
              )
            : null,
        body: Column(
          children: [
            Expanded(
              child: SafeArea(
                child: IndexedStack(
                  index: _selectedIndex,
                  children: [
                    // Tab 0: Home Dashboard
                    HomeDashboardScreen(
                      onOpenStorage: () => setState(() => _selectedIndex = 2),
                      onOpenTools: () => setState(() => _selectedIndex = 1),
                      onOpenSettings: () {
                        setState(() => _selectedIndex = 3);
                      },
                      onOpenCloud: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CloudBrowserScreen())),
                      onOpenLan: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const LANSharingScreen())),
                      onOpenNetwork: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const NetworkScreen())),
                    ),
                    // Tab 1: Tools
                    Builder(
                      builder: (bContext) => ToolsScreen(
                        onOpenDrawer: () => Scaffold.of(bContext).openDrawer(),
                      ),
                    ),
                    // Tab 2: Storage / Browse
                    const BrowseScreen(),
                    Builder(
                      builder: (bContext) => MoreScreen(
                        onOpenDrawer: () => Scaffold.of(bContext).openDrawer(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            // Audio now-playing mini bar (self-hides via its stream).
            NowPlayingMiniBar(
                onOpen: _openNowPlaying,
                onStop: _stopNowPlaying,
              ),
            // Video mini bar
            const VideoMiniBar(),
          ],
        ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _selectedIndex.clamp(0, _navDestinations.length - 1),
            onDestinationSelected: (index) {
              setState(() {
                _selectedIndex = index;
                _sidebarTool = null;
              });
              _rememberLastTab();
            },
          destinations: _navDestinations,
        ),
      ),
    );
  }

  /// Returns a clean label for a single breadcrumb segment.
  /// Hides the raw internal path bones (storage / emulated / 0) entirely,
  /// replacing them with nothing — so the breadcrumb reads cleanly.
  String _friendlySegment(String segment, String fullPath) {
    // Internal storage bones — hidden entirely
    if (segment == 'storage' ||
        segment == 'emulated' ||
        RegExp(r'^\d+$').hasMatch(segment)) {
      return '';
    }
    final knownFolders = {
      'Download': 'Downloads',
      'Downloads': 'Downloads',
      'DCIM': 'Camera',
      'Pictures': 'Pictures',
      'Music': 'Music',
      'Movies': 'Videos',
      'Videos': 'Videos',
      'Documents': 'Documents',
      'Android': 'Android',
      'Ringtones': 'Ringtones',
      'Notifications': 'Notifications',
      'Alarms': 'Alarms',
      'Podcasts': 'Podcasts',
      'Audiobooks': 'Audiobooks',
    };
    return knownFolders[segment] ?? segment;
  }


  /// The "Phone ▾" storage-switcher chip at the start of the breadcrumb row.
  /// Tap to open a bottom sheet listing all storage destinations.
  Widget _storageSwitcherChip({required bool isLast}) {
    final cs = Theme.of(context).colorScheme;
    // Determine the label for the current storage root
    String rootLabel = 'Phone';
    IconData rootIcon = Icons.smartphone;
    if (_volumes != null) {
      for (final vol in _volumes!) {
        if (vol.isRemovable && _currentPath.startsWith(vol.path)) {
          rootLabel = vol.label.isNotEmpty ? vol.label : 'SD Card';
          rootIcon = Icons.sd_storage;
          break;
        }
      }
    }

    return TextButton.icon(
      onPressed: () => _showStorageSwitcher(),
      icon: Icon(rootIcon, size: 14, color: isLast ? cs.primary : cs.onSurface),
      label: Text(
        rootLabel,
        style: TextStyle(
          color: isLast ? cs.primary : cs.onSurface,
          fontSize: 13,
          fontWeight: isLast ? FontWeight.w600 : FontWeight.normal,
        ),
      ),
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      ),
    );
  }

  /// Shows the storage location bottom sheet (Phone / SD / Cloud / LAN).
  void _showStorageSwitcher() {
    StorageSwitcher.show(
      context,
      currentPath: _currentPath,
      volumes: _volumes,
      onPathSelected: (path) => setState(() => _currentPath = path),
    );
  }

  Widget _breadcrumbChip(String label, String path, {required bool isLast}) {
    final cs = Theme.of(context).colorScheme;
    return TextButton(
      onPressed: () => setState(() => _currentPath = path),
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: isLast ? cs.primary : cs.onSurface,
          fontSize: 13,
          fontWeight: isLast ? FontWeight.w600 : FontWeight.normal,
        ),
      ),
    );
  }

  /// Expandable sidebar section header — tap to show/hide the items below
  /// it (like the desktop SwordForge sidebar's collapsible groups).
  Widget _sectionHeader(String key, String title, IconData icon) {
    final cs = Theme.of(context).colorScheme;
    final open = _openSections.contains(key);
    return InkWell(
      onTap: () => setState(() {
        open ? _openSections.remove(key) : _openSections.add(key);
      }),
      child: Container(
        // Bottom border to separate the section header from the tiles
        // below it — gives the sidebar a clearer visual rhythm.
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: cs.outlineVariant.withValues(alpha: 0.4),
              width: 0.5,
            ),
          ),
        ),
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 6),
        child: Row(
          children: [
            Icon(icon, size: 16, color: cs.primary),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                title.toUpperCase(),
                style: TextStyle(
                  color: cs.onSurfaceVariant,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.6,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            AnimatedRotation(
              turns: open ? 0 : -0.25,
              duration: const Duration(milliseconds: 150),
              child: Icon(
                Icons.expand_more,
                size: 18,
                color: cs.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Wrapper around [_SidebarTile] that adds the hover-state tracking
  /// we use for subtle background highlighting on desktop.
  Widget _sidebarTile(
    int index,
    IconData icon,
    String label,
    String path, {
    VoidCallback? onTap,
  }) {
    final isActive =
        _currentPath.startsWith(path) &&
        (_currentPath == path || _currentPath.startsWith('$path/'));
    return MouseRegion(
      onEnter: (_) => setState(() => _hoveredIndex.add(index)),
      onExit: (_) => setState(() => _hoveredIndex.remove(index)),
      child: _SidebarTile(
        icon: icon,
        label: label,
        active: isActive,
        tooltip: path,
        onTap: onTap ?? () => setState(() => _currentPath = path),
      ),
    );
  }

  Widget _sidebarAction(IconData icon, String label, VoidCallback onTap) {
    final cs = Theme.of(context).colorScheme;
    return _SidebarTile(
      icon: icon,
      label: label,
      iconColor: cs.onSurfaceVariant,
      textColor: cs.onSurfaceVariant,
      onTap: onTap,
    );
  }

  /// Opens a sidebar tool embedded in the Files tab so the bottom navigation
  /// bar stays visible (instead of pushing a full-screen route over it).
  void _openSidebarTool(Widget tool, {bool inDrawer = false}) {
    if (inDrawer) Navigator.of(context).pop();
    setState(() {
      _selectedIndex = 1; // stay on Storage/Files
      _toolFullscreen = false;
      _sidebarTool = tool;
    });
  }


  void _closeSidebarTool() {
    setState(() => _sidebarTool = null);
  }

  /// Toggles the embedded tool between the browser area and full screen.
  /// Full screen also collapses the sidebar for maximum width; switching to
  /// another bottom-bar tab always clears the embedded tool so navigation
  /// never gets stuck on a tool.
  void _toggleToolFullscreen() {
    setState(() {
      _toolFullscreen = !_toolFullscreen;
      if (_toolFullscreen) _sidebarVisible = false;
    });
  }

  /// Renders a sidebar-launched tool inside the Files tab. The slim header
  /// offers a Back (close) button and a full-screen toggle, and the tool sits
  /// below it — all while the bottom navigation bar remains visible.

  void _addBookmark([String? path]) {
    final target = path ?? _currentPath;
    final controller = TextEditingController(text: target);
    final cs = Theme.of(context).colorScheme;
    showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: cs.surface,
        title: Text('Add Bookmark', style: TextStyle(color: cs.onSurface)),
        content: TextField(
          decoration: InputDecoration(
            labelText: 'Path',
            labelStyle: TextStyle(color: cs.onSurfaceVariant),
          ),
          style: TextStyle(color: cs.onSurface),
          controller: controller,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              final path = controller.text.trim();
              if (path.isEmpty) return;
              if (_bookmarks.contains(path)) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('Already bookmarked'),
                    backgroundColor: OneDarkColors.amber,
                  ),
                );
                return;
              }
              final dir = Directory(path);
              if (!await dir.exists()) {
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('Path does not exist'),
                    backgroundColor: OneDarkColors.red,
                  ),
                );
                return;
              }
              if (!mounted) return;
              setState(() => _bookmarks.add(path));
              BookmarksService.save(_bookmarks);
              Navigator.pop(context);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('Bookmark added'),
                  backgroundColor: OneDarkColors.green,
                ),
              );
            },
            child: const Text('Add'),
          ),
        ],
      ),
    );
  }

  /// Long-press on a bookmark tile: confirm before removing it.
  void _confirmRemoveBookmark(String path) {
    final cs = Theme.of(context).colorScheme;
    showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: cs.surface,
        title: Text('Remove bookmark?', style: TextStyle(color: cs.onSurface)),
        content: Text(
          _shortPath(path),
          style: TextStyle(color: cs.onSurfaceVariant),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text('Remove', style: TextStyle(color: cs.error)),
          ),
        ],
      ),
    ).then((remove) {
      if (remove == true && mounted) {
        setState(() => _bookmarks.remove(path));
        BookmarksService.save(_bookmarks);
      }
    });
  }

  /// Strips the primary emulated storage prefix for display.
  String _shortPath(String path) {
    final home = AppPaths.home;
    if (path.startsWith('$home/')) return path.substring(home.length + 1);
    if (path == home) return 'SD Card';
    return path.split('/').where((p) => p.isNotEmpty).last;
  }
}

/// One consistent sidebar tile. Every entry in the drawer — places,
/// bookmarks, devices, recent, trash, volumes, plus the inline Recent
/// entry — uses this widget so the drawer has a single visual rhythm
/// (same height, same icon size, same text size, same padding).
class _SidebarTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final String? subtitle;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final String? tooltip;
  final bool active;
  final Color? iconColor;
  final Color? textColor;

  const _SidebarTile({
    required this.icon,
    required this.label,
    this.subtitle,
    this.onTap,
    this.onLongPress,
    this.tooltip,
    this.active = false,
    this.iconColor,
    this.textColor,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final effectiveIconColor =
        iconColor ?? (active ? cs.primary : cs.onSurface);
    final effectiveTextColor =
        textColor ?? (active ? cs.primary : cs.onSurface);
    final tile = ListTile(
      // All sidebar tiles share the same compact density so the drawer
      // shows the same number of rows on every device. ListTile's
      // default 56dp height is too tall for an 180px-wide drawer holding
      // 10+ entries.
      dense: true,
      visualDensity: VisualDensity.compact,
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
      horizontalTitleGap: 6,
      minLeadingWidth: 0,
      leading: Icon(icon, size: 18, color: effectiveIconColor),
      title: Text(
        label,
        style: TextStyle(
          color: effectiveTextColor,
          fontSize: 13,
          fontWeight: active ? FontWeight.w600 : FontWeight.w500,
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: subtitle == null
          ? null
          : Text(
              subtitle!,
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 11),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
      selected: active,
      selectedTileColor: cs.primaryContainer.withValues(alpha: 0.3),
      hoverColor: cs.onSurface.withValues(alpha: 0.08),
      onTap: onTap,
      onLongPress: onLongPress,
    );
    if (tooltip == null) return tile;
    return Tooltip(message: tooltip!, child: tile);
  }
}
