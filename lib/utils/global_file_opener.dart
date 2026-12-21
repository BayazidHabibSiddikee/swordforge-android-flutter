import 'package:flutter/material.dart';
import '../services/file_open_router.dart';
import '../services/open_with_service.dart';
import '../utils/audio_playlist_helper.dart';
import '../screens/video_player_screen.dart';
import '../screens/music_player_screen.dart';
import '../screens/pdf_reader_screen.dart';
import '../screens/image_viewer_screen.dart';
import '../screens/archive_browser_screen.dart';
import '../screens/docx_reader_screen.dart';
import '../screens/epub_reader_screen.dart';
import '../screens/cbz_reader_screen.dart';
import '../screens/spreadsheet_viewer_screen.dart';
import '../screens/notepad_screen.dart';
import '../screens/text_reader_screen.dart';
import '../screens/pptx_viewer_screen.dart';
import '../theme/app_colors.dart';

class GlobalFileOpener {
  static Future<void> open(BuildContext context, String path) async {
    final target = FileOpenRouter.resolve(path, source: FileOpenSource.recent);
    
    try {
      switch (target.type) {
        case FileOpenTargetType.pdf:
          await Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => PdfReaderScreen(filePath: path),
            ),
          );
          break;
        case FileOpenTargetType.image:
          await Navigator.of(context).push(
            PageRouteBuilder<void>(
              pageBuilder: (context, animation, secondaryAnimation) => ImageViewerScreen(filePath: path),
              transitionsBuilder: (context, animation, secondaryAnimation, child) {
                return FadeTransition(opacity: animation, child: child);
              },
            ),
          );
          break;
        case FileOpenTargetType.video:
          await Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => VideoPlayerScreen(
                filePath: path,
                playlist: [path],
              ),
            ),
          );
          break;
        case FileOpenTargetType.audio:
          final playlist = await AudioPlaylistHelper.playlistFor(path);
          await Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => MusicPlayerScreen(
                filePath: path,
                playlist: playlist,
                initialIndex: AudioPlaylistHelper.indexOf(playlist, path),
              ),
            ),
          );
          break;
        case FileOpenTargetType.docx:
          await Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => DocxReaderScreen(filePath: path),
            ),
          );
          break;
        case FileOpenTargetType.epub:
          await Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => EpubReaderScreen(filePath: path),
            ),
          );
          break;
        case FileOpenTargetType.comicBook:
          await Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => CbzReaderScreen(filePath: path),
            ),
          );
          break;
        case FileOpenTargetType.spreadsheet:
          await Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => SpreadsheetViewerScreen(filePath: path),
            ),
          );
          break;
        case FileOpenTargetType.text:
          // .md/.html render with the format-aware reader; plain Notepad
          // editor is kept for everything else.
          final lower = path.toLowerCase();
          final isRichText = lower.endsWith('.md') ||
              lower.endsWith('.markdown') ||
              lower.endsWith('.html') ||
              lower.endsWith('.htm');
          await Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => isRichText
                  ? TextReaderScreen(filePath: path)
                  : NotepadScreen(filePath: path),
            ),
          );
          break;
        case FileOpenTargetType.pptx:
          await Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => PptxViewerScreen(filePath: path),
            ),
          );
          break;
        case FileOpenTargetType.archive:
          // In-app archive browsing, consistent with the preview panel's
          // fullscreen route (was falling through to an external app).
          await Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => ArchiveBrowserScreen(archivePath: path),
            ),
          );
          break;
        case FileOpenTargetType.external:
        case FileOpenTargetType.pptxOutline:
        default:
          await OpenWithService.openDefault(path);
          break;
      }
    } catch (e) {
      if (!context.mounted) return;
      
      // If an internal viewer fails, don't silently launch an external app.
      // Ask the user explicitly.
      final fallback = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: ctx.appBg,
          title: Text('Unable to Open File', style: TextStyle(color: ctx.appFg)),
          content: Text(
            'SwordForge encountered an error opening this file internally.\n\nError: $e\n\nWould you like to try opening it with an external app?',
            style: TextStyle(color: ctx.appFgDim),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Open External App'),
            ),
          ],
        ),
      );
      
      if (fallback == true && context.mounted) {
        try {
          await OpenWithService.openDefault(path);
        } catch (innerError) {
          if (!context.mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Failed to open externally: $innerError'),
              backgroundColor: context.appRed,
            ),
          );
        }
      }
    }
  }
}
