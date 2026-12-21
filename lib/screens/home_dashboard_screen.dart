import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../theme/app_colors.dart';
import '../services/media_indexer_service.dart';
import '../services/points_service.dart';
import '../services/cloud_account_manager.dart';
import 'cloud_browser_screen.dart' show CloudProvider;
import '../utils/global_file_opener.dart';
import '../widgets/sf_design.dart';
import '../widgets/sf_buttons.dart';
import '../screens/recent_files_screen.dart';
import '../screens/unified_search_screen.dart';
import '../screens/document_scanner_screen.dart';

class HomeDashboardScreen extends StatelessWidget {
  final VoidCallback onOpenStorage;
  final VoidCallback onOpenTools;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenCloud;
  final VoidCallback onOpenLan;
  final VoidCallback onOpenNetwork;

  const HomeDashboardScreen({
    super.key,
    required this.onOpenStorage,
    required this.onOpenTools,
    required this.onOpenSettings,
    required this.onOpenCloud,
    required this.onOpenLan,
    required this.onOpenNetwork,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.appBg,
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            // ── Header: logo row ──
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 12, 0),
                child: Row(
                  children: [
                    _LogoMark(),
                    const SizedBox(width: 10),
                    Expanded(
                      // Hidden dev grant: long-press the title for +20,000.
                      child: GestureDetector(
                        onLongPress: () async {
                          await PointsService.instance.grantDev();
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Dev grant: +20,000 points'),
                                duration: Duration(seconds: 2),
                              ),
                            );
                          }
                        },
                        child: Text.rich(
                          TextSpan(
                            style: TextStyle(
                              fontSize: 23,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.2,
                            ),
                            children: [
                              TextSpan(
                                text: 'Sword',
                                style: TextStyle(color: context.appHeading),
                              ),
                              TextSpan(
                                text: 'Forge',
                                style: TextStyle(color: context.appAccent),
                              ),
                            ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: 'Settings',
                      icon: Icon(Icons.person_outline_rounded,
                          color: context.appFgDim),
                      onPressed: onOpenSettings,
                    ),
                    IconButton(
                      tooltip: 'Search',
                      icon: Icon(Icons.search_rounded, color: context.appFgDim),
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const UnifiedSearchScreen(),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // ── Greeting ──
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      'Good day,',
                      style: TextStyle(color: context.appFgDim, fontSize: 15),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        'Sword User',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: context.appHeading,
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Icon(
                      sfGreetingIcon(),
                      color: context.appAmber,
                      size: 18,
                    ),
                  ],
                ),
              ),
            ),

            // ── Search bar ──
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
                child: Semantics(
                  button: true,
                  label: 'Search files and documents',
                  child: SfSearchPill(
                    hint: 'Search files, apps, documents...',
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => const UnifiedSearchScreen(),
                      ),
                    ),
                  ),
                ),
              ),
            ),

            // ── Hero card ──
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
                child: _HeroCard(
                  onBrowse: onOpenStorage,
                  onScan: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const DocumentScannerScreen(),
                    ),
                  ),
                ),
              ),
            ),

            // ── Storage sources ──
            SliverToBoxAdapter(
              child: _StorageSources(
                onPhone: onOpenStorage,
                onCloud: onOpenCloud,
                onNetwork: onOpenNetwork,
                onLan: onOpenLan,
              ),
            ),

            // ── Recent files (See all → RecentFilesScreen) ──
            SliverToBoxAdapter(
              child: _RecentHeader(onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const RecentFilesScreen()),
              )),
            ),
            SliverToBoxAdapter(child: _SharedRecentList()),
            const SliverToBoxAdapter(child: SizedBox(height: 24)),
          ],
        ),
      ),
    );
  }
}

// ──────────────────────────────────────────────────────────────────────────
// Logo mark — gradient rounded square with the "S" sword glyph.
// ──────────────────────────────────────────────────────────────────────────
class _LogoMark extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: Colors.white,
        boxShadow: [
          BoxShadow(
            offset: const Offset(0, 2),
            blurRadius: 6,
            color: Colors.black.withValues(alpha: 0.25),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Image.asset(
          'assets/branding/swordforge_logo.png',
          fit: BoxFit.cover,
        ),
      ),
    );
  }
}

