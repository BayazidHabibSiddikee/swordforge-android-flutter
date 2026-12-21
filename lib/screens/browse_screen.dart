import 'package:flutter/material.dart';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import '../theme/app_colors.dart';
import '../services/device_service.dart';
import '../services/media_indexer_service.dart';
import '../services/cloud_account_manager.dart';
import '../utils/app_paths.dart' show StoragePermissions, AppPaths;
import '../utils/global_file_opener.dart';
import '../widgets/file_browser.dart';
import '../widgets/sf_design.dart';
import '../widgets/preview_panel.dart';
import '../utils/file_utils.dart';
import 'unified_search_screen.dart';
import 'category_view_screen.dart';
import 'cloud_browser_screen.dart';
import 'network_screen.dart';
import 'lan_screen.dart';
import 'saf_browser_screen.dart';
import 'recent_files_screen.dart';

enum BrowseLocationType { local, cloud, network, lan }

class BrowseLocation {
  final String id;
  final String title;
  final IconData icon;
  final BrowseLocationType type;
  final String? path;
  final CloudProvider? cloudProvider;

  final String? subtitle;
  final bool isConnected;

  BrowseLocation({
    required this.id,
    required this.title,
    required this.icon,
    required this.type,
    this.path,
    this.cloudProvider,
    this.subtitle,
    this.isConnected = true,
  });
}

class BrowseScreen extends StatefulWidget {
  const BrowseScreen({super.key});

  @override
  State<BrowseScreen> createState() => _BrowseScreenState();
}

class _BrowseScreenState extends State<BrowseScreen> {
  List<BrowseLocation> _locations = [];
  BrowseLocation? _selectedLocation;

  // Local browser state
  FileItem? _selectedItem;
  bool _previewVisible = false;
  bool _hasLocalPermission = true;

  // Recent folders shown on the dashboard
  List<Directory> _homeDirs = [];

  /// Persisted browse position (restored when the OS kills the process).
  static const _lastLocationKey = 'sf_last_browse_location';
  static const _lastPathKey = 'sf_last_browse_path';
  String? _persistedLocationId;
  String? _persistedPath;

  @override
  void initState() {
    super.initState();
    _restoreLastPosition();
    _checkPermissionAndLoad();
    _loadHomeDirs();
  }

