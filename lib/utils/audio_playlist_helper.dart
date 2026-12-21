import 'dart:io';
import 'package:path/path.dart' as p;
import '../services/file_open_router.dart';

/// Builds a playable playlist around a given audio file: all audio files that
/// share its directory (including the file itself), so tapping a track keeps
/// playing through the folder instead of stopping after one song.
class AudioPlaylistHelper {
  /// Sibling audio files in [path]'s directory, including [path]. Falls back
  /// to the single file when the directory scan fails.
  static Future<List<String>> playlistFor(String path) async {
    try {
      final dir = Directory(p.dirname(path));
      final entries = dir
          .listSync(followLinks: false)
          .whereType<File>()
          .map((f) => f.path)
          .where(
            (fp) => FileOpenRouter.resolve(fp).type == FileOpenTargetType.audio,
          )
          .where((fp) {
            final name = p.basename(fp);
            return !name.startsWith('.');
          })
          .toList()
        ..sort((a, b) => p.basename(a).toLowerCase().compareTo(
              p.basename(b).toLowerCase(),
            ));
      // Scan can miss the target on exotic filesystems; never drop it.
      if (!entries.contains(path)) {
        entries.add(path);
        entries.sort((a, b) => p.basename(a).toLowerCase().compareTo(
              p.basename(b).toLowerCase(),
            ));
      }
      return entries;
    } catch (_) {
      return [path];
    }
  }

  static int indexOf(List<String> playlist, String path) {
    final i = playlist.indexOf(path);
    return i < 0 ? 0 : i;
  }
}
