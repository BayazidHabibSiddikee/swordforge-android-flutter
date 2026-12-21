import 'dart:io';
import 'package:flutter/material.dart';
import '../../theme/theme.dart';
import '../../utils/file_utils.dart' show FileItem;
import 'file_browser_types.dart';
import 'drive_type_chip.dart';
import 'video_thumbnail.dart';

class FileGridItem extends StatelessWidget {
  final FileItem item;
  final bool isSelected;
  final bool isMarked;
  final SelectionMode selectionMode;

  const FileGridItem({
    super.key,
    required this.item,
    required this.isSelected,
    required this.isMarked,
    required this.selectionMode,
  });

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: Stack(
        children: [
          Container(
            decoration: BoxDecoration(
              color: isSelected ? OneDarkColors.select : Colors.transparent,
              borderRadius: BorderRadius.circular(4),
              border: isSelected
                  ? Border.all(color: OneDarkColors.cyan, width: 1.5)
                  : null,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (item.isImage)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: SizedBox(
                      width: 72,
                      height: 72,
                      child: Hero(
                        tag: item.path,
                        child: Image.file(
                          File(item.path),
                        cacheWidth: 200,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) =>
                              Icon(item.icon, size: 32, color: item.iconColor),
                        ),
                      ),
                    ),
                  )
                else if (item.isVideo)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: VideoThumbnail(path: item.path, item: item),
                  )
                else
                  DriveTypeChip(item: item, size: 56),
                const SizedBox(height: 4),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text(
                      item.name,
                      style: TextStyle(
                        color: isMarked
                            ? OneDarkColors.amber
                            : OneDarkColors.fg,
                        fontSize: 11,
                      ),
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (isMarked)
            Positioned(
              top: 2,
              left: 2,
              child: Icon(
                Icons.check_circle,
                size: 16,
                color: OneDarkColors.amber,
              ),
            ),
          if (selectionMode == SelectionMode.multi)
            Positioned(
              top: 2,
              right: 2,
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
            ),
        ],
      ),
    );
  }
}