  Future<void> _restoreLastPosition() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _persistedLocationId = prefs.getString(_lastLocationKey);
      _persistedPath = prefs.getString(_lastPathKey);
    } catch (_) {}
  }

  /// Effective start path for a local location: the last folder the user
  /// browsed within it, or its root. Falls back cleanly when the folder
  /// was deleted while the app was closed.
  String _initialPathFor(BrowseLocation loc) {
    final root = loc.path ?? AppPaths.home;
    if (_persistedLocationId == loc.id &&
        _persistedPath != null &&
        _persistedPath!.startsWith(root)) {
      final d = Directory(_persistedPath!);
      if (d.existsSync()) return _persistedPath!;
    }
    return root;
  }

  Future<void> _rememberPosition(String locationId, String path) async {
    _persistedLocationId = locationId;
    _persistedPath = path;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_lastLocationKey, locationId);
      await prefs.setString(_lastPathKey, path);
    } catch (_) {}
  }

  Future<void> _loadHomeDirs() async {
    try {
      final home = Directory(AppPaths.home);
      if (await home.exists()) {
        final dirs = (await home.list().toList())
            .whereType<Directory>()
            .where(
              (d) => !p.basename(d.path).startsWith('.'),
            )
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
        if (mounted) setState(() => _homeDirs = dirs.take(6).toList());
      }
    } catch (_) {}
  }

  Future<void> _checkPermissionAndLoad() async {
    final granted = await StoragePermissions.isGranted();
    if (mounted) {
      setState(() => _hasLocalPermission = granted);
    }
    _loadLocations();
  }

  Future<void> _loadLocations() async {
    final List<BrowseLocation> locs = [];

    locs.add(BrowseLocation(
      id: 'local_internal',
      title: 'Phone storage',
      icon: Icons.smartphone,
      type: BrowseLocationType.local,
      path: AppPaths.home,
      subtitle: 'Internal storage',
    ));

    final volumes = await getStorageVolumes();
    for (final v in volumes) {
      if (v.isRemovable) {
        locs.add(BrowseLocation(
          id: 'local_${v.path}',
          title: v.label.isNotEmpty ? v.label : 'SD Card',
          icon: Icons.sd_storage,
          type: BrowseLocationType.local,
          path: v.path,
          subtitle: 'Removable SD card',
        ));
      }
    }

    final accounts = CloudAccountManager().getAccounts();
    for (final acc in accounts) {
      locs.add(BrowseLocation(
        id: acc.id,
        title: acc.title,
        subtitle: acc.isConnected ? 'Connected' : 'Not connected',
        icon: acc.provider == CloudProvider.googleDrive
            ? Icons.add_to_drive_rounded
            : acc.provider == CloudProvider.dropbox
                ? Icons.cloud_rounded
                : Icons.cloud_sync_rounded,
        type: BrowseLocationType.cloud,
        cloudProvider: acc.provider,
        isConnected: acc.isConnected,
      ));
    }

    locs.add(BrowseLocation(
      id: 'network_lan',
      title: 'Network',
      icon: Icons.wifi_rounded,
      type: BrowseLocationType.lan,
      subtitle: 'LAN / SMB',
    ));
    locs.add(BrowseLocation(
      id: 'network_servers',
      title: 'Servers',
      icon: Icons.dns,
      type: BrowseLocationType.network,
      subtitle: 'FTP / WebDAV',
    ));

    if (mounted) {
      setState(() {
        _locations = locs;
        _selectedLocation = locs.first;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isMobile = MediaQuery.of(context).size.width < 700;

    if (isMobile) {
      // Mobile: dashboard over locations, embedded browser once selected.
      if (_dashboardVisible) {
        return _buildDashboard(context);
      }
      return _buildMobileDetail(context);
    }

    // Desktop: classic sidebar + detail layout.
    return _buildDesktop(context);
  }

  /// False while local dashboard is showing; true when the user tapped a
  /// location / folder to enter its embedded browser. Mobile only.
  bool get _dashboardVisible => _selectedLocation == null;

  /// Opens a specific local path in the embedded browser (used when tapping
  /// a folder tile on the Browse dashboard).
  void openLocalPath(String path) {
    setState(() {
      _selectedLocation = BrowseLocation(
        id: 'local_$path',
        title: p.basename(path),
        icon: Icons.folder_rounded,
        type: BrowseLocationType.local,
        path: path,
        subtitle: 'Folder',
      );
    });
  }

  // ────────────────────────────────────────────────────────────────────────
  // Mobile dashboard
  // ────────────────────────────────────────────────────────────────────────
  Widget _buildDashboard(BuildContext context) {
    return Scaffold(
      backgroundColor: context.appBg,
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            // ── Header ──
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                child: Row(
                  children: [
                    SfIconChip(
                      icon: Icons.folder_open_rounded,
                      color: context.appAmber,
                      size: 42,
                      iconSize: 22,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Browse',
                            style: TextStyle(
                              color: context.appHeading,
                              fontSize: 23,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            'Your files, everywhere',
                            style: TextStyle(
                              color: context.appFgDim,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // ── Search ──
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                child: SfSearchPill(
                  hint: 'Search in current location...',
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const UnifiedSearchScreen(),
                    ),
                  ),
                ),
              ),
            ),

            // ── Storage locations ──
            const SliverToBoxAdapter(child: SfSectionLabel('Storage locations')),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              sliver: SliverList.separated(
                itemCount: _locations.length,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (context, index) =>
                    _storageCard(context, loc: _locations[index]),
              ),
            ),

            // ── Quick categories ──
            const SliverToBoxAdapter(child: SfSectionLabel('Quick categories')),
            SliverToBoxAdapter(
              child: _QuickCategoriesGrid(
                onTap: (type) => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => CategoryViewScreen(categoryType: type),
                  ),
                ),
              ),
            ),

            // ── Recent files & folders ──
            SliverToBoxAdapter(
              child: _RecentRowHeader(
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const RecentFilesScreen()),
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: _RecentFilesAndFolders(homeDirs: _homeDirs),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 24)),
          ],
        ),
      ),
    );
  }

  // ────────────────────────────────────────────────────────────────────────
  // Location cards
  // ────────────────────────────────────────────────────────────────────────
  Widget _storageCard(BuildContext context, {required BrowseLocation loc}) {
    final Color color = switch (loc.type) {
      BrowseLocationType.local => context.appAccent,
      BrowseLocationType.cloud => loc.isConnected
          ? context.appGreen
          : context.appFgDim,
      BrowseLocationType.lan => context.appTeal,
      BrowseLocationType.network => context.appBlue,
    };

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => setState(() => _selectedLocation = loc),
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: loc.type == BrowseLocationType.lan
                ? context.appAccentSoft
                : context.appBgDark,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: context.appBorder),
          ),
          child: Row(
            children: [
              SfIconChip(
                icon: loc.icon,
                color: color,
                size: 42,
                iconSize: 21,
                radius: 11,
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      loc.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: context.appFg,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      loc.subtitle ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: loc.isConnected == false
                            ? context.appFgDim
                            : color.withValues(alpha: 0.85),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                color: context.appFgDim.withValues(alpha: 0.6),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ────────────────────────────────────────────────────────────────────────
  // Mobile detail: back chip + embedded browser
  // ────────────────────────────────────────────────────────────────────────
  Widget _buildMobileDetail(BuildContext context) {
    final loc = _selectedLocation!;
    Widget content;
    switch (loc.type) {
      case BrowseLocationType.local:
        if (!_hasLocalPermission) {
          content = const SafBrowserScreen();
        } else {
          content = FileBrowser(
            initialPath: _initialPathFor(loc),
            key: ValueKey(loc.id),
            onItemSelected: (item) {
              setState(() => _selectedItem = item);
            },
            onPathChanged: (path) {
              _rememberPosition(loc.id, path);
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) {
                  setState(() => _selectedItem = null);
                }
              });
            },
          );
        }
        break;
      case BrowseLocationType.cloud:
        content = CloudBrowserScreen(
          key: ValueKey(loc.id),
          initialProvider: loc.cloudProvider,
          embedded: true,
        );
        break;
      case BrowseLocationType.network:
        content = const NetworkScreen(embedded: true);
        break;
      case BrowseLocationType.lan:
        content = const LANSharingScreen(embedded: true);
        break;
    }

    return Scaffold(
      backgroundColor: context.appBg,
      body: SafeArea(
        child: Column(
          children: [
            SfBrowserHeader(
              title: loc.title,
              onBack: () => setState(() => _selectedLocation = null),
              onSearch: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const UnifiedSearchScreen()),
              ),
            ),
            Expanded(child: content),
          ],
        ),
      ),
    );
  }

  // ────────────────────────────────────────────────────────────────────────
  // Desktop layout (wide screens)
  // ────────────────────────────────────────────────────────────────────────
  Widget _buildDesktop(BuildContext context) {
    return Scaffold(
      backgroundColor: context.appBg,
      appBar: AppBar(
        elevation: 0,
        title: Text('Browse', style: TextStyle(color: context.appFg)),
        actions: [
          IconButton(
            icon: Icon(Icons.search, color: context.appFgDim),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const UnifiedSearchScreen()),
              );
            },
          ),
          if (_selectedLocation?.type == BrowseLocationType.local)
            IconButton(
              icon: Icon(
                _previewVisible ? Icons.unfold_less : Icons.unfold_more,
                color: _previewVisible ? context.appAccent : context.appFgDim,
              ),
              onPressed: () => setState(() => _previewVisible = !_previewVisible),
              tooltip: 'Toggle Preview',
            ),
        ],
      ),
      body: _locations.isEmpty
          ? const Center(child: CircularProgressIndicator())
          : Row(
              children: [
                SizedBox(
                  width: 240,
                  child: Container(
                    color: context.appBgDim,
                    child: ListView(
                      children: _locations.map((loc) {
                        final isSelected = _selectedLocation?.id == loc.id;
                        return Material(
                          color: Colors.transparent,
                          child: ListTile(
                            leading: Icon(
                              loc.icon,
                              color: isSelected
                                  ? context.appAccent
                                  : context.appFgDim,
                            ),
                            title: Text(
                              loc.title,
                              style: TextStyle(
                                color: isSelected
                                    ? context.appAccent
                                    : context.appFg,
                              ),
                            ),
                            subtitle: loc.subtitle != null
                                ? Text(
                                    loc.subtitle!,
                                    style: TextStyle(
                                      color: context.appFgDim,
                                      fontSize: 12,
                                    ),
                                  )
                                : null,
                            selected: isSelected,
                            selectedTileColor:
                                context.appAccent.withValues(alpha: 0.08),
                            onTap: () {
                              setState(() {
                                _selectedLocation = loc;
                                _selectedItem = null;
                              });
                            },
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                ),
                const VerticalDivider(width: 1),
                Expanded(child: _buildDetailView()),
              ],
            ),
    );
  }

  Widget _buildDetailView() {
    if (_selectedLocation == null) return const SizedBox();
    Widget content;
    switch (_selectedLocation!.type) {
      case BrowseLocationType.local:
        if (!_hasLocalPermission) {
          content = const SafBrowserScreen();
        } else {
          content = FileBrowser(
            initialPath: _initialPathFor(_selectedLocation!),
            key: ValueKey(_selectedLocation!.id),
            onItemSelected: (item) {
              setState(() {
                _selectedItem = item;
                // On the wide master-detail layout the side preview panel is
                // the only tap feedback — reveal it if the user closed it.
                if (!_previewVisible) _previewVisible = true;
              });
            },
            onPathChanged: (path) {
              _rememberPosition(_selectedLocation!.id, path);
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) {
                  setState(() => _selectedItem = null);
                }
              });
            },
          );
        }
        break;
      case BrowseLocationType.cloud:
        content = CloudBrowserScreen(
          key: ValueKey(_selectedLocation!.id),
          initialProvider: _selectedLocation!.cloudProvider,
          embedded: true,
        );
        break;
      case BrowseLocationType.network:
        content = const NetworkScreen(embedded: true);
        break;
      case BrowseLocationType.lan:
        content = const LANSharingScreen(embedded: true);
        break;
    }

    if (_selectedLocation!.type == BrowseLocationType.local &&
        _previewVisible &&
        _selectedItem != null) {
      return Row(
        children: [
          Expanded(child: content),
          const VerticalDivider(width: 1),
          PreviewPanel(
            item: _selectedItem,
            width: 280,
            onClose: () => setState(() => _previewVisible = false),
          ),
        ],
      );
    }
    return content;
  }
}

