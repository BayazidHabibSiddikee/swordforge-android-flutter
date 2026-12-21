import 'package:flutter/material.dart';

/// SwordForge design tokens, theme-aware per brightness.
///
/// Light ("Cream") mode mirrors the SwordForge product mockup: warm cream
/// page background, white cards with soft borders, navy headings and a
/// confident blue accent.
///
/// Dark mode mirrors the dark mockup: near-black navy page, slightly lighter
/// navy panels with visible thin borders, white headings and a cyan accent.
extension AppColorsContext on BuildContext {
  bool get isDark => Theme.of(this).brightness == Brightness.dark;

  // ── Surfaces ──
  /// Page background (warm cream in light mode).
  Color get appBg => isDark ? const Color(0xFF0A121F) : const Color(0xFFFAF5EC);

  /// Card / panel background (white cards on cream in light mode).
  Color get appBgDark =>
      isDark ? const Color(0xFF111D31) : const Color(0xFFFFFFFF);

  /// Secondary / inset surface (search bars, inner cards, app bars).
  Color get appBgDim =>
      isDark ? const Color(0xFF0D1726) : const Color(0xFFF2EBDD);

  /// Hairline border for cards and panels.
  Color get appBorder =>
      isDark ? const Color(0xFF1C2B42) : const Color(0xFFEAE1CE);

  // ── Foreground ──
  Color get appFg => isDark ? const Color(0xFFE4EBF4) : const Color(0xFF22303F);

  /// Headline color — navy in light mode, white in dark mode.
  Color get appHeading =>
      isDark ? const Color(0xFFFFFFFF) : const Color(0xFF1D4F8A);

  Color get appFgDim => isDark ? const Color(0xFF8494AB) : const Color(0xFF8A93A2);

  // ── Accents ──
  Color get appAccent =>
      isDark ? const Color(0xFF3DC2F5) : const Color(0xFF2E80E6);

  Color get appAccentSoft =>
      isDark ? const Color(0xFF3DC2F5).withValues(alpha: 0.10)
          : const Color(0xFF2E80E6).withValues(alpha: 0.08);

  // Legacy names kept so the rest of the app keeps compiling.
  Color get appCyan => appAccent;
  Color get appGreen =>
      isDark ? const Color(0xFF7DD88A) : const Color(0xFF2E9147);
  Color get appAmber =>
      isDark ? const Color(0xFFF0B54B) : const Color(0xFFC98A16);
  Color get appRed => isDark ? const Color(0xFFFF7A80) : const Color(0xFFDF4B4B);
  Color get appPurple =>
      isDark ? const Color(0xFFC48DF0) : const Color(0xFF8A4FD3);

  // Tool-chip palette (brand-ish hues used by mockups)
  Color get appBlue => isDark ? const Color(0xFF3D8CF5) : const Color(0xFF2E80E6);
  Color get appTeal => isDark ? const Color(0xFF35C9B0) : const Color(0xFF189A8C);
}

/// File-type → chip color mapping shared across dashboards.
Color sfFileTypeColor(String extension, BuildContext context) {
  final ext = extension.toLowerCase();
  if (ext == '.pdf') return context.appRed;
  if (['.doc', '.docx'].contains(ext)) return const Color(0xFF2E68D9);
  if (['.xls', '.xlsx', '.csv'].contains(ext)) return const Color(0xFF2E9147);
  if (['.ppt', '.pptx'].contains(ext)) return const Color(0xFFE07A34);
  if (['.jpg', '.jpeg', '.png', '.gif', '.webp', '.bmp', '.heic']
      .contains(ext)) {
    return const Color(0xFF34A853);
  }
  if (['.mp4', '.mkv', '.avi', '.mov', '.webm'].contains(ext)) {
    return const Color(0xFFE04848);
  }
  if (['.mp3', '.wav', '.m4a', '.ogg', '.flac', '.aac'].contains(ext)) {
    return const Color(0xFFB05CE6);
  }
  if (['.zip', '.rar', '.7z', '.tar', '.gz'].contains(ext)) {
    return const Color(0xFFC98A16);
  }
  if (['.txt', '.md'].contains(ext)) return const Color(0xFF6B89E8);
  return context.appCyan;
}

