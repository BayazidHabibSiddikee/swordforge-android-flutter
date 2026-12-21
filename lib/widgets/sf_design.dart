import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../theme/app_colors.dart';
import '../services/content_parser_service.dart';
import 'package:path/path.dart' as p;

/// Rounded-square icon chip used for file types, tools and categories —
/// colored tint background + colored glyph, as in the SwordForge mockups.
class SfIconChip extends StatelessWidget {
  final IconData icon;
  final Color color;
  final double size;
  final double iconSize;
  final double radius;

  const SfIconChip({
    super.key,
    required this.icon,
    required this.color,
    this.size = 44,
    this.iconSize = 22,
    this.radius = 12,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color.withValues(alpha: context.isDark ? 0.18 : 0.12),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: color.withValues(alpha: 0.25), width: 1),
      ),
      child: Icon(icon, color: color, size: iconSize),
    );
  }
}

/// Small uppercase section label ("STORAGE SOURCES", "FEATURED", …).
class SfSectionLabel extends StatelessWidget {
  final String title;
  final Color? color;
  final EdgeInsets padding;

  const SfSectionLabel(
    this.title, {
    super.key,
    this.color,
    this.padding = const EdgeInsets.fromLTRB(20, 24, 20, 10),
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding,
      child: Text(
        title.toUpperCase(),
        style: TextStyle(
          color: color ?? context.appAccent,
          fontSize: 12,
          fontWeight: FontWeight.w800,
          letterSpacing: 1.4,
        ),
      ),
    );
  }
}

/// Pill search bar that navigates on tap (used on Home / Browse dashboards).
class SfSearchPill extends StatelessWidget {
  final String hint;
  final VoidCallback onTap;
  const SfSearchPill({super.key, required this.hint, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Ink(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          decoration: BoxDecoration(
            color: context.appBgDim,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: context.appBorder, width: 1),
          ),
          height: 50,
          child: Row(
            children: [
              Icon(Icons.search, color: context.appFgDim, size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  hint,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: context.appFgDim, fontSize: 15),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Rounded text field in the same style as [SfSearchPill] but interactive
/// (used on the Tools screen).
class SfSearchField extends StatelessWidget {
  final String hint;
  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  const SfSearchField({
    super.key,
    required this.hint,
    required this.controller,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      onChanged: onChanged,
      style: TextStyle(color: context.appFg, fontSize: 15),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(color: context.appFgDim, fontSize: 15),
        prefixIcon: Icon(Icons.search, color: context.appFgDim, size: 22),
        suffixIcon: controller.text.isNotEmpty
            ? IconButton(
                icon: Icon(Icons.clear, color: context.appFgDim, size: 20),
                onPressed: () {
                  controller.clear();
                  onChanged('');
                },
              )
            : null,
        filled: true,
        fillColor: context.appBgDim,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(999),
          borderSide: BorderSide(color: context.appBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(999),
          borderSide: BorderSide(color: context.appBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(999),
          borderSide: BorderSide(color: context.appAccent, width: 1.5),
        ),
      ),
    );
  }
}

/// Colored file-type square with a white glyph, PDF red / DOCX blue /
/// XLSX green etc. — as in the mockups. Falls back to a file thumbnail for
/// images when [imageFile] is provided.
class SfFileTypeTile extends StatelessWidget {
  final String name;
  final double size;
  const SfFileTypeTile({super.key, required this.name, this.size = 38});

  @override
  Widget build(BuildContext context) {
    final ext = p.extension(name);
    final color = sfFileTypeColor(ext, context);
    final glyph = sfFileTypeIcon(ext);

    if (['.jpg', '.jpeg', '.png', '.gif', '.webp', '.bmp'].contains(
      ext.toLowerCase(),
    )) {
      return _ImageThumb(path: name, size: size);
    }
    if (['.mp4', '.mkv', '.avi', '.mov', '.webm'].contains(ext.toLowerCase())) {
      return _VideoThumb(path: name, fallbackColor: color, size: size);
    }

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(size * 0.28),
        boxShadow: [
          BoxShadow(
            color: color.withValues(alpha: context.isDark ? 0.25 : 0.18),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      alignment: Alignment.center,
      child: Icon(glyph, color: Colors.white, size: size * 0.52),
    );
  }
}

class _ImageThumb extends StatelessWidget {
  final String path;
  final double size;
  const _ImageThumb({required this.path, required this.size});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: context.appBgDim,
        borderRadius: BorderRadius.circular(size * 0.28),
        border: Border.all(color: context.appBorder),
      ),
      clipBehavior: Clip.antiAlias,
      alignment: Alignment.center,
      child: Image.file(
        File(path),
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (c, e, s) => Icon(
          Icons.image_rounded,
          color: context.appGreen,
          size: size * 0.55,
        ),
      ),
    );
  }
}

class _VideoThumb extends StatelessWidget {
  final String path;
  final Color fallbackColor;
  final double size;
  const _VideoThumb({
    required this.path,
    required this.fallbackColor,
    required this.size,
  });

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List?>(
      future: ContentParserService.instance.generateVideoThumbnail(File(path)),
      builder: (context, snapshot) {
        if (snapshot.hasData && snapshot.data != null) {
          return Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(size * 0.28),
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Image.memory(
                  snapshot.data!,
                  width: size,
                  height: size,
                  fit: BoxFit.cover,
                ),
                Container(
                  color: Colors.black38,
                  child: Icon(
                    Icons.play_arrow_rounded,
                    color: Colors.white,
                    size: size * 0.5,
                  ),
                ),
              ],
            ),
          );
        }
        return Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: fallbackColor,
            borderRadius: BorderRadius.circular(size * 0.28),
          ),
          alignment: Alignment.center,
          child: Icon(
            Icons.movie_rounded,
            color: Colors.white,
            size: size * 0.52,
          ),
        );
      },
    );
  }
}

