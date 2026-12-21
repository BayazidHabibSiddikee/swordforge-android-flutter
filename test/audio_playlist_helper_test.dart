import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:swordfm/utils/audio_playlist_helper.dart';

void main() {
  late Directory root;
  late List<String> written;

  Future<File> touch(String name) async {
    final f = File(p.join(root.path, name));
    await f.writeAsString('x');
    return f;
  }

  setUp(() async {
    root = await Directory.systemTemp
        .createTemp('swordfm_audio_playlist_')
        .then((d) => d.createTemp('_'));
    written = [];
  });

  tearDown(() async {
    final parent = root.parent;
    if (await root.exists()) {
      await root.delete(recursive: true);
    }
    try {
      await parent.delete();
    } catch (_) {}
    written.clear();
  });

  group('AudioPlaylistHelper.playlistFor', () {
    test('collects all audio siblings, sorted, ignoring hidden + junk', () async {
      final a = await touch('02_second.mp3');
      final b = await touch('01_first.flac');
      final c = await touch('10_tenth.m4a');
      await touch('.hidden_track.mp3');   // hidden — excluded
      await touch('readme.txt');          // not audio — excluded
      await touch('05_cover.jpg');        // image — excluded
      final list = await AudioPlaylistHelper.playlistFor(a.path);

      expect(
        list.map(p.basename),
        everyElement(isNot(startsWith('.'))),
      );
      expect(list, [
        b.path, // 01
        a.path, // 02
        c.path, // 10
      ]);
    });

    test('always contains the tapped file even if scan misses it', () async {
      final lone = await touch('only_song.wav');
      final list = await AudioPlaylistHelper.playlistFor(lone.path);
      expect(list, [lone.path]);
    });

    test('falls back to single-file list when directory scan fails', () async {
      final nonexistent = p.join(root.path, 'does', 'not', 'exist.mp3');
      final list = await AudioPlaylistHelper.playlistFor(nonexistent);
      expect(list, [nonexistent]);
    });

    test('case-insensitive sort across extensions', () async {
      final wav = await touch('A_Track.wav');
      final mp3 = await touch('b_track.mp3');
      final ogg = await touch('C_track.ogg');
      final list = await AudioPlaylistHelper.playlistFor(mp3.path);
      expect(list, [wav.path, mp3.path, ogg.path]);
    });
  });

  group('AudioPlaylistHelper.indexOf', () {
    test('finds the tapped track', () async {
      final a = await touch('a.mp3');
      final b = await touch('b.mp3');
      final list = await AudioPlaylistHelper.playlistFor(a.path);
      expect(AudioPlaylistHelper.indexOf(list, b.path), 1);
      expect(AudioPlaylistHelper.indexOf(list, a.path), 0);
    });

    test('clamps to 0 for files outside the playlist (never throws)', () {
      expect(AudioPlaylistHelper.indexOf(['x/y.mp3'], 'missing/z.mp3'), 0);
      expect(AudioPlaylistHelper.indexOf(const [], 'a.mp3'), 0);
    });
  });

  group('playlist semantics with the player contract', () {
    test(
        'final track: playlist length equals dir files, so completing the '
        'last item makes hasNext false → stop() (no infinite loop)', () async {
      final a = await touch('one.mp3');
      final b = await touch('two.mp3');
      final list = await AudioPlaylistHelper.playlistFor(a.path);
      // Exactly two children — the queue is not padded with dummies.
      expect(list.length, 2);
      expect(list.where((f) => p.basename(f).endsWith('.mp3')).length, 2);
      // Tapped second track starts at the final index.
      expect(AudioPlaylistHelper.indexOf(list, b.path), 1);
    });

    test('same-dir playlists are deterministic across repeated calls', () async {
      final a = await touch('zzz_close.mp3');
      final l1 = await AudioPlaylistHelper.playlistFor(a.path);
      final l2 = await AudioPlaylistHelper.playlistFor(a.path);
      expect(l1, l2);
    });
  });
}