IconData sfFileTypeIcon(String extension) {
  final ext = extension.toLowerCase();
  if (ext == '.pdf') return Icons.picture_as_pdf_rounded;
  if (['.doc', '.docx'].contains(ext)) return Icons.description_rounded;
  if (['.xls', '.xlsx', '.csv'].contains(ext)) {
    return Icons.table_chart_rounded;
  }
  if (['.ppt', '.pptx'].contains(ext)) return Icons.slideshow_rounded;
  if (['.jpg', '.jpeg', '.png', '.gif', '.webp', '.bmp', '.heic']
      .contains(ext)) {
    return Icons.image_rounded;
  }
  if (['.mp4', '.mkv', '.avi', '.mov', '.webm'].contains(ext)) {
    return Icons.movie_rounded;
  }
  if (['.mp3', '.wav', '.m4a', '.ogg', '.flac', '.aac'].contains(ext)) {
    return Icons.music_note_rounded;
  }
  if (['.zip', '.rar', '.7z', '.tar', '.gz'].contains(ext)) {
    return Icons.folder_zip_rounded;
  }
  if (['.txt', '.md'].contains(ext)) return Icons.article_rounded;
  return Icons.insert_drive_file_rounded;
}

String sfFileLabel(String extension) {
  final ext = extension.toLowerCase();
  if (ext == '.pdf') return 'PDF';
  if (['.doc', '.docx'].contains(ext)) return 'DOCX';
  if (['.xls', '.xlsx', '.csv'].contains(ext)) return 'XLSX';
  if (['.ppt', '.pptx'].contains(ext)) return 'PPTX';
  if (['.jpg', '.jpeg'].contains(ext)) return 'JPG';
  if (ext == '.png') return 'PNG';
  if (ext == '.gif') return 'GIF';
  if (['.mp4', '.mkv', '.avi', '.mov'].contains(ext)) return 'VIDEO';
  if (['.mp3', '.wav', '.m4a', '.ogg', '.flac'].contains(ext)) return 'AUDIO';
  if (['.zip', '.rar', '.7z'].contains(ext)) return 'ARCHIVE';
  if (['.txt'].contains(ext)) return 'TXT';
  if (['.md'].contains(ext)) return 'MD';
  return extension.isEmpty ? 'FILE' : extension.substring(1).toUpperCase();
}

String sfFormatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(bytes < 10 * 1024 * 1024 ? 1 : 0)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
}

String sfTimeAgo(DateTime time) {
  final diff = DateTime.now().difference(time);
  if (diff.inMinutes < 1) return 'Just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes} min ago';
  if (diff.inHours < 24) return '${diff.inHours} ${diff.inHours == 1 ? 'hour' : 'hours'} ago';
  if (diff.inDays < 7) return '${diff.inDays} ${diff.inDays == 1 ? 'day' : 'days'} ago';
  if (diff.inDays < 30) {
    final weeks = (diff.inDays / 7).floor();
    return '$weeks ${weeks == 1 ? 'week' : 'weeks'} ago';
  }
  final months = (diff.inDays / 30).floor();
  return '$months ${months == 1 ? 'month' : 'months'} ago';
}

String sfGreeting() {
  final hour = DateTime.now().hour;
  if (hour < 12) return 'Good morning';
  if (hour < 17) return 'Good afternoon';
  return 'Good evening';
}

IconData sfGreetingIcon() {
  final hour = DateTime.now().hour;
  if (hour < 12) return Icons.wb_sunny_outlined;
  if (hour < 17) return Icons.light_mode_outlined;
  return Icons.nightlight_round;
}

Color sfCategoryChipColor(String category, BuildContext context) {
  switch (category) {
    case 'PDF':
      return const Color(0xFFDF4B4B);
    case 'Documents':
      return const Color(0xFF2E68D9);
    case 'Conversion':
      return const Color(0xFF34A853);
    case 'OCR':
      return const Color(0xFF189A8C);
    case 'Organization':
      return const Color(0xFFE07A34);
    case 'Storage':
      return const Color(0xFFB05CE6);
    case 'Files':
      return const Color(0xFFC98A16);
    case 'Images':
      return const Color(0xFFE55FB1);
    case 'Network':
      return const Color(0xFF2E80E6);
    default:
      return context.appAccent;
  }
}

IconData sfCategoryIcon(String category) {
  switch (category) {
    case 'PDF':
      return Icons.picture_as_pdf_rounded;
    case 'Documents':
      return Icons.description_rounded;
    case 'Conversion':
      return Icons.sync_alt_rounded;
    case 'OCR':
      return Icons.translate_rounded;
    case 'Organization':
      return Icons.folder_copy_rounded;
    case 'Storage':
      return Icons.storage_rounded;
    case 'Files':
      return Icons.rule_folder_rounded;
    case 'Images':
      return Icons.image_rounded;
    case 'Network':
      return Icons.wifi_rounded;
    default:
      return Icons.grid_view_rounded;
  }
}
