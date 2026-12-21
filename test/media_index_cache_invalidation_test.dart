import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swordfm/services/media_indexer_service.dart';
import 'package:swordfm/utils/file_utils.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

/// Verifies the cache-invalidation contract: a persisted 6-hour media index
/// must not resurrect deleted files after a mutation, and must serve the
/// rebuilt (post-mutation) listing on the next query.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    // Resolve getApplicationDocumentsDirectory to a throwaway dir so the
    // persisted cache file actually round-trips through disk.
    PathProviderPlatform.instance = FakePathProviderPlatform(tmpPathHolder);
    const prefsChannel =
        MethodChannel('plugins.flutter.io/shared_preferences');
    prefsChannel.setMockMethodCallHandler((call) async => <String, Object>{});
  });

  late Directory tmp;
  late Directory mediaRoot;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('swordfm_index_test');
    tmpPathHolder.path = tmp.path;
    mediaRoot = Directory('${tmp.path}/media')..createSync(recursive: true);
    AppPaths.setHome(mediaRoot.path);
    AppPaths.resetCachedHome();
    AppPaths.setHome(mediaRoot.path);
  });

  tearDown(() async {
    try {
      await tmp.delete(recursive: true);
    } catch (_) {}
  });

  test('deleted file disappears from memoized recent listing after mutation',
      () async {
    final photo = File('${mediaRoot.path}/a_photo.jpg')
      ..writeAsBytesSync(List<int>.filled(64, 7));
    final audioFile = File('${mediaRoot.path}/b_track.mp3')
      ..writeAsBytesSync(List<int>.filled(48, 3));

    final svc = MediaIndexerService();
    final initial = await svc.getRecentFiles(forceRefresh: true);
    expect(initial.map((f) => f.path), contains(photo.path));
    expect(initial.map((f) => f.path), contains(audioFile.path));

    // Second (non-forced) call must be served from the memo, mirroring how
    // returning to the app screen avoids a re-scan.
    final memoized = await svc.getRecentFiles();
    expect(memoized, same(initial));

    // Mutation: the file handler deletes the photo, then the shared
    // invalidation hook fires (same call FileUtils.delete makes).
    photo.deleteSync();
    FileUtils.invalidateMediaIndex();
    await svc.clearCache();

    // Persisted cache file must be gone — no 6h snapshot can resurrect it.
    final cacheFile = File('${tmp.path}/media_index_cache.json');
    expect(cacheFile.existsSync(), isFalse);

    final after = await svc.getRecentFiles();
    expect(after.map((f) => f.path), isNot(contains(photo.path)));
    expect(after.map((f) => f.path), contains(audioFile.path));
  });

  test('moved file leaves the old listing and appears under the new name',
      () async {
    final doc = File('${mediaRoot.path}/report.pdf')
      ..writeAsBytesSync(List<int>.filled(32, 1));
    final svc = MediaIndexerService();
    final initial = await svc.getRecentFiles(forceRefresh: true);
    expect(initial.map((f) => f.path), contains(doc.path));

    final moved = File('${mediaRoot.path}/renamed.pdf');
    doc.renameSync(moved.path);
    FileUtils.invalidateMediaIndex();
    await svc.clearCache();

    final after = await svc.getRecentFiles();
    expect(after.map((f) => f.path), isNot(contains(doc.path)));
    expect(after.map((f) => f.path), contains(moved.path));
  });

  test('persisted snapshot reload is discarded after clearCache', () async {
    final note = File('${mediaRoot.path}/note.txt')
      ..writeAsStringSync('hello');
    final svc = MediaIndexerService();
    final initial = await svc.getRecentFiles(forceRefresh: true);
    expect(initial.map((f) => f.path), contains(note.path));

    // Fake the "app restart" scenario: a fresh instance reads the persisted
    // snapshot instead of scanning.
    final cold = MediaIndexerService();
    final persisted = await cold.getRecentFiles();
    expect(persisted.map((f) => f.path), contains(note.path));

    // Mutation + invalidation wipes disk state.
    note.deleteSync();
    FileUtils.invalidateMediaIndex();
    await svc.clearCache();

    final afterRestart = MediaIndexerService();
    final listed = await afterRestart.getRecentFiles();
    expect(listed.map((f) => f.path), isNot(contains(note.path)));
  });
}

/// Mutable holder so tests can repoint the fake path provider per test.
class _TmpPathHolder {
  String path = '/tmp/swordfm_index_test_default';
}

final _TmpPathHolder tmpPathHolder = _TmpPathHolder();

class FakePathProviderPlatform extends PathProviderPlatform {
  FakePathProviderPlatform(this.holder);
  final _TmpPathHolder holder;

  @override
  Future<String?> getApplicationDocumentsPath() async => holder.path;
}