// ──────────────────────────────────────────────────────────────────────────
// Quick categories: Documents / Images / Audio / Video tiles.
// ──────────────────────────────────────────────────────────────────────────
class _QuickCategoriesGrid extends StatelessWidget {
  final void Function(CategoryType) onTap;
  const _QuickCategoriesGrid({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final items = <(String, IconData, Color, CategoryType)>[
      ('Documents', Icons.article_rounded, const Color(0xFF2E80E6),
          CategoryType.documents),
      ('Images', Icons.image_rounded, const Color(0xFF34A853),
          CategoryType.photos),
      ('Audio', Icons.music_note_rounded, const Color(0xFFB05CE6),
          CategoryType.audio),
      ('Video', Icons.play_circle_rounded, const Color(0xFFE04848),
          CategoryType.videos),
    ];

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: LayoutBuilder(builder: (context, constraints) {
        const gap = 10.0;
        final w = (constraints.maxWidth - gap * 3) / 4;
        return Row(
          children: [
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) const SizedBox(width: gap),
              SizedBox(
                width: w,
                child: _CategoryTile(
                  label: items[i].$1,
                  icon: items[i].$2,
                  color: items[i].$3,
                  onTap: () => onTap(items[i].$4),
                ),
              ),
            ],
          ],
        );
      }),
    );
  }
}

