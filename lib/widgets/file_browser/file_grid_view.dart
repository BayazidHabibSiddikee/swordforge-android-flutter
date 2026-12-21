import 'package:flutter/material.dart';
import '../../utils/file_utils.dart' show FileItem;
import 'file_browser_controller.dart';
import 'file_operations_service.dart';
import 'file_grid_item.dart';

class FileGridView extends StatelessWidget {
  final FileBrowserController controller;
  final FileOperationsService operations;
  final void Function(FileItem item, Offset position)? onShowContextMenu;

  const FileGridView({
    super.key,
    required this.controller,
    required this.operations,
    this.onShowContextMenu,
  });

  @override
  Widget build(BuildContext context) {
    // Get text scale to prevent clipping for large text settings (M3 fix)
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    
    return LayoutBuilder(
      builder: (context, constraints) {
        // Adjust effective width based on text scale so larger text results in fewer columns
        final effectiveWidth = constraints.maxWidth / textScale;
        final crossAxisCount = effectiveWidth < 300
            ? 2
            : effectiveWidth < 520
            ? 3
            : 5;
        final items = controller.filteredItems;
        return GridView.builder(
          padding: const EdgeInsets.all(8),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: crossAxisCount,
            childAspectRatio: 1.0 / textScale, // Increase height based on text scale
            crossAxisSpacing: 8,
            mainAxisSpacing: 8,
          ),
          itemCount: items.length,
          itemBuilder: (context, index) {
            final item = items[index];
            final isSelected = controller.selectedPaths.contains(item.path);
            final isMarked = controller.markedPaths.contains(item.path);

            return Semantics(
              button: true,
              label: '${item.isDirectory ? "Folder" : "File"}: ${item.name}',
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
                child: FileGridItem(
                  item: item,
                  isSelected: isSelected,
                  isMarked: isMarked,
                  selectionMode: controller.selectionMode,
                ),
              ),
            );
          },
        );
      },
    );
  }
}