/// Recent-file row used on Home and Browse: file-type tile, name,
/// meta line ("PDF · 2.4 MB · 2 hours ago"), kebab menu.
class SfFileRow extends StatelessWidget {
  final String name;
  final int? sizeBytes;
  final DateTime? modified;
  final VoidCallback onTap;
  final VoidCallback onMore;
  const SfFileRow({
    super.key,
    required this.name,
    this.sizeBytes,
    this.modified,
    required this.onTap,
    required this.onMore,
  });

  @override
  Widget build(BuildContext context) {
    final ext = p.extension(name);
    final color = sfFileTypeColor(ext, context);
    final glyph = sfFileTypeIcon(ext);
    final metaParts = <String>[
      if (sizeBytes != null) sfFormatBytes(sizeBytes!),
      if (modified != null) sfTimeAgo(modified!),
    ];
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              // Drive-style flat type chip — same look as phone storage rows.
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.9),
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: Icon(glyph, color: Colors.white, size: 38 * 0.52),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 4,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: context.appFg,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      metaParts.join('  •  '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: context.appFgDim,
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(
                width: 36,
                height: 36,
                child: IconButton(
                  icon: Icon(Icons.more_vert_rounded,
                      color: context.appFgDim.withValues(alpha: 0.7), size: 20),
                  padding: EdgeInsets.zero,
                  onPressed: onMore,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Rounded folder tile used in "Recent files & folders" rows.
class SfFolderRow extends StatelessWidget {
  final String name;
  final String? meta;
  final IconData? icon;
  final VoidCallback onTap;
  const SfFolderRow({
    super.key,
    required this.name,
    this.meta,
    this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = const Color(0xFFE8A33D);
    final glyph = icon ?? Icons.folder_rounded;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(color: color.withValues(alpha: 0.3)),
                ),
                child: Icon(glyph, color: color, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: context.appFg,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      meta ?? 'Folder',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: context.appFgDim, fontSize: 12),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: context.appFgDim, size: 20),
            ],
          ),
        ),
      ),
    );
  }
}

/// Sticky "Browser source" heading used while an inner browser is embedded
/// in the Browse tab, with a back chip to return to the dashboard.
class SfBrowserHeader extends StatelessWidget {
  final String title;
  final VoidCallback onBack;
  final VoidCallback? onSearch;
  const SfBrowserHeader({
    super.key,
    required this.title,
    required this.onBack,
    this.onSearch,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 20, 4),
      child: Row(
        children: [
          TextButton.icon(
            onPressed: onBack,
            icon: Icon(Icons.arrow_back_rounded,
                color: context.appAccent, size: 20),
            label: Text(
              'Locations',
              style: TextStyle(
                color: context.appAccent,
                fontWeight: FontWeight.w600,
                fontSize: 14,
              ),
            ),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
          const Spacer(),
          Text(
            title,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: context.appFgDim,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          if (onSearch != null) ...[
            const SizedBox(width: 8),
            IconButton(
              icon: Icon(Icons.search_rounded, color: context.appAccent, size: 20),
              onPressed: onSearch,
              tooltip: 'Search files',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
            ),
          ],
        ],
      ),
    );
  }
}
