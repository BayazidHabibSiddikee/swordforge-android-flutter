import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:swordfm/utils/file_utils.dart';
import 'package:swordfm/widgets/file_browser.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Directory subDir1;
  late Directory subDir2;

  setUp(() {
    SharedPreferences.setMockInitialValues({'splash_shown': true});

    const devices = MethodChannel('com.swordfm/devices');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(devices, (call) async {
      switch (call.method) {
        case 'allFilesAccessGranted':
          return true;
        case 'getStorageVolumes':
          return <Object?>[];
        default:
          return null;
      }
    });

    const saf = MethodChannel('com.swordfm/saf');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(saf, (call) async => <Object?>[]);

    tempDir = Directory.systemTemp.createTempSync('swordfm_arch_stress_');
    subDir1 = Directory('${tempDir.path}/sub1')..createSync();
    subDir2 = Directory('${tempDir.path}/sub2')..createSync();

    for (int i = 0; i < 20; i++) {
      File('${tempDir.path}/file_$i.txt').writeAsStringSync('Content $i');
      File('${subDir1.path}/subfile_$i.log').writeAsStringSync('Log $i');
    }
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('com.swordfm/devices'), null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('com.swordfm/saf'), null);

    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('Challenger 5.2: FileBrowser Architecture & Lifecycle Stress Harness', () {
    testWidgets('Rapid mounting and unmounting under in-flight async loadDirectory', (tester) async {
      for (int i = 0; i < 30; i++) {
        await tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: FileBrowser(
              initialPath: i.isEven ? tempDir.path : subDir1.path,
              onItemSelected: (_) {},
            ),
          ),
        ));
        // Advance microtasks
        await tester.pump(const Duration(milliseconds: 10));
        // Immediately unmount
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 10));
        expect(tester.takeException(), isNull, reason: 'Failed at iteration $i');
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('Rapid tab switching between multiple FileBrowser widgets', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: DefaultTabController(
          length: 2,
          child: Scaffold(
            body: TabBarView(
              children: [
                FileBrowser(
                  initialPath: tempDir.path,
                  onItemSelected: (_) {},
                ),
                FileBrowser(
                  initialPath: subDir1.path,
                  onItemSelected: (_) {},
                ),
              ],
            ),
          ),
        ),
      ));
      await tester.pump();

      final tabFinder = find.byType(TabBarView);
      expect(tabFinder, findsOneWidget);

      // Rapidly fling between tabs back and forth
      for (int i = 0; i < 10; i++) {
        await tester.fling(tabFinder, const Offset(-300, 0), 1000);
        await tester.pump(const Duration(milliseconds: 40));
        await tester.fling(tabFinder, const Offset(300, 0), 1000);
        await tester.pump(const Duration(milliseconds: 40));
        expect(tester.takeException(), isNull, reason: 'Tab switch crash at $i');
      }

      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    test('FileBrowserController async operations safety after immediate disposal', () async {
      final controller = FileBrowserController();
      controller.init(tempDir.path);

      // Trigger asynchronous folder size calculation
      final folderItem = FileItem(
        entity: subDir1,
        path: subDir1.path,
        name: 'sub1',
        isDirectory: true,
        size: 0,
        lastModified: DateTime.now(),
      );

      final sizeFuture = controller.computeFolderSize(folderItem);

      // Trigger selection info computation
      controller.selectAll();

      // Trigger loadDirectory
      final loadFuture = controller.loadDirectory(path: subDir2.path);

      // Immediately dispose while all futures are suspended
      controller.dispose();
      expect(controller.isDisposed, isTrue);

      await sizeFuture;
      await loadFuture;

      // Controller should be safely disposed without throwing unhandled exceptions
      expect(controller.isDisposed, isTrue);
    });

    test('FileBrowserController rapid sort, filter, and selection stress test', () async {
      final controller = FileBrowserController();
      await controller.loadDirectory(path: tempDir.path);
      expect(controller.items.isNotEmpty, isTrue);

      // Rapidly toggle sort options and directions
      for (final opt in SortOption.values) {
        controller.setSortOption(opt);
        controller.toggleSortDir();
      }

      // Rapidly cycle filters
      for (final filter in FileTypeFilter.values) {
        controller.setFilterType(filter);
      }
      controller.toggleShowJunk();
      controller.toggleShowHidden();
      controller.setDateRange(DateTime.now().subtract(const Duration(days: 2)), DateTime.now());

      // Selection & Marks stress
      controller.enterSelectMode();
      controller.selectAll();
      expect(controller.selectedPaths.length, equals(controller.items.length));

      controller.toggleMarkSelection();
      expect(controller.markedPaths.isNotEmpty, isTrue);

      controller.invertMarks();
      controller.clearMarks();
      expect(controller.markedPaths.isEmpty, isTrue);

      controller.deselectAll();
      expect(controller.selectedPaths.isEmpty, isTrue);

      controller.exitSelectMode();
      expect(controller.selectionMode, equals(SelectionMode.none));

      controller.dispose();
      expect(controller.isDisposed, isTrue);
    });

    test('FileBrowserController navigation history bounds and ring-buffer stress', () async {
      final controller = FileBrowserController();
      await controller.loadDirectory(path: tempDir.path);

      // Push 60 distinct directory paths to test the max-50 ring buffer
      for (int i = 0; i < 60; i++) {
        await controller.loadDirectory(path: '${tempDir.path}/path_$i', pushHistory: true);
      }

      expect(controller.history.length, lessThanOrEqualTo(50));
      expect(controller.historyIndex, equals(controller.history.length - 1));

      // Rapidly traverse back to the beginning
      while (controller.canGoBack) {
        controller.goBack();
      }
      expect(controller.historyIndex, equals(0));
      expect(controller.canGoBack, isFalse);

      // Rapidly traverse forward to the end
      while (controller.canGoForward) {
        controller.goForward();
      }
      expect(controller.historyIndex, equals(controller.history.length - 1));
      expect(controller.canGoForward, isFalse);

      controller.dispose();
      expect(controller.isDisposed, isTrue);
    });

    test('Large mock file list stress test (1,000 files)', () async {
      final largeDir = Directory('${tempDir.path}/large_dir')..createSync();
      for (int i = 0; i < 1000; i++) {
        File('${largeDir.path}/file_${i.toString().padLeft(4, '0')}.txt')
            .writeAsStringSync('x');
      }

      final controller = FileBrowserController();
      await controller.loadDirectory(path: largeDir.path);

      expect(controller.items.length, equals(1000));

      // Test sorting with 1,000 items
      controller.setSortOption(SortOption.name);
      controller.toggleSortDir();
      await controller.loadDirectory(path: largeDir.path);
      expect(controller.items.first.name, startsWith('file_0999'));


      // Test multi-select with 1,000 items
      controller.enterSelectMode();
      controller.selectAll();
      expect(controller.selectedPaths.length, equals(1000));

      final info = await controller.computeSelectionInfo();
      expect(info.count, equals(1000));

      controller.dispose();
      expect(controller.isDisposed, isTrue);
    });

    testWidgets('FileBrowser widget rendering with mock files and clean unmount', (tester) async {
      await tester.runAsync(() async {
        // Let asynchronous loadDirectory finish in background
        await Future.delayed(const Duration(milliseconds: 50));
      });

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: FileBrowser(
            initialPath: tempDir.path,
            onItemSelected: (_) {},
          ),
        ),
      ));

      // Pump frames for widget rendering
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }

      expect(find.byType(FileBrowser), findsOneWidget);

      // Unmount cleanly
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });
  });
}
