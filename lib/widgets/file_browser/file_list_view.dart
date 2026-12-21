import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../../theme/theme.dart';
import '../../utils/file_utils.dart' show FileItem;
import 'file_browser_types.dart';
import 'file_browser_controller.dart';
import 'file_operations_service.dart';
import 'drive_type_chip.dart';

class FileListView extends StatelessWidget {
  final FileBrowserController controller;
  final FileOperationsService operations;
  final void Function(FileItem item, Offset position)? onShowContextMenu;

  const FileListView({
    super.key,
    required this.controller,
    required this.operations,
    this.onShowContextMenu,
  });

  static String formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
    }
    return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(1)} GB';
  }

  @override
  Widget build(BuildContext context) {
    final items = controller.filteredItems;
    return ListView.separated(
      padding: const EdgeInsets.only(top: 4),
      itemCount: items.length,
      separatorBuilder: (_, index) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final item = items[index];

        if (controller.renamingIndex == index) {
          return _buildRenameRow(context, item, index);
        }

        final isSelected = controller.selectedPaths.contains(item.path);
        final isMarked = controller.markedPaths.contains(item.path);

        // 3-dot menu anchored to the row so its context menu opens nearby.
        Widget rowMenu() => Builder(builder: (btnCtx) {
              return PopupMenuButton<String>(
                icon: Icon(
                  Icons.more_vert_rounded,
                  color: OneDarkColors.fgDim,
                  size: 20,
                ),
                padding: EdgeInsets.zero,
                tooltip: 'More options',
                color: OneDarkColors.bgDark,
                onSelected: (_) {
                  final box = btnCtx.findRenderObject() as RenderBox?;
                  final pos = box?.localToGlobal(Offset.zero) ?? Offset.zero;
                  onShowContextMenu?.call(item, pos);
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'details',
                    child: Row(children: [
                      Icon(Icons.info_outline_rounded,
                          size: 18, color: OneDarkColors.cyan),
                      const SizedBox(width: 10),
                      Text('More options',
                          style: TextStyle(
                              color: OneDarkColors.fg, fontSize: 13)),
                    ]),
                  ),
                ],
              );
            });

        return Semantics(
          label: item.name,
          button: true,
          onTapHint: 'Open file or folder',
          onLongPressHint: 'Show options',
          child: GestureDetector(
          onLongPressStart: (details) {
            if (controller.markMode) {
              controller.toggleMarkItem(item.path);
            } else {
              onShowContextMenu?.call(item, details.globalPosition);
            }
          },
          onSecondaryTapDown: (details) =>
              onShowContextMenu?.call(item, details.globalPosition),
          onTap: () => controller.handleItemTap(
            item,
            isSelected,
            onOpenItem: (it) => operations.openItem(context, it),
            onShowFile: (it) => operations.showFile(context, it),
          ),
          child: Container(
            color: isSelected ? OneDarkColors.select : Colors.transparent,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                if (controller.selectionMode == SelectionMode.multi)
                  InkWell(
                    onTap: () => controller.toggleSelection(item.path),
                    child: Container(
                      width: 20,
                      height: 20,
                      margin: const EdgeInsets.only(right: 10),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? OneDarkColors.cyan
                            : OneDarkColors.dim,
                        shape: BoxShape.circle,
                      ),
                      child: Center(
                        child: Icon(
                          isSelected ? Icons.check : Icons.circle_outlined,
                          size: 14,
                          color: isSelected
                              ? Colors.black
                              : OneDarkColors.fgDim,
                        ),
                      ),
                    ),
                  )
                else if (isMarked)
                  Icon(
                    Icons.check_circle,
                    size: 16,
                    color: OneDarkColors.amber,
                  )
                else
                  const SizedBox(width: 16),
                // Drive-style colored type chip (same look as cloud rows).
                DriveTypeChip(item: item),
                const SizedBox(width: 12),
                Expanded(
                  flex: 4,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.name,
                        style: TextStyle(
                          color: isMarked
                              ? OneDarkColors.amber
                              : OneDarkColors.fg,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      item.isDirectory
                          ? FutureBuilder<int>(
                              future: controller.computeFolderSize(item),
                              builder: (ctx, snap) {
                                final String sizePart;
                                if (snap.connectionState ==
                                    ConnectionState.waiting) {
                                  sizePart = 'Calculating…';
                                } else if (snap.hasData && snap.data! >= 0) {
                                  sizePart = formatBytes(snap.data!);
                                } else {
                                  sizePart = '';
                                }
                                return Text(
                                  sizePart.isEmpty
                                      ? 'Folder'
                                      : 'Folder • $sizePart',
                                  style: TextStyle(
                                    color: OneDarkColors.fgDim,
                                    fontSize: 11.5,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                );
                              },
                            )
                          : Text(
                              '${item.formattedSize} • ${item.formattedDate}',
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
                rowMenu(),
              ],
            ),
          ),
        ));
      },
    );
  }

  Widget _buildRenameRow(BuildContext context, FileItem item, int index) {
    final isMobile = MediaQuery.of(context).size.width < 600;
    final isSelected = controller.selectedPaths.contains(item.path);
    return Container(
      color: isSelected
          ? OneDarkColors.select
          : OneDarkColors.dim.withValues(alpha: 0.3),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Row(
        children: [
          if (controller.selectionMode == SelectionMode.multi)
            InkWell(
              onTap: () => controller.toggleSelection(item.path),
              child: Container(
                width: 20,
                height: 20,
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
              ),
            )
          else
            const SizedBox(width: 20),
          DriveTypeChip(item: item),
          const SizedBox(width: 10),
          Expanded(
            flex: 4,
            child: TextField(
              controller: controller.renameController,
              focusNode: controller.renameFocusNode,
              style: TextStyle(color: OneDarkColors.fg, fontSize: 13),
              decoration: InputDecoration(
                border: const OutlineInputBorder(),
                suffixText: item.isDirectory ? null : p.extension(item.name),
                suffixStyle: TextStyle(color: OneDarkColors.fgDim),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 4,
                ),
              ),
              onSubmitted: (_) => controller.finishInPlaceRename(context),
            ),
          ),
          if (item.isDirectory)
            Flexible(
              flex: 2,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.folder, size: 11, color: OneDarkColors.fgDim),
                  const SizedBox(width: 2),
                  Flexible(
                    child: FutureBuilder<int>(
                      future: controller.computeFolderSize(item),
                      builder: (ctx, snap) {
                        if (snap.connectionState == ConnectionState.waiting) {
                          return const SizedBox(
                            width: 30,
                            child: LinearProgressIndicator(minHeight: 4),
                          );
                        }
                        final s = snap.hasData && snap.data! >= 0
                            ? snap.data!
                            : 0;
                        return Text(
                          formatBytes(s),
                          style: TextStyle(
                            color: OneDarkColors.fgDim,
                            fontSize: 12,
                          ),
                          overflow: TextOverflow.ellipsis,
                        );
                      },
                    ),
                  ),
                ],
              ),
            )
          else
            Flexible(
              flex: 2,
              child: Text(
                item.formattedSize,
                style: TextStyle(color: OneDarkColors.fgDim, fontSize: 12),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          Flexible(
            flex: 3,
            child: Text(
              item.formattedDate,
              style: TextStyle(color: OneDarkColors.fgDim, fontSize: 12),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (!isMobile)
            Flexible(
              flex: 1,
              child: Text(
                item.extension.isEmpty ? 'Folder' : item.extension,
                style: TextStyle(color: OneDarkColors.fgDim, fontSize: 12),
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
      ),
    );
  }
}