// ──────────────────────────────────────────────────────────────────────────
// Hero card — gradient banner with "Your files. One place." + two CTAs,
// as in the cream mockup.
// ──────────────────────────────────────────────────────────────────────────
class _HeroCard extends StatelessWidget {
  final VoidCallback onBrowse;
  final VoidCallback onScan;
  const _HeroCard({required this.onBrowse, required this.onScan});

  @override
  Widget build(BuildContext context) {
    final grad = context.isDark
        ? const [Color(0xFF16405E), Color(0xFF0B2740)]
        : const [Color(0xFF2E80E6), Color(0xFF1D4F8A)];
    final accentBtn = context.isDark
        ? const Color(0xFF3DC2F5)
        : const Color(0xFF2E80E6);

    return Container(
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: grad,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Your files. One place.',
            style: TextStyle(
              color: Colors.white,
              fontSize: context.isDark ? 20 : 22,
              fontWeight: FontWeight.w800,
              height: 1.2,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Manage, view and work with all your files — locally, in the '
            'cloud or on your network.',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.80),
              fontSize: 13,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 16),
          LayoutBuilder(builder: (context, constraints) {
            final wide = constraints.maxWidth > 360;
            final btns = <Widget>[
              _HeroButton(
                icon: Icons.folder_open_rounded,
                label: 'Browse files',
                color: accentBtn,
                onTap: onBrowse,
              ),
              _HeroButton(
                icon: Icons.document_scanner_rounded,
                label: 'Scan document',
                color: const Color(0xFF2E9147),
                onTap: onScan,
              ),
            ];
            if (wide) {
              return Row(
                children: [
                  Expanded(child: btns[0]),
                  const SizedBox(width: 10),
                  Expanded(child: btns[1]),
                ],
              );
            }
            return Column(
              children: [
                SizedBox(
                  width: double.infinity,
                  child: btns[0],
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: btns[1],
                ),
              ],
            );
          }),
        ],
      ),
    );
  }
}

class _HeroButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  const _HeroButton({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: Colors.white, size: 18),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              const Icon(Icons.arrow_forward_rounded,
                  color: Colors.white, size: 15),
            ],
          ),
        ),
      ),
    );
  }
}

// ──────────────────────────────────────────────────────────────────────────
// Storage sources — horizontal strip of Phone / Drive / Dropbox / Network.
// ──────────────────────────────────────────────────────────────────────────
class _StorageSources extends StatelessWidget {
  final VoidCallback onPhone;
  final VoidCallback onCloud;
  final VoidCallback onNetwork;
  final VoidCallback onLan;

  const _StorageSources({
    required this.onPhone,
    required this.onCloud,
    required this.onNetwork,
    required this.onLan,
  });

  @override
  Widget build(BuildContext context) {
    final accounts = CloudAccountManager().getAccounts();
    final driveOk = accounts.any((a) =>
        a.provider == CloudProvider.googleDrive && a.isConnected);
    final dropboxOk = accounts.any((a) =>
        a.provider == CloudProvider.dropbox && a.isConnected);

    final items = <_SourceItem>[
      _SourceItem(
        label: 'Phone',
        status: 'Local',
        icon: Icons.smartphone_rounded,
        color: context.appAccent,
        onTap: onPhone,
      ),
      _SourceItem(
        label: 'Drive',
        status: driveOk ? 'Connected' : 'Tap to add',
        icon: Icons.add_to_drive_rounded,
        color: driveOk ? context.appGreen : context.appFgDim,
        statusColor: driveOk ? context.appGreen : null,
        onTap: onCloud,
      ),
      _SourceItem(
        label: 'Dropbox',
        status: dropboxOk ? 'Connected' : 'Tap to add',
        icon: Icons.cloud_rounded,
        color: dropboxOk ? context.appGreen : context.appFgDim,
        statusColor: dropboxOk ? context.appGreen : null,
        onTap: onCloud,
      ),
      _SourceItem(
        label: 'Network',
        status: 'WebDAV · SFTP',
        icon: Icons.dns_rounded,
        color: context.appPurple,
        onTap: onNetwork,
      ),
      _SourceItem(
        label: 'LAN',
        status: 'Wi-Fi share',
        icon: Icons.wifi_rounded,
        color: context.appTeal,
        onTap: onLan,
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 10),
          child: Text(
            'STORAGE SOURCES',
            style: TextStyle(
              color: context.appAccent,
              fontSize: 12,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.4,
            ),
          ),
        ),
        SizedBox(
          height: 84,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (context, index) => items[index],
          ),
        ),
      ],
    );
  }
}

