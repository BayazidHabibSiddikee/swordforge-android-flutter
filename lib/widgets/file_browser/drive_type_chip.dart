import 'package:flutter/material.dart';
import '../../utils/file_utils.dart' show FileItem;

/// Drive-style leading icon: a rounded square chip in the type colour with a
/// white glyph — mirrors the cloud browser rows so local/cloud listings look
/// identical.
class DriveTypeChip extends StatelessWidget {
  final FileItem item;
  final double size;

  const DriveTypeChip({super.key, required this.item, this.size = 38});

  @override
  Widget build(BuildContext context) {
    final iconSize = size * 0.52;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: item.iconColor.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(item.icon, size: iconSize, color: Colors.white),
    );
  }
}
