import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:path/path.dart' as p;

import '../services/media_indexer_service.dart';
import '../services/content_parser_service.dart';
import '../services/share_service.dart';
import '../theme/app_colors.dart';
import '../utils/audio_playlist_helper.dart';
import '../utils/file_utils.dart' show FileItem, FileUtils;
import '../utils/global_file_opener.dart';
import '../widgets/file_browser/dialogs/folder_picker_dialog.dart';
import '../widgets/file_type_preview_avatar.dart';
import 'lan_screen.dart';
import 'music_player_screen.dart';

class CategoryViewScreen extends StatefulWidget {
  final CategoryType categoryType;
  final String? title;
  final Set<String>? extensionFilter;

  const CategoryViewScreen({
    super.key,
    required this.categoryType,
    this.title,
    this.extensionFilter,
  });

  @override
  _CategoryViewScreenState createState() => _CategoryViewScreenState();
}

class _CategoryViewScreenState extends State<CategoryViewScreen> {
  late Future<List<File>> _filesFuture;

  @override
  void initState() {
    super.initState();
    _filesFuture = _loadFiles();
  }

  Future<List<File>> _loadFiles() async {
    final files =
        await MediaIndexerService().getCategorizedFiles(widget.categoryType);
    final filter = widget.extensionFilter;
    if (filter == null || filter.isEmpty) return files;
    return files
        .where((f) => filter.contains(p.extension(f.path).toLowerCase().replaceFirst('.', '')))
        .toList();
  }

  String _getCategoryTitle(CategoryType type) {
    switch (type) {
      case CategoryType.photos:
        return 'Photos';
      case CategoryType.videos:
        return 'Videos';
      case CategoryType.audio:
        return 'Audio';
      case CategoryType.documents:
        return 'Documents';
    }
  }

  IconData _getCategoryIcon(CategoryType type) {
    switch (type) {
      case CategoryType.photos:
        return Icons.photo;
      case CategoryType.videos:
        return Icons.videocam;
      case CategoryType.audio:
        return Icons.audiotrack;
      case CategoryType.documents:
        return Icons.description;
    }
  }
  
  String _formatBytes(int bytes, int decimals) {
    if (bytes <= 0) return '0 B';
    const suffixes = ['B', 'KB', 'MB', 'GB', 'TB', 'PB', 'EB', 'ZB', 'YB'];
    if (bytes < 1024) return '$bytes B';
    double value = bytes / 1024;
    int index = 1;
    while(value >= 1024 && index < suffixes.length - 1) {
      value /= 1024;
      index++;
    }
    return '${value.toStringAsFixed(decimals)} ${suffixes[index]}';
  }
  
  String _formatDate(DateTime date) {
    return "${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}";
  }

