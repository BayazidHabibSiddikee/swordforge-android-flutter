// Tests for the delete action in the fullscreen image viewer.
//
// The viewer exposes a trash button in the AppBar:
//   • with the app-wide "ask before delete" preference ON it shows a
//     Cancel / Move to Trash / Delete dialog,
//   • with the preference OFF it starts deleting straight away,
//   • `canDelete: false` (SAF cache copies) hides the action entirely.
//
// The widget tests cover the UI contract. The file operation itself runs
// through FileUtils → dart:io, and dart:io futures do not resume inside a
// widget test's fake-async zone, so the trash round-trip the viewer performs
// is covered by the plain `FileUtils.moveToTrash` group at the bottom.
//
// Run with:   flutter test test/image_viewer_delete_test.dart

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:swordfm/screens/image_viewer_screen.dart';
import 'package:swordfm/utils/constants.dart' show AppPaths;
import 'package:swordfm/utils/file_utils.dart' show FileUtils;

/// Smallest possible valid PNG (1×1, transparent) so the viewer renders a real
/// image instead of falling back to the "unsupported format" panel.
const List<int> _kPng1x1 = <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
];

void main() {
  // Needed for the path_provider MethodChannel mock in setUp.
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late File image;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('swordfm_iv_test_');
    image = File('${tempDir.path}/picture.png')..writeAsBytesSync(_kPng1x1);
    // "Move to Trash" resolves AppPaths.trashDir → getApplicationSupportDirectory.
    // Same MethodChannel mock the other file-IO tests use.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async {
            if (call.method == 'getApplicationSupportDirectory') {
              return tempDir.path;
            }
            return null;
          },
        );
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  /// Pumps a button that pushes the viewer and records the pop result.
  Future<ValueNotifier<bool?>> pumpViewer(
    WidgetTester tester, {
    bool canDelete = true,
  }) async {
    final popResult = ValueNotifier<bool?>(null);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  popResult.value = await Navigator.of(ctx).push<bool>(
                    MaterialPageRoute(
                      builder: (_) => ImageViewerScreen(
                        filePath: image.path,
                        canDelete: canDelete,
                      ),
                    ),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return popResult;
  }

  group('viewer UI', () {
    testWidgets('delete asks for confirmation; Cancel keeps file and viewer', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({'delete_confirmation': true});
      await pumpViewer(tester);

      expect(find.byIcon(Icons.delete_outline), findsOneWidget);
      await tester.tap(find.byIcon(Icons.delete_outline));
      await tester.pumpAndSettle();

      // Dialog offers the three choices and nothing is deleted yet.
      expect(find.text('Delete "picture.png"?'), findsOneWidget);
      expect(find.text('Cancel'), findsOneWidget);
      expect(find.text('Move to Trash'), findsOneWidget);
      expect(find.text('Delete'), findsOneWidget);
      expect(image.existsSync(), isTrue);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(image.existsSync(), isTrue);
      expect(find.byType(ImageViewerScreen), findsOneWidget);
      expect(find.byIcon(Icons.delete_outline), findsOneWidget);
    });

    testWidgets('choosing "Delete" starts the operation (busy state)', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({'delete_confirmation': true});
      await pumpViewer(tester);

      await tester.tap(find.byIcon(Icons.delete_outline));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pump();

      // The delete is in flight: the trash icon is swapped for a spinner so a
      // second tap cannot fire a concurrent delete.
      expect(find.byIcon(Icons.delete_outline), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });

    testWidgets('choosing "Move to Trash" starts the operation (busy state)', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({'delete_confirmation': true});
      await pumpViewer(tester);

      await tester.tap(find.byIcon(Icons.delete_outline));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Move to Trash'));
      await tester.pump();

      expect(find.byIcon(Icons.delete_outline), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });

    testWidgets('with "ask before delete" off there is no confirmation', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({'delete_confirmation': false});
      await pumpViewer(tester);

      await tester.tap(find.byIcon(Icons.delete_outline));
      await tester.pump();

      expect(find.text('Delete "picture.png"?'), findsNothing);
      expect(find.text('Move to Trash'), findsNothing);
      // Straight to the trash, no dialog — and already busy.
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });

    testWidgets('canDelete: false hides the delete action', (tester) async {
      SharedPreferences.setMockInitialValues({'delete_confirmation': true});
      await pumpViewer(tester, canDelete: false);

      expect(find.byIcon(Icons.delete_outline), findsNothing);
      expect(find.text('Delete "picture.png"?'), findsNothing);
      expect(image.existsSync(), isTrue);
    });
  });

  group('FileUtils.moveToTrash (what the viewer calls)', () {
    // The trash lives in the app-private folder on Android and in the XDG trash
    // on desktop hosts, so resolve it rather than hard-coding a location, and
    // always clean the entry up whatever the assertions do.
    late String trashDir;

    setUp(() async {
      trashDir = await AppPaths.trashDir;
    });

    tearDown(() async {
      final dir = Directory(trashDir);
      if (await dir.exists()) {
        for (final entry in dir.listSync()) {
          if (entry.path.endsWith('_picture.png')) await entry.delete();
        }
      }
    });

    test(
      'moves the image into the trash folder and restores it again',
      () async {
        final trashPath = await FileUtils.moveToTrash(image.path);

        expect(image.existsSync(), isFalse);
        expect(p.dirname(trashPath), trashDir);
        // Trash entries are `<epochMs>_<originalName>` so they can be restored.
        expect(p.basename(trashPath), matches(RegExp(r'^\d+_picture\.png$')));
        expect(File(trashPath).existsSync(), isTrue);

        await FileUtils.restoreFromTrash(trashPath, image.path);
        expect(image.existsSync(), isTrue);
        expect(File(trashPath).existsSync(), isFalse);
      },
    );
  });
}