class _CategoryTile extends StatelessWidget {
  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;
  const _CategoryTile({
    required this.label,
    required this.icon,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
          decoration: BoxDecoration(
            color: context.appBgDark,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: context.appBorder),
          ),
          child: Column(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: context.isDark ? 0.18 : 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: color, size: 18),
              ),
              const SizedBox(height: 7),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: context.appFg,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RecentRowHeader extends StatelessWidget {
  final VoidCallback onTap;
  const _RecentRowHeader({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 26, 20, 6),
      child: Row(
        children: [
          Text(
            'RECENT FILES & FOLDERS',
            style: TextStyle(
              color: context.appAccent,
              fontSize: 12,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.4,
            ),
          ),
          const Spacer(),
          GestureDetector(
            onTap: onTap,
            child: Row(
              children: [
                Text(
                  'See all',
                  style: TextStyle(
                    color: context.appAccent,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(width: 2),
                Icon(Icons.arrow_forward_rounded,
                    color: context.appAccent, size: 14),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ──────────────────────────────────────────────────────────────────────────
// Recent files & folders list — common folders first, then recent files.
// ──────────────────────────────────────────────────────────────────────────
class _RecentFilesAndFolders extends StatefulWidget {
  final List<Directory> homeDirs;
  const _RecentFilesAndFolders({required this.homeDirs});

  @override
  State<_RecentFilesAndFolders> createState() => _RecentFilesAndFoldersState();
}

class _RecentFilesAndFoldersState extends State<_RecentFilesAndFolders> {
  // Stable future across rebuilds (see _SharedRecentList note).
  late final Future<List<File>> _recentFuture =
      MediaIndexerService().getRecentFiles();

  String _dirMeta(String name) {
    switch (p.basename(name).toLowerCase()) {
      case 'dcim':
        return 'Folder · Camera';
      case 'download':
      case 'downloads':
        return 'Folder · Downloads';
      case 'music':
        return 'Folder · Music';
      case 'pictures':
        return 'Folder · Pictures';
      case 'movies':
      case 'videos':
        return 'Folder · Videos';
      case 'documents':
        return 'Folder · Documents';
      default:
        return 'Folder';
    }
  }

  IconData _dirIcon(String name) {
    switch (p.basename(name).toLowerCase()) {
      case 'dcim':
        return Icons.camera_alt_rounded;
      case 'download':
      case 'downloads':
        return Icons.download_rounded;
      case 'music':
        return Icons.music_note_rounded;
      case 'pictures':
        return Icons.image_rounded;
      case 'movies':
      case 'videos':
        return Icons.movie_rounded;
      case 'documents':
        return Icons.article_rounded;
      default:
        return Icons.folder_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final folderRows = widget.homeDirs.take(4).map((dir) {
      final name = p.basename(dir.path);
      final icon = _dirIcon(name);
      return SfFolderRow(
        name: name,
        meta: _dirMeta(name),
        onTap: () => setStateSafe(context, dir),
        icon: icon,
      );
    }).toList();

    return FutureBuilder<List<File>>(
      future: _recentFuture,
      builder: (context, snapshot) {
        final files = <File>[...?snapshot.data?.take(4)];
        if (!snapshot.hasData &&
            snapshot.connectionState == ConnectionState.waiting) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          );
        }
        if (folderRows.isEmpty && files.isEmpty) {
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            child: Text(
              'Nothing here yet.',
              style: TextStyle(color: context.appFgDim, fontSize: 13),
            ),
          );
        }
        return Column(
          children: [
            ...folderRows,
            for (final file in files.take(4))
              SfFileRow(
                name: p.basename(file.path),
                sizeBytes: _safeSize(file),
                modified: _safeModified(file),
                onTap: () => GlobalFileOpener.open(context, file.path),
                onMore: () {},
              ),
          ],
        );
      },
    );
  }

  int? _safeSize(File f) {
    try {
      final s = f.statSync();
      return s.type == FileSystemEntityType.file ? s.size : null;
    } catch (_) {
      return null;
    }
  }

  DateTime? _safeModified(File f) {
    try {
      return f.statSync().modified;
    } catch (_) {
      return null;
    }
  }

  /// Jump into a folder needs the location selection to be a local browse —
  /// the dashboard can't reach the parent's state directly, so bubble up
  /// through the screen's own state instead.
  void setStateSafe(BuildContext context, Directory dir) {
    final state = context
        .findAncestorStateOfType<_BrowseScreenState>();
    if (state != null) {
      state.openLocalPath(dir.path);
    }
  }
}