class _SourceItem extends StatelessWidget {
  final String label;
  final String status;
  final IconData icon;
  final Color color;
  final Color? statusColor;
  final VoidCallback onTap;

  const _SourceItem({
    required this.label,
    required this.status,
    required this.icon,
    required this.color,
    this.statusColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return SfGlowCard(
      onTap: onTap,
      radius: 14,
      tint: color,
      child: Container(
        width: 74,
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: color, size: 26),
              const SizedBox(height: 4),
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
              Text(
                status,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: statusColor ?? context.appFgDim,
                  fontSize: 10,
                ),
              ),
            ],
          ),
        ),
    );
  }
}

class _RecentHeader extends StatelessWidget {
  final VoidCallback onTap;
  const _RecentHeader({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 6),
      child: Row(
        children: [
          Text(
            'RECENT FILES',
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

/// Recent files list — shared design so Home and Browse render identical rows.
class _SharedRecentList extends StatefulWidget {
  const _SharedRecentList();

  @override
  State<_SharedRecentList> createState() => _SharedRecentListState();
}

class _SharedRecentListState extends State<_SharedRecentList> {
  // Held in state so parent rebuilds (tab switches, mini-player toggles,
  // resume handlers) never reset the FutureBuilder to waiting — the service
  // memoizes the underlying data, but an identity-stable future also avoids
  // the loader flash.
  late final Future<List<File>> _future = MediaIndexerService().getRecentFiles();

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<File>>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 30),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          );
        }
        final files = snapshot.data ?? const <File>[];
        if (files.isEmpty) {
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            child: Text(
              'No recent files yet.',
              style: TextStyle(color: context.appFgDim, fontSize: 13),
            ),
          );
        }
        final shown = files.take(5).toList();
        return Column(
          children: [for (final file in shown) _wrap(context, file)],
        );
      },
    );
  }

  Widget _wrap(BuildContext context, File file) {
    final name = p.basename(file.path);
    return SfFileRow(
      name: name,
      sizeBytes: _safeSizeOf(file),
      modified: _safeModifiedOf(file),
      onTap: () => GlobalFileOpener.open(context, file.path),
      onMore: () => _showFileMenu(context, file),
    );
  }

  int? _safeSizeOf(File f) {
    try {
      final s = f.statSync();
      return s.type == FileSystemEntityType.file ? s.size : null;
    } catch (_) {
      return null;
    }
  }

  DateTime? _safeModifiedOf(File f) {
    try {
      return f.statSync().modified;
    } catch (_) {
      return null;
    }
  }

  void _showFileMenu(BuildContext context, File file) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: context.isDark ? const Color(0xFF11203A) : const Color(0xFFFDFBF6),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: SfFileTypeTile(name: p.basename(file.path)),
              title: Text(
                p.basename(file.path),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: context.appFg,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            ListTile(
              leading: Icon(Icons.open_in_new_rounded, color: Colors.green),
              title: Text('Open', style: TextStyle(color: context.appFg)),
              onTap: () {
                Navigator.pop(sheetContext);
                GlobalFileOpener.open(context, file.path);
              },
            ),
            ListTile(
              leading: Icon(Icons.folder_open_rounded, color: Colors.grey),
              title: Text(
                'Path: ${file.path}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: context.appFg, fontSize: 13),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
