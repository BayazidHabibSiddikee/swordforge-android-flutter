import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'package:http/http.dart' as http;
import 'package:file_picker/file_picker.dart';

import '../theme/theme.dart';
import '../theme/app_colors.dart';
import '../utils/constants.dart' show AppPaths;
import '../services/google_drive_service.dart';
import '../services/dropbox_service.dart';
import '../services/opendrive_service.dart';
import '../services/points_service.dart';
import '../services/ad_manager.dart';
import '../utils/global_file_opener.dart';
import '../widgets/premium_gate.dart';

enum CloudProvider { googleDrive, dropbox, openDrive }

enum CloudViewMode { list, grid }

enum CloudSortField { name, size, date, type }

/// Unified cloud browser screen for Google Drive, Dropbox, and OpenDrive.
/// Designed to visually and functionally match the SwordForge File Manager.
class CloudBrowserScreen extends StatefulWidget {
  final CloudProvider? initialProvider;
  final bool embedded;
  const CloudBrowserScreen({super.key, this.initialProvider, this.embedded = false});

  @override
  State<CloudBrowserScreen> createState() => _CloudBrowserScreenState();
}

class _CloudBrowserScreenState extends State<CloudBrowserScreen>
    with AutomaticKeepAliveClientMixin, WidgetsBindingObserver {
  @override
  bool get wantKeepAlive => true;

  late CloudProvider _currentProvider;
  CloudViewMode _viewMode = CloudViewMode.list;
  CloudSortField _sortField = CloudSortField.name;
  bool _sortAscending = true;

  final GoogleDriveService _gDrive = GoogleDriveService();
  final DropboxService _dropbox = DropboxService();
  final OpenDriveService _openDrive = OpenDriveService();

  List<CloudFile> _files = [];
  bool _loading = false;
  bool _uploading = false;
  String? _error;
  String _currentPath = '/';
  bool _selectMode = false;
  final Set<String> _selectedIds = {};

  // Drive-style search within the current location (client-side).
  final TextEditingController _searchCtrl = TextEditingController();

  /// Drives the scroll-collapse of the header rows (Drive-style: they nudge
  /// upward and shrink while scrolling the file list, restore on scroll up).
  final ScrollController _listCtrl = ScrollController();
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _currentProvider = widget.initialProvider ?? CloudProvider.googleDrive;
    WidgetsBinding.instance.addObserver(this);
    _loadConfigs();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _searchCtrl.dispose();
    _listCtrl.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Config refresh only: token states can change in external browsers
      // (OAuth). File listings are NOT re-fetched — a connected account that
      // already has a loaded list stays put; manual pull-to-refresh remains
      // available. This was re-downloading the whole cloud tree on every
      // return-to-app.
      _loadConfigs(reloadFiles: false);
    }
  }

  Future<void> _loadConfigs({bool reloadFiles = true}) async {
    await _gDrive.loadConfig();
    await _dropbox.loadConfig();
    await _openDrive.loadConfig();

    if (mounted) {
      setState(() {});
      if (_isConnected && reloadFiles) {
        _listFiles();
      }
    }
  }

  bool get _isConnected =>
      (_currentProvider == CloudProvider.googleDrive && _gDrive.isConnected) ||
      (_currentProvider == CloudProvider.dropbox && _dropbox.isConnected) ||
      (_currentProvider == CloudProvider.openDrive && _openDrive.isConnected);

  /// Files after client-side name search is applied.
  List<CloudFile> get _visibleFiles {
    final q = _searchQuery.trim().toLowerCase();
    if (q.isEmpty) return _sortedFiles;
    return _sortedFiles
        .where((f) => f.name.toLowerCase().contains(q))
        .toList();
  }

  IconData _providerIcon(CloudProvider provider) {
    switch (provider) {
      case CloudProvider.googleDrive:
        return Icons.cloud;
      case CloudProvider.dropbox:
        return Icons.storage;
      case CloudProvider.openDrive:
        return Icons.cloud_sync;
    }
  }

  /// Bottom sheet for switching between cloud providers.
  Future<void> _showProviderSwitchSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: OneDarkColors.bgDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                'Switch provider',
                style: TextStyle(
                  color: OneDarkColors.fg,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            _providerSheetRow(
              ctx,
              provider: CloudProvider.googleDrive,
              icon: Icons.cloud,
              label: 'Google Drive',
              connected: _gDrive.isConnected,
              account: _gDrive.userEmail,
            ),
            _providerSheetRow(
              ctx,
              provider: CloudProvider.dropbox,
              icon: Icons.storage,
              label: 'Dropbox',
              connected: _dropbox.isConnected,
              account: _dropbox.accountEmail,
            ),
            _providerSheetRow(
              ctx,
              provider: CloudProvider.openDrive,
              icon: Icons.cloud_sync,
              label: 'OpenDrive',
              connected: _openDrive.isConnected,
              account: null,
            ),
            ListTile(
              leading: Icon(Icons.close, color: OneDarkColors.fgDim),
              title:
                  Text('Cancel', style: TextStyle(color: OneDarkColors.fgDim)),
              onTap: () => Navigator.pop(ctx),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Widget _providerSheetRow(
    BuildContext ctx, {
    required CloudProvider provider,
    required IconData icon,
    required String label,
    required bool connected,
    String? account,
  }) {
    final selected = _currentProvider == provider;
    return ListTile(
      leading: Icon(
        icon,
        color: connected ? OneDarkColors.green : OneDarkColors.fgDim,
      ),
      title: Text(
        label,
        style: TextStyle(
          color: selected ? OneDarkColors.cyan : OneDarkColors.fg,
          fontSize: 14,
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
        ),
      ),
      subtitle: account != null
          ? Text(
              account,
              style: TextStyle(color: OneDarkColors.fgDim, fontSize: 11),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            )
          : null,
      trailing: connected
          ? Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: OneDarkColors.green,
                shape: BoxShape.circle,
              ),
            )
          : null,
      onTap: () {
        Navigator.pop(ctx);
        if (!selected) {
          setState(() {
            _currentProvider = provider;
            _files = [];
            _currentPath = '/';
            _selectedIds.clear();
            _selectMode = false;
          });
          if (_isConnected) _listFiles();
        }
      },
    );
  }

  /// Sort menu as a bottom sheet (mirrors the old toolbar sort popup).
  Future<void> _showSortSheet() async {
    final field = await showModalBottomSheet<CloudSortField>(
      context: context,
      backgroundColor: OneDarkColors.bgDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                'Sort by',
                style: TextStyle(
                  color: OneDarkColors.fg,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            for (final entry in _sortEntries)
              ListTile(
                leading: Icon(entry.$3, color: OneDarkColors.cyan),
                title: Text(
                  entry.$2,
                  style: TextStyle(
                    color: _sortField == entry.$1
                        ? OneDarkColors.cyan
                        : OneDarkColors.fg,
                    fontSize: 14,
                    fontWeight: _sortField == entry.$1
                        ? FontWeight.w700
                        : FontWeight.w500,
                  ),
                ),
                trailing: _sortField == entry.$1
                    ? Icon(
                        _sortAscending
                            ? Icons.arrow_upward
                            : Icons.arrow_downward,
                        color: OneDarkColors.cyan,
                        size: 16,
                      )
                    : null,
                onTap: () => Navigator.pop(ctx, entry.$1),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (field == null) return;
    setState(() {
      if (_sortField == field) {
        _sortAscending = !_sortAscending;
      } else {
        _sortField = field;
        _sortAscending = true;
      }
    });
  }

  static const List<(CloudSortField, String, IconData)> _sortEntries = [
    (CloudSortField.name, 'Name', Icons.sort_by_alpha),
    (CloudSortField.size, 'Size', Icons.data_usage),
    (CloudSortField.date, 'Date modified', Icons.calendar_today),
    (CloudSortField.type, 'File type', Icons.category),
  ];

  String get _currentProviderKey {
    switch (_currentProvider) {
      case CloudProvider.googleDrive:
        return 'google_drive';
      case CloudProvider.dropbox:
        return 'dropbox';
      case CloudProvider.openDrive:
        return 'open_drive';
    }
  }

  String get _currentAccountLabel {
    if (_currentProvider == CloudProvider.googleDrive) {
      return _gDrive.userEmail ?? _gDrive.userName ?? 'Google Drive';
    } else if (_currentProvider == CloudProvider.dropbox) {
      return _dropbox.accountEmail ?? _dropbox.accountName ?? 'Dropbox';
    } else {
      return 'OpenDrive';
    }
  }

  List<CloudFile> get _sortedFiles {
    final list = List<CloudFile>.from(_files);
    list.sort((a, b) {
      if (a.isDirectory && !b.isDirectory) return -1;
      if (!a.isDirectory && b.isDirectory) return 1;

      int comp = 0;
      switch (_sortField) {
        case CloudSortField.name:
          comp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
          break;
        case CloudSortField.size:
          comp = a.size.compareTo(b.size);
          break;
        case CloudSortField.date:
          final aDate = a.modifiedTime ?? DateTime.fromMillisecondsSinceEpoch(0);
          final bDate = b.modifiedTime ?? DateTime.fromMillisecondsSinceEpoch(0);
          comp = aDate.compareTo(bDate);
          break;
        case CloudSortField.type:
          comp = a.extension.compareTo(b.extension);
          break;
      }
      return _sortAscending ? comp : -comp;
    });
    return list;
  }

  Future<void> _listFiles() async {
    if (!mounted || !_isConnected) return;

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      List<CloudFile> files;
      if (_currentProvider == CloudProvider.googleDrive) {
        String? folderId;
        if (_currentPath != '/') {
          folderId = await _gDrive.getFolderIdFromPath(_currentPath);
        }
        files = await _gDrive.listFolder(folderId: folderId);
      } else if (_currentProvider == CloudProvider.dropbox) {
        files = await _dropbox.listFolder(path: _currentPath);
      } else {
        files = await _openDrive.listFolder();
      }

      if (mounted) {
        setState(() {
          _files = files;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      }
    }
  }

  void _navigateToFolder(CloudFile folder) {
    final newPath = _currentProvider == CloudProvider.googleDrive
        ? '$_currentPath${folder.name}/'
        : '$_currentPath${folder.name}';
    setState(() {
      _currentPath = newPath;
      _selectedIds.clear();
    });
    _listFiles();
  }

  void _navigateUp() {
    if (_currentPath == '/') return;
    String normalized;
    if (_currentProvider == CloudProvider.googleDrive) {
      final parts = _currentPath.split('/').where((p) => p.isNotEmpty).toList();
      if (parts.length <= 1) {
        setState(() {
          _currentPath = '/';
          _selectedIds.clear();
        });
        _listFiles();
        return;
      }
      parts.removeLast();
      normalized = parts.isEmpty ? '/' : '/${parts.join('/')}/';
    } else {
      final idx = _currentPath.lastIndexOf('/');
      normalized = idx <= 0 ? '/' : _currentPath.substring(0, idx);
      if (!normalized.endsWith('/')) normalized += '/';
    }
    setState(() {
      _currentPath = normalized;
      _selectedIds.clear();
    });
    _listFiles();
  }

  void _navigateToPath(String path) {
    setState(() {
      _currentPath = path;
      _selectedIds.clear();
    });
    _listFiles();
  }

  // ── Connection Actions (No repeated charge if already unlocked) ───────────

  Future<void> _connectGoogleDrive() async {
    final ps = PointsService.instance;
    final isUnlocked = await ps.isCloudUnlocked('google_drive');

    if (!isUnlocked) {
      bool proceeded = false;
      await AdManager.gateFeature(
        context: context,
        cost: 40,
        actionName: 'Connect to Google Drive',
        spendAction: () => ps.spendCloudSignup(),
        onSuccess: () => proceeded = true,
      );
      if (!proceeded) return;
    }

    final success = await _gDrive.connect();
    if (mounted) {
      setState(() {});
      if (success) {
        await ps.setCloudUnlocked('google_drive');
        _listFiles();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Connected to Google Drive')),
        );
      } else {
        final errorMsg = _gDrive.lastError ?? 'Check your internet or Google account';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Couldn\'t connect to Google Drive -- $errorMsg',
            ),
          ),
        );
      }
    }
  }

  Future<void> _connectDropbox() async {
    final ps = PointsService.instance;
    final isUnlocked = await ps.isCloudUnlocked('dropbox');

    if (!isUnlocked) {
      bool proceeded = false;
      await AdManager.gateFeature(
        context: context,
        cost: 40,
        actionName: 'Connect to Dropbox',
        spendAction: () => ps.spendCloudSignup(),
        onSuccess: () => proceeded = true,
      );
      if (!proceeded) return;
    }

    final success = await _dropbox.connect();
    if (mounted) {
      setState(() {});
      if (success) {
        await ps.setCloudUnlocked('dropbox');
        _listFiles();
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Connected to Dropbox')));
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Couldn\'t connect to Dropbox -- check your internet',
            ),
          ),
        );
      }
    }
  }

  Future<void> _connectOpenDrive() async {
    final ps = PointsService.instance;
    final isUnlocked = await ps.isCloudUnlocked('open_drive');

    if (!isUnlocked) {
      bool proceeded = false;
      await AdManager.gateFeature(
        context: context,
        cost: 40,
        actionName: 'Connect to OpenDrive',
        spendAction: () => ps.spendCloudSignup(),
        onSuccess: () => proceeded = true,
      );
      if (!proceeded) return;
    }

    final success = await _openDrive.connect();
    if (mounted) {
      setState(() {});
      if (success) {
        await ps.setCloudUnlocked('open_drive');
        _listFiles();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Connected to OpenDrive')),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Couldn\'t connect to OpenDrive -- check your internet',
            ),
          ),
        );
      }
    }
  }

  Future<void> _disconnectCurrent() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: OneDarkColors.bgDark,
        title: Text('Disconnect $_currentProviderName?', style: TextStyle(color: context.appFg)),
        content: Text(
          'You will be signed out from this cloud provider. Your unlock status remains saved, so reconnecting will always be free.',
          style: TextStyle(color: context.appFgDim, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel', style: TextStyle(color: context.appFgDim)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('Disconnect', style: TextStyle(color: context.appRed)),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    if (_currentProvider == CloudProvider.googleDrive) {
      await _gDrive.disconnect();
    } else if (_currentProvider == CloudProvider.dropbox) {
      await _dropbox.disconnect();
    } else {
      await _openDrive.disconnect();
    }

    if (mounted) {
      setState(() {
        _files = [];
        _selectedIds.clear();
        _selectMode = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Disconnected from $_currentProviderName')),
      );
    }
  }

  String get _currentProviderName {
    return _providerName(_currentProvider);
  }

  /// Display name of a cloud provider.
  String _providerName(CloudProvider provider) {
    switch (provider) {
      case CloudProvider.googleDrive:
        return 'Google Drive';
      case CloudProvider.dropbox:
        return 'Dropbox';
      case CloudProvider.openDrive:
        return 'OpenDrive';
    }
  }

  /// Whether the given provider is connected.
  bool _providerConnected(CloudProvider provider) {
    return switch (provider) {
      CloudProvider.googleDrive => _gDrive.isConnected,
      CloudProvider.dropbox => _dropbox.isConnected,
      CloudProvider.openDrive => _openDrive.isConnected,
    };
  }

  // ── File Operations ───────────────────────────────────────────────────────

  Future<void> _uploadFile() async {
    final results = await FilePicker.pickFiles(
      type: FileType.any,
      allowMultiple: false,
    );
    if (results.isEmpty || results.first.path == null || !mounted) return;

    bool proceeded = false;
    await AdManager.gateFeature(
      context: context,
      cost: 10,
      actionName: 'Cloud Upload',
      spendAction: () => PointsService.instance.spendCloudAPI(),
      onSuccess: () => proceeded = true,
    );
    if (!proceeded || !mounted) return;

    setState(() => _uploading = true);
    try {
      final filePath = results.first.path!;
      final fileName = results.first.name;
      final fileBytes = await File(filePath).readAsBytes();
      bool ok = false;
      if (_currentProvider == CloudProvider.googleDrive) {
        final uploaded = await _gDrive.uploadBytes(fileBytes, fileName);
        ok = uploaded != null;
      } else if (_currentProvider == CloudProvider.dropbox) {
        final remotePath = _currentPath == '/'
            ? '/$fileName'
            : '$_currentPath$fileName';
        ok = await _dropbox.uploadFile(fileBytes, remotePath) != null;
      } else {
        ok = await _openDrive.uploadFile(filePath, fileName) != null;
      }
      if (mounted) {
        setState(() => _uploading = false);
        if (ok) {
          _listFiles();
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('Uploaded $fileName')));
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Upload didn\'t go through -- please retry'),
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _uploading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Upload didn\'t go through -- please retry'),
          ),
        );
      }
    }
  }

  Future<void> _createFolder() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: OneDarkColors.bgDark,
        title: Text('New Folder', style: TextStyle(color: context.appFg)),
        content: TextField(
          controller: controller,
          style: TextStyle(color: context.appFg),
          autofocus: true,
          decoration: InputDecoration(
            hintText: 'Folder name',
            hintStyle: TextStyle(color: context.appFgDim),
            filled: true,
            fillColor: OneDarkColors.bg,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: OneDarkColors.border),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('Cancel', style: TextStyle(color: context.appFgDim)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: Text('Create', style: TextStyle(color: context.appCyan)),
          ),
        ],
      ),
    );

    if (name != null && name.isNotEmpty) {
      if (_currentProvider == CloudProvider.googleDrive) {
        final parentId = _currentPath == '/'
            ? 'root'
            : await _gDrive.getFolderIdFromPath(_currentPath);
        await _gDrive.createFolder(name, parentFolderId: parentId);
      } else {
        await _dropbox.createFolder(name, parentPath: _currentPath);
      }
      _listFiles();
    }
  }

  Future<void> _deleteSelected() async {
    if (_selectedIds.isEmpty) return;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: OneDarkColors.bgDark,
        title: Text(
          'Delete ${_selectedIds.length} items?',
          style: TextStyle(color: context.appFg),
        ),
        content: Text(
          'This action cannot be undone.',
          style: TextStyle(color: context.appFgDim),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel', style: TextStyle(color: context.appFgDim)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('Delete', style: TextStyle(color: context.appRed)),
          ),
        ],
      ),
    );

    if (confirm == true) {
      for (final id in _selectedIds) {
        final match = _files.where((f) => f.id == id);
        if (match.isEmpty) continue;
        final file = match.first;
        if (_currentProvider == CloudProvider.googleDrive) {
          await _gDrive.delete(id);
        } else if (_currentProvider == CloudProvider.dropbox) {
          final filePath = '$_currentPath${file.name}';
          await _dropbox.delete(filePath);
        } else {
          await _openDrive.delete(id);
        }
      }
      if (!mounted) return;
      setState(() {
        _selectMode = false;
        _selectedIds.clear();
      });
      _listFiles();
    }
  }


  Future<void> _downloadSelected() async {
    if (_selectedIds.isEmpty) return;
    final selectedFiles = _files.where((f) => _selectedIds.contains(f.id) && !f.isDirectory).toList();
    if (selectedFiles.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Select files (not folders) to download')),
      );
      return;
    }

    // Check for large files
    final largeFiles = selectedFiles.where((f) => f.size > 500 * 1024 * 1024).toList();
    if (largeFiles.isNotEmpty) {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: context.appBgDark,
          title: Text('Large Download Warning', style: TextStyle(color: context.appFg)),
          content: Text(
            '''You are about to download ${largeFiles.length} file(s) larger than 500MB.
This may consume significant device storage and data.

Do you want to proceed?''',
            style: TextStyle(color: context.appFgDim),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text('Cancel', style: TextStyle(color: context.appCyan)),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: context.appRed),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Download'),
            ),
          ],
        ),
      );
      if (confirm != true) return;
      if (!mounted) return;
    }

    // Viewing/downloading files is a basic operation — free.
    setState(() => _uploading = true);
    int successCount = 0;
    try {
      final downloadDir = Directory(AppPaths.swordfmDownloads);
      if (!downloadDir.existsSync()) {
        await downloadDir.create(recursive: true);
      }

      for (final file in selectedFiles) {
        final savePath = p.join(downloadDir.path, file.name);
        if (_currentProvider == CloudProvider.googleDrive) {
          final ok = await _gDrive.downloadFile(file.id, savePath);
          if (ok) successCount++;
        } else if (_currentProvider == CloudProvider.dropbox) {
          final bytes = await _dropbox.downloadBytes(file.id);
          if (bytes != null) {
            await File(savePath).writeAsBytes(bytes);
            successCount++;
          }
        } else if (_currentProvider == CloudProvider.openDrive) {
          final url = await _openDrive.getDownloadUrl(file.id);
          if (url != null) {
            final resp = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 30));
            if (resp.statusCode == 200) {
              await File(savePath).writeAsBytes(resp.bodyBytes);
              successCount++;
            }
          }
        }
      }
    } catch (_) {}

    if (mounted) {
      setState(() {
        _uploading = false;
        _selectMode = false;
        _selectedIds.clear();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Downloaded $successCount file(s) to Downloads/SwordForge')),
      );
    }
  }

  Future<void> _renameFile(CloudFile file) async {
    final controller = TextEditingController(text: file.name);
    final newName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: OneDarkColors.bgDark,
        title: Text('Rename', style: TextStyle(color: context.appFg)),
        content: TextField(
          controller: controller,
          style: TextStyle(color: context.appFg),
          autofocus: true,
          decoration: InputDecoration(
            filled: true,
            fillColor: OneDarkColors.bg,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: OneDarkColors.border),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('Cancel', style: TextStyle(color: context.appFgDim)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: Text('Rename', style: TextStyle(color: context.appCyan)),
          ),
        ],
      ),
    );

    if (newName != null && newName.isNotEmpty && newName != file.name) {
      if (_currentProvider == CloudProvider.googleDrive) {
        await _gDrive.rename(file.id, newName);
      } else if (_currentProvider == CloudProvider.dropbox) {
        final oldPath = '$_currentPath${file.name}';
        final newPath = '$_currentPath$newName';
        await _dropbox.rename(oldPath, newPath);
      } else {
        await _openDrive.rename(file.id, newName);
      }
      _listFiles();
    }
  }

  Future<void> _openCloudFile(CloudFile file) async {
    // Opening/viewing files is a basic operation — free.
    if (!mounted) return;
    setState(() => _uploading = true);

    try {
      final cacheDir = await getTemporaryDirectory();
      String fileName = file.name;
      
      // Append correct extension for exported Google Docs so FileOpenRouter knows what to do
      if (_currentProvider == CloudProvider.googleDrive && file.mimeType.startsWith('application/vnd.google-apps.')) {
        if (file.mimeType.contains('document') && !fileName.endsWith('.docx')) {
          fileName += '.docx';
        } else if (file.mimeType.contains('spreadsheet') && !fileName.endsWith('.xlsx')) fileName += '.xlsx';
        else if (file.mimeType.contains('presentation') && !fileName.endsWith('.pptx')) fileName += '.pptx';
        else if (!fileName.endsWith('.pdf')) fileName += '.pdf';
      }

      final tempFile = File('${cacheDir.path}/$fileName');

      if (_currentProvider == CloudProvider.googleDrive) {
        final success = await _gDrive.downloadFile(file.id, tempFile.path, mimeType: file.mimeType);
        if (!success) throw Exception('Google Drive download failed');
      } else if (_currentProvider == CloudProvider.dropbox) {
        final bytes = await _dropbox.downloadBytes(file.id);
        if (bytes == null) throw Exception('Dropbox download failed');
        await tempFile.writeAsBytes(bytes);
      } else if (_currentProvider == CloudProvider.openDrive) {
        final url = await _openDrive.getDownloadUrl(file.id);
        if (url == null) throw Exception('OpenDrive URL failed');
        final response = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 30));
        if (response.statusCode == 200) {
          await tempFile.writeAsBytes(response.bodyBytes);
        } else {
          throw Exception('OpenDrive download failed');
        }
      }

      if (mounted) {
        setState(() => _uploading = false);
        await GlobalFileOpener.open(context, tempFile.path);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _uploading = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Failed to open: $e')));
      }
    }
  }

  Future<void> _shareFile(CloudFile file) async {
    // Sharing/downloading a link is a basic operation — free.
    String? url;
    if (_currentProvider == CloudProvider.googleDrive) {
      url = await _gDrive.getDownloadUrl(file.id);
    } else if (_currentProvider == CloudProvider.dropbox) {
      final filePath = '$_currentPath${file.name}';
      url = await _dropbox.getTemporaryLink(filePath);
    } else {
      url = await _openDrive.getDownloadUrl(file.id);
    }

    if (url != null && mounted) {
      await Clipboard.setData(ClipboardData(text: url));
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Link copied to clipboard')));
    }
  }

  void _showFileDetails(CloudFile file) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: OneDarkColors.bgDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  file.icon,
                  color: file.iconColor,
                  size: 32,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        file.name,
                        style: TextStyle(
                          color: context.appFg,
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        file.isDirectory ? 'Folder' : _formatSize(file.size),
                        style: TextStyle(color: context.appFgDim, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (file.modifiedTime != null) ...[
              const SizedBox(height: 12),
              Text(
                'Modified: ${_formatDate(file.modifiedTime!)}',
                style: TextStyle(color: context.appFgDim, fontSize: 12),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                if (!file.isDirectory)
                  _detailButton(Icons.open_in_new, 'Open', () {
                    Navigator.pop(ctx);
                    _openCloudFile(file);
                  }),
                _detailButton(Icons.share, 'Share', () {
                  Navigator.pop(ctx);
                  _shareFile(file);
                }),
                _detailButton(Icons.edit, 'Rename', () {
                  Navigator.pop(ctx);
                  _renameFile(file);
                }),
                _detailButton(Icons.delete, 'Delete', () async {
                  Navigator.pop(ctx);
                  final confirm = await showDialog<bool>(
                    context: context,
                    builder: (ctx2) => AlertDialog(
                      backgroundColor: OneDarkColors.bgDark,
                      title: Text(
                        'Delete "${file.name}"?',
                        style: TextStyle(color: context.appFg),
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(ctx2, false),
                          child: Text(
                            'Cancel',
                            style: TextStyle(color: context.appFgDim),
                          ),
                        ),
                        TextButton(
                          onPressed: () => Navigator.pop(ctx2, true),
                          child: Text(
                            'Delete',
                            style: TextStyle(color: context.appRed),
                          ),
                        ),
                      ],
                    ),
                  );
                  if (confirm == true) {
                    if (_currentProvider == CloudProvider.googleDrive) {
                      await _gDrive.delete(file.id);
                    } else if (_currentProvider == CloudProvider.dropbox) {
                      await _dropbox.delete('$_currentPath${file.name}');
                    } else {
                      await _openDrive.delete(file.id);
                    }
                    _listFiles();
                  }
                }),
              ],
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Widget _detailButton(IconData icon, String label, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Column(
          children: [
            Icon(icon, color: context.appCyan, size: 22),
            const SizedBox(height: 4),
            Text(
              label,
              style: TextStyle(color: context.appFgDim, fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1048576) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1073741824) return '${(bytes / 1048576).toStringAsFixed(1)} MB';
    return '${(bytes / 1073741824).toStringAsFixed(1)} GB';
  }

  String _formatDate(DateTime? date) {
    if (date == null) return '--';
    return '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
  }

  // ── UI Building Blocks (Matching FileBrowser) ─────────────────────────────

  /// Drive-style search bar filtering the current folder client-side.
  Widget _buildSearchBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 2),
      child: TextField(
        controller: _searchCtrl,
        onChanged: (v) => setState(() => _searchQuery = v),
        style: TextStyle(color: OneDarkColors.fg, fontSize: 14),
        decoration: InputDecoration(
          hintText: 'Search in the location…',
          hintStyle: TextStyle(color: OneDarkColors.fgDim, fontSize: 14),
          prefixIcon:
              Icon(Icons.search_rounded, color: OneDarkColors.cyan, size: 22),
          suffixIcon: _searchQuery.isNotEmpty
              ? IconButton(
                  icon: Icon(Icons.close_rounded,
                      color: OneDarkColors.fgDim, size: 20),
                  onPressed: () {
                    _searchCtrl.clear();
                    setState(() => _searchQuery = '');
                  },
                )
              : null,
          filled: true,
          fillColor: OneDarkColors.dim.withValues(alpha: 0.55),
          isDense: true,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          enabledBorder: OutlineInputBorder(
            borderSide: BorderSide(color: OneDarkColors.border),
            borderRadius: BorderRadius.circular(24),
          ),
          focusedBorder: OutlineInputBorder(
            borderSide: BorderSide(color: OneDarkColors.cyan),
            borderRadius: BorderRadius.circular(24),
          ),
        ),
      ),
    );
  }

  Widget _buildListView(List<CloudFile> files) {
    return ListView.separated(
      controller: _listCtrl,
      padding: const EdgeInsets.only(bottom: 80, top: 4),
      itemCount: files.length,
      separatorBuilder: (_, _) => Divider(height: 1, color: OneDarkColors.border.withValues(alpha: 0.15)),
      itemBuilder: (context, index) {
        final file = files[index];
        final isSelected = _selectedIds.contains(file.id);

        return InkWell(
          onTap: () {
            if (_selectMode) {
              setState(() {
                if (isSelected) {
                  _selectedIds.remove(file.id);
                } else {
                  _selectedIds.add(file.id);
                }
              });
            } else if (file.isDirectory) {
              _navigateToFolder(file);
            } else {
              _openCloudFile(file);
            }
          },
          onLongPress: () {
            setState(() {
              _selectMode = true;
              if (isSelected) {
                _selectedIds.remove(file.id);
              } else {
                _selectedIds.add(file.id);
              }
            });
          },
          child: Container(
            color: isSelected ? OneDarkColors.select : Colors.transparent,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                if (_selectMode)
                  Container(
                    width: 20,
                    height: 20,
                    margin: const EdgeInsets.only(right: 10),
                    decoration: BoxDecoration(
                      color: isSelected ? OneDarkColors.cyan : OneDarkColors.dim,
                      shape: BoxShape.circle,
                    ),
                    child: Center(
                      child: Icon(
                        isSelected ? Icons.check : Icons.circle_outlined,
                        size: 14,
                        color: isSelected ? Colors.black : OneDarkColors.fgDim,
                      ),
                    ),
                  )
                else
                  const SizedBox(width: 2),
                // Drive-style colored type chip.
                Container(
                  width: 38,
                  height: 38,
                  margin: const EdgeInsets.only(right: 12),
                  decoration: BoxDecoration(
                    color: file.iconColor.withValues(alpha: 0.9),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(file.icon, size: 20, color: Colors.white),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        file.name,
                        style: TextStyle(
                          color: OneDarkColors.fg,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        file.isDirectory
                            ? 'Folder'
                            : '${_formatSize(file.size)} • ${_formatDate(file.modifiedTime)}',
                        style: TextStyle(
                          color: OneDarkColors.fgDim,
                          fontSize: 11.5,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  icon: Icon(Icons.more_vert_rounded,
                      color: OneDarkColors.fgDim, size: 20),
                  padding: EdgeInsets.zero,
                  tooltip: 'More options',
                  color: OneDarkColors.bgDark,
                  onSelected: (value) => _onFileMenuAction(value, file),
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'open',
                      child: Row(children: [
                        Icon(Icons.open_in_new_rounded,
                            size: 18, color: OneDarkColors.cyan),
                        const SizedBox(width: 10),
                        Text('Open',
                            style: TextStyle(
                                color: OneDarkColors.fg, fontSize: 13)),
                      ]),
                    ),
                    PopupMenuItem(
                      value: 'select',
                      child: Row(children: [
                        Icon(
                          isSelected
                              ? Icons.check_box_outline_blank
                              : Icons.check_box_outlined,
                          size: 18,
                          color: OneDarkColors.cyan,
                        ),
                        const SizedBox(width: 10),
                        Text(isSelected ? 'Deselect' : 'Select',
                            style: TextStyle(
                                color: OneDarkColors.fg, fontSize: 13)),
                      ]),
                    ),
                    PopupMenuItem(
                      value: 'details',
                      child: Row(children: [
                        Icon(Icons.info_outline_rounded,
                            size: 18, color: OneDarkColors.amber),
                        const SizedBox(width: 10),
                        Text('Details',
                            style: TextStyle(
                                color: OneDarkColors.fg, fontSize: 13)),
                      ]),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _onFileMenuAction(String action, CloudFile file) {
    switch (action) {
      case 'open':
        if (file.isDirectory) {
          _navigateToFolder(file);
        } else {
          _openCloudFile(file);
        }
      case 'select':
        setState(() {
          _selectMode = true;
          if (_selectedIds.contains(file.id)) {
            _selectedIds.remove(file.id);
          } else {
            _selectedIds.add(file.id);
          }
        });
      case 'details':
        _showFileDetails(file);
    }
  }

  Widget _buildGridView(List<CloudFile> files) {
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    return LayoutBuilder(
      builder: (context, constraints) {
        final effectiveWidth = constraints.maxWidth / textScale;
        final crossAxisCount = effectiveWidth < 300 ? 2 : effectiveWidth < 520 ? 3 : 5;
        return GridView.builder(
          controller: _listCtrl,
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 80),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: crossAxisCount,
            crossAxisSpacing: 10,
            mainAxisSpacing: 10,
            childAspectRatio: 0.85 / textScale,
          ),
          itemCount: files.length,
      itemBuilder: (context, index) {
        final file = files[index];
        final isSelected = _selectedIds.contains(file.id);

        return InkWell(
          onTap: () {
            if (_selectMode) {
              setState(() {
                if (isSelected) {
                  _selectedIds.remove(file.id);
                } else {
                  _selectedIds.add(file.id);
                }
              });
            } else if (file.isDirectory) {
              _navigateToFolder(file);
            } else {
              _openCloudFile(file);
            }
          },
          onLongPress: () {
            setState(() {
              _selectMode = true;
              if (isSelected) {
                _selectedIds.remove(file.id);
              } else {
                _selectedIds.add(file.id);
              }
            });
          },
          borderRadius: BorderRadius.circular(8),
          child: Container(
            decoration: BoxDecoration(
              color: isSelected ? OneDarkColors.select : Colors.transparent,
              borderRadius: BorderRadius.circular(4),
              border: isSelected
                  ? Border.all(color: OneDarkColors.cyan, width: 1.5)
                  : null,
            ),
            padding: const EdgeInsets.all(8),
            child: Stack(
              children: [
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Icon(file.icon, size: 36, color: file.iconColor),
                    const SizedBox(height: 8),
                    Text(
                      file.name,
                      style: TextStyle(
                        color: OneDarkColors.fg,
                        fontSize: 12,
                      ),
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      file.isDirectory ? 'Folder' : _formatSize(file.size),
                      style: TextStyle(color: OneDarkColors.fgDim, fontSize: 10),
                    ),
                  ],
                ),
                if (_selectMode)
                  Positioned(
                    top: 2,
                    right: 2,
                    child: Container(
                      width: 18,
                      height: 18,
                      decoration: BoxDecoration(
                        color: isSelected ? OneDarkColors.cyan : OneDarkColors.dim,
                        shape: BoxShape.circle,
                      ),
                      child: Center(
                        child: Icon(
                          isSelected ? Icons.check : Icons.circle_outlined,
                          size: 12,
                          color: isSelected ? Colors.black : OneDarkColors.fgDim,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
      },
    );
  }

  Widget _buildContent() {
    if (!_isConnected) {
      return _buildConnectView();
    }

    if (_loading) {
      return Center(child: CircularProgressIndicator(color: OneDarkColors.cyan));
    }

    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.cloud_off, size: 48, color: OneDarkColors.red),
              const SizedBox(height: 12),
              Text(
                'Connection issue: $_error',
                style: TextStyle(color: OneDarkColors.fgDim, fontSize: 13),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: _listFiles,
                icon: const Icon(Icons.refresh, size: 16),
                label: const Text('Retry'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: OneDarkColors.cyan,
                  foregroundColor: OneDarkColors.bgDark,
                ),
              ),
            ],
          ),
        ),
      );
    }

    final files = _visibleFiles;

    if (files.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_queue, size: 48, color: OneDarkColors.fgDim),
            const SizedBox(height: 12),
            Text('Folder is empty', style: TextStyle(color: OneDarkColors.fgDim, fontSize: 14)),
            const SizedBox(height: 6),
            Text(
              'Upload files or create folders using the ⋮ menu above',
              style: TextStyle(color: OneDarkColors.fgDim.withValues(alpha: 0.7), fontSize: 12),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _listFiles,
      color: OneDarkColors.cyan,
      child: _viewMode == CloudViewMode.list ? _buildListView(files) : _buildGridView(files),
    );
  }

  Widget _buildConnectView() {
    return FutureBuilder<bool>(
      future: PointsService.instance.isCloudUnlocked(_currentProviderKey),
      builder: (context, snapshot) {
        final isUnlocked = snapshot.data ?? false;
        final providerName = _currentProviderName;
        final providerIcon = _currentProvider == CloudProvider.googleDrive
            ? Icons.cloud
            : _currentProvider == CloudProvider.dropbox
                ? Icons.storage
                : Icons.cloud_sync;

        return Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Container(
              constraints: const BoxConstraints(maxWidth: 380),
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: OneDarkColors.bgDark,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: OneDarkColors.border.withValues(alpha: 0.35),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(
                      color: OneDarkColors.cyan.withValues(alpha: 0.12),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(providerIcon, size: 36, color: OneDarkColors.cyan),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    providerName,
                    style: TextStyle(
                      color: OneDarkColors.fg,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Connect your account to browse, download, and manage cloud files directly inside SwordForge.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: OneDarkColors.fgDim, fontSize: 13, height: 1.4),
                  ),
                  const SizedBox(height: 16),
                  if (isUnlocked)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: OneDarkColors.green.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.check_circle, size: 14, color: OneDarkColors.green),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              'Previously Unlocked (Free Reconnect)',
                              style: TextStyle(color: OneDarkColors.green, fontSize: 11, fontWeight: FontWeight.w600),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: OneDarkColors.amber.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.stars, size: 14, color: OneDarkColors.amber),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              'One-time Unlock: 40 points',
                              style: TextStyle(color: OneDarkColors.amber, fontSize: 11, fontWeight: FontWeight.w600),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 20),
                  SizedBox(
                    width: double.infinity,
                    height: 44,
                    child: ElevatedButton.icon(
                      onPressed: _currentProvider == CloudProvider.googleDrive
                          ? _connectGoogleDrive
                          : _currentProvider == CloudProvider.dropbox
                              ? _connectDropbox
                              : _connectOpenDrive,
                      icon: Icon(providerIcon, size: 18),
                      label: Text(
                        isUnlocked ? 'Connect $providerName' : 'Unlock & Connect (40 pts)',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: OneDarkColors.cyan,
                        foregroundColor: OneDarkColors.bgDark,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    _currentProvider == CloudProvider.googleDrive
                        ? 'Uses official Google Play Services authentication with auto-refresh.'
                        : _currentProvider == CloudProvider.dropbox
                            ? 'Uses official Dropbox OAuth authorization.'
                            : 'Uses OpenDrive secure token access.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: OneDarkColors.fgDim, fontSize: 11),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildSelectionBottomBar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: OneDarkColors.bgDark,
        border: Border(top: BorderSide(color: OneDarkColors.border.withValues(alpha: 0.3))),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            Text(
              '${_selectedIds.length} selected',
              style: TextStyle(color: OneDarkColors.fg, fontWeight: FontWeight.w600, fontSize: 13),
            ),
            const Spacer(),
            TextButton.icon(
              icon: Icon(Icons.select_all, size: 16, color: OneDarkColors.cyan),
              label: Text(
                _selectedIds.length == _files.length ? 'Deselect All' : 'Select All',
                style: TextStyle(color: OneDarkColors.cyan, fontSize: 12),
              ),
              onPressed: () {
                setState(() {
                  if (_selectedIds.length == _files.length) {
                    _selectedIds.clear();
                  } else {
                    _selectedIds.addAll(_files.map((f) => f.id));
                  }
                });
              },
            ),
            IconButton(
              icon: Icon(Icons.delete_outline, color: OneDarkColors.red, size: 20),
              onPressed: _deleteSelected,
              tooltip: 'Delete Selected',
            ),
            IconButton(
              icon: Icon(Icons.download, color: OneDarkColors.cyan, size: 20),
              onPressed: _downloadSelected,
              tooltip: 'Download Selected',
            ),
          ],
        ),
      ),
    );
  }

  /// Drive-style scroll behaviour: while the list scrolls down the header
  /// rows shift upward and shrink; scrolling back up restores them.
  Widget _buildHeaderBlock() {
    return ListenableBuilder(
      listenable: _listCtrl,
      builder: (context, _) {
        double t = 0;
        if (_listCtrl.hasClients && _listCtrl.offset > 0) {
          t = (_listCtrl.offset / 140).clamp(0.0, 1.0);
        }
        final scale = 1.0 - 0.20 * t;
        return Transform(
          transform: Matrix4.identity()
            ..translate(0.0, -8.0 * t)
            ..scale(scale, scale),
          alignment: Alignment.topCenter,
          child: Opacity(
            opacity: 1.0 - 0.25 * t,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildLocationBar(),
                _buildSearchBar(),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Drive-style location line: "Google Drive ~" (+" folder" when deep) with
  /// a dropdown at the right listing the path hierarchy to jump up, and the
  /// view toggle. Replaces the old account card + breadcrumbs.
  Widget _buildLocationBar() {
    final folderName = _currentPath == '/'
        ? ''
        : _currentPath.split('/').where((s) => s.isNotEmpty).last;
    final title = folderName.isEmpty
        ? '$_currentProviderName ~'
        : '$_currentProviderName ~ $folderName';

    // Ancestor paths: root first, then each folder down to the current one.
    final parts = _currentPath.split('/').where((s) => s.isNotEmpty).toList();
    final ancestors = <String, String>{'/': 'Root'};
    String accumulated = '/';
    for (final part in parts) {
      accumulated += '$part/';
      ancestors[accumulated] = part;
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: OneDarkColors.fg,
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          PopupMenuButton<String>(
            tooltip: 'Location',
            icon: Icon(Icons.expand_more_rounded, color: OneDarkColors.fgDim),
            color: OneDarkColors.bgDark,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: OneDarkColors.border),
            ),
            onSelected: (value) {
              if (value.startsWith('provider:')) {
                final id = value.substring('provider:'.length);
                final provider = CloudProvider.values.firstWhere(
                  (p) => p.name == id,
                );
                if (provider != _currentProvider) {
                  setState(() {
                    _currentProvider = provider;
                    _files = [];
                    _currentPath = '/';
                    _selectedIds.clear();
                    _selectMode = false;
                  });
                  if (_isConnected) _listFiles();
                }
                return;
              }
              _navigateToPath(value);
            },
            itemBuilder: (context) => [
              const PopupMenuItem(
                enabled: false,
                height: 32,
                child: Text(
                  'SWITCH PROVIDER',
                  style: TextStyle(
                    color: Color(0xFF9AA4B1),
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                  ),
                ),
              ),
              for (final provider in CloudProvider.values)
                PopupMenuItem(
                  value: 'provider:${provider.name}',
                  height: 42,
                  child: Row(
                    children: [
                      Icon(
                        _providerIcon(provider),
                        size: 18,
                        color: provider == _currentProvider
                            ? OneDarkColors.cyan
                            : OneDarkColors.fgDim,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _providerName(provider),
                          style: TextStyle(
                            color: provider == _currentProvider
                                ? OneDarkColors.cyan
                                : OneDarkColors.fg,
                            fontSize: 13.5,
                            fontWeight: provider == _currentProvider
                                ? FontWeight.w600
                                : FontWeight.normal,
                          ),
                        ),
                      ),
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: _providerConnected(provider)
                              ? OneDarkColors.green
                              : Colors.transparent,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ],
                  ),
                ),
              const PopupMenuDivider(),
              for (final entry in ancestors.entries)
                PopupMenuItem(
                  value: entry.key,
                  height: 42,
                  child: Row(
                    children: [
                      Icon(
                        entry.value == 'Root'
                            ? Icons.home_rounded
                            : Icons.folder_rounded,
                        size: 18,
                        color: entry.key == _currentPath
                            ? OneDarkColors.cyan
                            : OneDarkColors.fgDim,
                      ),
                      const SizedBox(width: 10),
                      Text(
                        entry.value,
                        style: TextStyle(
                          color: entry.key == _currentPath
                              ? OneDarkColors.cyan
                              : OneDarkColors.fg,
                          fontSize: 13.5,
                          fontWeight: entry.key == _currentPath
                              ? FontWeight.w600
                              : FontWeight.normal,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  /// Column layout of the browser body — Drive-style stack: location bar,
  /// search bar, file list.
  List<Widget> _buildBodyColumns() {
    return [
      if (_isConnected) ..._buildConnectedBody(),
      if (!_isConnected) Expanded(child: _buildContent()),
      if (_selectMode && _selectedIds.isNotEmpty) _buildSelectionBottomBar(),
    ];
  }

  List<Widget> _buildConnectedBody() {
    return [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeaderBlock(),
            Expanded(child: _buildContent()),
          ],
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final canPop = Navigator.of(context).canPop();

    return PremiumGate(
      featureName: 'Cloud Storage',
      child: Scaffold(
      backgroundColor: OneDarkColors.bg,
      appBar: widget.embedded ? null : AppBar(
        backgroundColor: OneDarkColors.bgDark,
        elevation: 0,
        leading: canPop
            ? IconButton(
                icon: Icon(Icons.arrow_back, color: OneDarkColors.fg),
                onPressed: () => Navigator.of(context).pop(),
              )
            : IconButton(
                icon: Icon(Icons.menu, color: OneDarkColors.fg),
                onPressed: () => Scaffold.of(context).openDrawer(),
              ),
        title: Row(
          children: [
            Icon(
              _providerIcon(_currentProvider),
              color: OneDarkColors.cyan,
              size: 22,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _currentProviderName,
                    style: TextStyle(
                      color: OneDarkColors.fg,
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (_isConnected)
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: OneDarkColors.green,
                              shape: BoxShape.circle,
                              boxShadow: [
                                BoxShadow(
                                  color: OneDarkColors.green
                                      .withValues(alpha: 0.6),
                                  blurRadius: 4,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              'Connected • $_currentAccountLabel',
                              style: TextStyle(
                                color: OneDarkColors.green,
                                fontSize: 11,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          if (_isConnected)
            IconButton(
              icon: Icon(Icons.refresh, color: OneDarkColors.cyan),
              onPressed: _loading ? null : _listFiles,
              tooltip: 'Refresh',
            ),
          if (_isConnected)
            PopupMenuButton<String>(
              icon: Icon(Icons.more_vert, color: OneDarkColors.fg),
              tooltip: 'More options',
              color: OneDarkColors.bgDark,
              onSelected: (value) {
                switch (value) {
                  case 'switch':
                    _showProviderSwitchSheet();
                  case 'disconnect':
                    _disconnectCurrent();
                  case 'new_folder':
                    _createFolder();
                  case 'upload':
                    _uploadFile();
                  case 'select':
                    setState(() {
                      _selectMode = !_selectMode;
                      if (!_selectMode) _selectedIds.clear();
                    });
                  case 'sort':
                    _showSortSheet();
                  case 'view':
                    setState(() {
                      _viewMode = _viewMode == CloudViewMode.list
                          ? CloudViewMode.grid
                          : CloudViewMode.list;
                    });
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'new_folder',
                  child: Row(children: [
                    Icon(Icons.create_new_folder_outlined,
                        size: 18, color: OneDarkColors.cyan),
                    const SizedBox(width: 10),
                    Text('New Folder',
                        style: TextStyle(
                            color: OneDarkColors.fg, fontSize: 13)),
                  ]),
                ),
                PopupMenuItem(
                  value: 'upload',
                  enabled: !_uploading,
                  child: Row(children: [
                    Icon(_uploading ? Icons.hourglass_top : Icons.cloud_upload_outlined,
                        size: 18, color: OneDarkColors.green),
                    const SizedBox(width: 10),
                    Text(_uploading ? 'Uploading…' : 'Upload',
                        style: TextStyle(
                            color: _uploading
                                ? OneDarkColors.fgDim
                                : OneDarkColors.fg,
                            fontSize: 13)),
                  ]),
                ),
                PopupMenuItem(
                  value: 'select',
                  child: Row(children: [
                    Icon(_selectMode ? Icons.check_box : Icons.check_box_outlined,
                        size: 18, color: OneDarkColors.cyan),
                    const SizedBox(width: 10),
                    Text(_selectMode ? 'Done Selecting' : 'Select',
                        style: TextStyle(
                            color: OneDarkColors.fg, fontSize: 13)),
                  ]),
                ),
                PopupMenuItem(
                  value: 'sort',
                  child: Row(children: [
                    Icon(Icons.sort_rounded, size: 18, color: OneDarkColors.amber),
                    const SizedBox(width: 10),
                    Text('Sort',
                        style: TextStyle(
                            color: OneDarkColors.fg, fontSize: 13)),
                  ]),
                ),
                PopupMenuItem(
                  value: 'view',
                  child: Row(children: [
                    Icon(
                        _viewMode == CloudViewMode.list
                            ? Icons.grid_view_rounded
                            : Icons.view_list_rounded,
                        size: 18,
                        color: OneDarkColors.purple),
                    const SizedBox(width: 10),
                    Text(_viewMode == CloudViewMode.list ? 'Grid view' : 'List view',
                        style: TextStyle(
                            color: OneDarkColors.fg, fontSize: 13)),
                  ]),
                ),
                const PopupMenuDivider(),
                PopupMenuItem(
                  value: 'switch',
                  child: Row(children: [
                    Icon(Icons.swap_horiz, size: 18, color: OneDarkColors.cyan),
                    const SizedBox(width: 10),
                    Text('Switch provider',
                        style: TextStyle(
                            color: OneDarkColors.fg, fontSize: 13)),
                  ]),
                ),
                PopupMenuItem(
                  value: 'disconnect',
                  child: Row(children: [
                    Icon(Icons.power_settings_new,
                        size: 18, color: OneDarkColors.red),
                    const SizedBox(width: 10),
                    Text('Disconnect',
                        style: TextStyle(
                            color: OneDarkColors.red, fontSize: 13)),
                  ]),
                ),
              ],
            ),
        ],
      ),
      body: _uploading
          ? Container(
              color: Colors.black54,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: OneDarkColors.bgDark,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(color: OneDarkColors.cyan),
                      const SizedBox(height: 16),
                      Text(
                        'Processing cloud file…',
                        style: TextStyle(color: OneDarkColors.fg, fontSize: 13),
                      ),
                    ],
                  ),
                ),
              ),
            )
          : Column(
              children: _buildBodyColumns(),
            ),
    ));
  }
}