  void _openFile(File file) async {
    if (widget.categoryType == CategoryType.audio) {
      // Play through the same audio list this screen displays instead of
      // handing off to an external app — keeps playback continuous.
      final audioPaths = (await _filesFuture).map((f) => f.path).toList();
      if (!mounted) return;
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => MusicPlayerScreen(
            filePath: file.path,
            playlist: audioPaths,
            initialIndex: AudioPlaylistHelper.indexOf(audioPaths, file.path),
          ),
        ),
      );
      return;
    }
    GlobalFileOpener.open(context, file.path);
  }

  void _refresh() {
    setState(() {
      _filesFuture = _loadFiles();
    });
  }

  FileItem _fileItemOf(File file) {
    final stat = file.statSync();
    return FileItem(
      entity: file,
      name: p.basename(file.path),
      path: file.path,
      isDirectory: false,
      size: stat.size,
      lastModified: stat.modified,
    );
  }

  /// Long-press / 3-dots manage sheet for a category file.
  Future<void> _showManageSheet(File file) async {
    final item = _fileItemOf(file);
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: context.appBgDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheetCtx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 10, left: 20, right: 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          item.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: context.appFg,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    item.formattedSize,
                    style: TextStyle(color: context.appFgDim, fontSize: 12),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            _ManageAction(
              icon: Icons.open_in_new_rounded,
              label: 'Open',
              onTap: () {
                Navigator.pop(sheetCtx);
                _openFile(file);
              },
            ),
            _ManageAction(
              icon: Icons.lan_outlined,
              label: 'LAN Share',
              onTap: () {
                Navigator.pop(sheetCtx);
                _shareViaLan(file.path);
              },
            ),
            _ManageAction(
              icon: Icons.share_rounded,
              label: 'System Share',
              onTap: () {
                Navigator.pop(sheetCtx);
                ShareService.share([file.path]);
              },
            ),
            _ManageAction(
              icon: Icons.drive_file_move_rounded,
              label: 'Move to…',
              onTap: () {
                Navigator.pop(sheetCtx);
                _moveItem(context, item);
              },
            ),
            _ManageAction(
              icon: Icons.drive_file_rename_outline_rounded,
              label: 'Rename',
              onTap: () {
                Navigator.pop(sheetCtx);
                _renameItem(context, item);
              },
            ),
            _ManageAction(
              icon: Icons.copy_rounded,
              label: 'Copy path',
              onTap: () {
                Navigator.pop(sheetCtx);
                Clipboard.setData(ClipboardData(text: file.path));
              },
            ),
            _ManageAction(
              icon: Icons.delete_outline_rounded,
              label: 'Delete',
              danger: true,
              onTap: () {
                Navigator.pop(sheetCtx);
                _deleteItem(context, item);
              },
            ),
            const SizedBox(height: 10),
          ],
        ),
      ),
    );
  }

  void _shareViaLan(String path) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => DraggableScrollableSheet(
        initialChildSize: 0.9,
        minChildSize: 0.5,
        maxChildSize: 0.95,
        builder: (_, scrollController) => Container(
          decoration: BoxDecoration(
            color: context.appBgDark,
            borderRadius:
                const BorderRadius.vertical(top: Radius.circular(16)),
          ),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  'LAN Share',
                  style: TextStyle(
                    color: context.appCyan,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              Expanded(
                child: MediaQuery.removePadding(
                  context: context,
                  removeBottom: true,
                  child: LANSharingScreen(
                    initialShareRoot: path,
                    server: null,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _moveItem(BuildContext context, FileItem item) async {
    String current = p.dirname(item.path);
    final String? destDir = await showDialog<String>(
      context: context,
      builder: (_) =>
          FolderPickerDialog(startPath: current, excludePath: item.path),
    );
    if (destDir == null || destDir.isEmpty) return;
    final dest = Directory(destDir);
    if (!dest.existsSync()) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Destination not found'),
            backgroundColor: context.appRed,
          ),
        );
      }
      return;
    }
    try {
      final destPath = p.join(destDir, p.basename(item.path));
      await File(item.path).rename(destPath);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Moved to $destDir'),
            backgroundColor: context.appGreen,
          ),
        );
      }
      _refresh();
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Move failed: $e'),
            backgroundColor: context.appRed,
          ),
        );
      }
    }
  }

  Future<void> _renameItem(BuildContext context, FileItem item) async {
    final controller = TextEditingController(text: item.name);
    final newText = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: context.appBgDark,
        title: Text('Rename', style: TextStyle(color: context.appFg)),
        content: TextField(
          controller: controller,
          autofocus: true,
          style: TextStyle(color: context.appFg),
          decoration: const InputDecoration(hintText: 'New name'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () =>
                Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Rename'),
          ),
        ],
      ),
    );
    if (newText == null || newText.isEmpty || newText == item.name) return;
    try {
      final newPath =
          '${p.dirname(item.path)}/$newText${p.extension(item.path)}';
      await File(item.path).rename(newPath);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Renamed to ${p.basename(newPath)}'),
            backgroundColor: context.appGreen,
          ),
        );
      }
      _refresh();
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Rename failed: $e'),
            backgroundColor: context.appRed,
          ),
        );
      }
    }
  }

  Future<void> _deleteItem(BuildContext context, FileItem item) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: context.appBgDark,
        title: Text('Delete file?', style: TextStyle(color: context.appFg)),
        content: Text(
          item.name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: context.appFgDim),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: context.appRed),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Move to trash'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await FileUtils.moveToTrash(item.path);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Moved to trash'),
            backgroundColor: context.appGreen,
          ),
        );
      }
      _refresh();
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Delete failed: $e'),
            backgroundColor: context.appRed,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.title ?? _getCategoryTitle(widget.categoryType);
    final isMedia = widget.categoryType == CategoryType.photos || widget.categoryType == CategoryType.videos;

    return Scaffold(
      backgroundColor: context.appBgDark,
      appBar: AppBar(
        title: Text(title, style: TextStyle(color: context.appFg)),
        backgroundColor: context.appBgDark,
        elevation: 0,
        iconTheme: IconThemeData(color: context.appFg),
      ),
      body: FutureBuilder<List<File>>(
        future: _filesFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return Center(child: CircularProgressIndicator(color: context.appCyan));
          } else if (snapshot.hasError) {
            return Center(
              child: Text(
                'Error loading files',
                style: TextStyle(color: context.appFg),
              ),
            );
          } else if (!snapshot.hasData || snapshot.data!.isEmpty) {
            return Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(_getCategoryIcon(widget.categoryType), size: 64, color: context.appFg.withValues(alpha: 0.5)),
                  const SizedBox(height: 16),
                  Text(
                    'No $title found',
                    style: TextStyle(color: context.appFg.withValues(alpha: 0.7), fontSize: 18),
                  ),
                ],
              ),
            );
          }

          final files = snapshot.data!;

          if (isMedia) {
            return _buildGridView(files);
          } else {
            return _buildListView(files);
          }
        },
      ),
    );
  }

  Widget _buildGridView(List<File> files) {
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    return LayoutBuilder(
      builder: (context, constraints) {
        final effectiveWidth = constraints.maxWidth / textScale;
        final crossAxisCount = effectiveWidth < 300 ? 2 : effectiveWidth < 520 ? 3 : 5;
        return GridView.builder(
          padding: const EdgeInsets.all(8),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: crossAxisCount,
            childAspectRatio: 1.0 / textScale,
            crossAxisSpacing: 8,
            mainAxisSpacing: 8,
          ),
      itemCount: files.length,
      itemBuilder: (context, index) {
        final file = files[index];
        return GestureDetector(
          onTap: () => _openFile(file),
          onLongPress: () => _showManageSheet(file),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: widget.categoryType == CategoryType.photos
                ? Image.file(
                    file,
                    fit: BoxFit.cover,
                    cacheWidth: 300,
                    errorBuilder: (context, error, stackTrace) => Container(
                      color: context.appBgDark,
                      child: Icon(Icons.broken_image, color: context.appFg.withValues(alpha: 0.5)),
                    ),
                  )
                : FutureBuilder<Uint8List?>(
                    future: ContentParserService.instance.generateVideoThumbnail(file),
                    builder: (context, snapshot) {
                      Widget background;
                      if (snapshot.connectionState == ConnectionState.waiting) {
                        background = Container(
                          color: context.appBgDark,
                          child: const Center(child: CircularProgressIndicator()),
                        );
                      } else if (snapshot.hasData && snapshot.data != null) {
                        background = Image.memory(
                          snapshot.data!,
                          fit: BoxFit.cover,
                          width: double.infinity,
                          height: double.infinity,
                        );
                      } else {
                        background = Container(
                          color: context.appBgDark,
                          child: Icon(Icons.videocam, size: 48, color: context.appFg.withValues(alpha: 0.2)),
                        );
                      }

                      return Stack(
                        fit: StackFit.expand,
                        alignment: Alignment.center,
                        children: [
                          background,
                          Align(
                            alignment: Alignment.bottomCenter,
                            child: Container(
                              margin: const EdgeInsets.only(bottom: 8),
                              padding: const EdgeInsets.all(5),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.55),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.55),
                                  width: 1,
                                ),
                              ),
                              child: const Icon(
                                Icons.play_arrow_rounded,
                                color: Colors.white,
                                size: 16,
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
          ),
        );
      },
    );
      },
    );
  }

  Widget _buildListView(List<File> files) {
    return ListView.builder(
      itemCount: files.length,
      itemBuilder: (context, index) {
        final file = files[index];
        final filename = file.path.split('/').last;
        int size = 0;
        DateTime? modified;
        
        try {
          size = file.lengthSync();
          modified = file.lastModifiedSync();
        } catch (e) {
          // Ignore
        }

        final String sizeStr = _formatBytes(size, 1);
        final String dateStr = modified != null ? _formatDate(modified) : 'Unknown date';

        if (widget.categoryType == CategoryType.audio) {
          return FutureBuilder<AudioMetadataModel?>(
            future: ContentParserService.instance.parseAudio(file),
            builder: (context, snapshot) {
              String displayTitle = filename;
              String displaySubtitle = '$sizeStr • $dateStr';

              if (snapshot.hasData && snapshot.data != null) {
                final audioData = snapshot.data!;
                if (audioData.title != null && audioData.title!.isNotEmpty) {
                  displayTitle = audioData.title!;
                }
                final artist = audioData.artist ?? 'Unknown Artist';
                final album = audioData.album ?? 'Unknown Album';
                displaySubtitle = '$artist • $album';
              }

              return ListTile(
                leading: FileTypePreviewAvatar(
                  path: file.path,
                  name: filename,
                  size: 44,
                ),
                title: Text(
                  displayTitle,
                  style: TextStyle(color: context.appFg),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  displaySubtitle,
                  style: TextStyle(color: context.appFg.withValues(alpha: 0.6)),
                ),
                onTap: () => _openFile(file),
                onLongPress: () => _showManageSheet(file),
                trailing: IconButton(
                  icon: Icon(Icons.more_vert_rounded,
                      color: context.appFgDim, size: 20),
                  onPressed: () => _showManageSheet(file),
                ),
              );
            },
          );
        } else if (widget.categoryType == CategoryType.documents && filename.toLowerCase().endsWith('.pdf')) {
          return FutureBuilder<PdfMetadataModel?>(
            future: ContentParserService.instance.parsePdf(file),
            builder: (context, snapshot) {
              String displayTitle = filename;
              String displaySubtitle = '$sizeStr • $dateStr';

              if (snapshot.hasData && snapshot.data != null) {
                final pdfData = snapshot.data!;
                if (pdfData.title != null && pdfData.title!.isNotEmpty) {
                  displayTitle = pdfData.title!;
                }
                displaySubtitle = '$sizeStr • ${pdfData.pageCount} pages';
              }

              return ListTile(
                leading: FileTypePreviewAvatar(
                  path: file.path,
                  name: filename,
                  size: 44,
                ),
                title: Text(
                  displayTitle,
                  style: TextStyle(color: context.appFg),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  displaySubtitle,
                  style: TextStyle(color: context.appFg.withValues(alpha: 0.6)),
                ),
                onTap: () => _openFile(file),
                onLongPress: () => _showManageSheet(file),
                trailing: IconButton(
                  icon: Icon(Icons.more_vert_rounded,
                      color: context.appFgDim, size: 20),
                  onPressed: () => _showManageSheet(file),
                ),
              );
            },
          );
        } else {
          return ListTile(
            leading: FileTypePreviewAvatar(
              path: file.path,
              name: filename,
              size: 44,
            ),
            title: Text(
              filename,
              style: TextStyle(color: context.appFg),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              '$sizeStr • $dateStr',
              style: TextStyle(color: context.appFg.withValues(alpha: 0.6)),
            ),
            onTap: () => _openFile(file),
            onLongPress: () => _showManageSheet(file),
            trailing: IconButton(
              icon: Icon(Icons.more_vert_rounded,
                  color: context.appFgDim, size: 20),
              onPressed: () => _showManageSheet(file),
            ),
          );
        }
      },
    );
  }
}

class _ManageAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool danger;

  const _ManageAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.danger = false,
  });

  @override
  Widget build(BuildContext context) {
    final color = danger ? context.appRed : context.appFg;
    return ListTile(
      leading: Icon(icon, color: color, size: 22),
      title: Text(
        label,
        style: TextStyle(color: color, fontSize: 14.5),
      ),
      onTap: onTap,
      dense: true,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
      ),
    );
  }
}
