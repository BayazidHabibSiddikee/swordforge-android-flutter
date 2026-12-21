import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:archive/archive.dart';

import 'package:swordfm/screens/folder_graph_screen.dart';
import 'package:swordfm/screens/search_screen.dart';
import 'package:swordfm/screens/cbz_reader_screen.dart';
import 'package:swordfm/screens/epub_reader_screen.dart';
import 'package:swordfm/screens/duplicates_screen.dart';
import 'package:swordfm/screens/more_screen.dart';
import 'package:swordfm/screens/notepad_screen.dart';
import 'package:swordfm/screens/bluetooth_screen.dart';
import 'package:swordfm/screens/document_scanner_screen.dart';
import 'package:swordfm/screens/network_screen.dart';
import 'package:swordfm/screens/file_picker_screen.dart';
import 'package:swordfm/screens/pdf_merge_split_screen.dart';
import 'package:swordfm/screens/saf_browser_screen.dart';
import 'package:swordfm/screens/lan_screen.dart';
import 'package:swordfm/widgets/convert_dialog.dart';
import 'package:swordfm/widgets/preview_panel.dart';
import 'package:swordfm/utils/file_utils.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late String testCbzPath;
  late String testEpubPath;
  late String testTextPath;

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

    tempDir = Directory.systemTemp.createTempSync('swordfm_lifecycle_test');
    final subDir = Directory('${tempDir.path}/sub')..createSync();
    testTextPath = '${tempDir.path}/test.txt';
    File(testTextPath).writeAsStringSync('Hello world');
    File('${subDir.path}/file2.txt').writeAsStringSync('Second file');

    // Create a minimal CBZ (ZIP) with an image
    final cbzArchive = Archive();
    cbzArchive.addFile(ArchiveFile('page1.png', 4, [0x89, 0x50, 0x4E, 0x47]));
    final cbzBytes = ZipEncoder().encode(cbzArchive);
    testCbzPath = '${tempDir.path}/test.cbz';
    File(testCbzPath).writeAsBytesSync(cbzBytes);

    // Create a minimal valid EPUB (ZIP)
    final epubArchive = Archive();
    final containerXml = utf8.encode('''<?xml version="1.0"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles>
    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
  </rootfiles>
</container>''');
    epubArchive.addFile(ArchiveFile('META-INF/container.xml', containerXml.length, containerXml));

    final opfXml = utf8.encode('''<?xml version="1.0"?>
<package xmlns="http://www.idpf.org/2007/opf" unique-identifier="bookid" version="2.0">
  <metadata></metadata>
  <manifest>
    <item id="chap1" href="chap1.xhtml" media-type="application/xhtml+xml"/>
  </manifest>
  <spine>
    <itemref idref="chap1"/>
  </spine>
</package>''');
    epubArchive.addFile(ArchiveFile('OEBPS/content.opf', opfXml.length, opfXml));

    final xhtmlXml = utf8.encode('<html><body><h1>Chapter 1</h1><p>Body</p></body></html>');
    epubArchive.addFile(ArchiveFile('OEBPS/chap1.xhtml', xhtmlXml.length, xhtmlXml));

    final epubBytes = ZipEncoder().encode(epubArchive);
    testEpubPath = '${tempDir.path}/test.epub';
    File(testEpubPath).writeAsBytesSync(epubBytes);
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

  group('Unmounted setState Lifecycle Safety Tests', () {
    testWidgets('FolderGraphScreen unmounts safely during directory scan', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: FolderGraphScreen(startPath: tempDir.path),
      ));
      await tester.pump();

      // Immediately unmount while _buildGraph async walk is in progress
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });

    testWidgets('FolderGraphScreen unmounts safely on non-existent directory', (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: FolderGraphScreen(startPath: '/non/existent/path/for/test'),
      ));
      await tester.pump();

      // Immediately unmount before exists() returns and setState fires
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });

    testWidgets('SearchScreen unmounts safely with active debounce timer', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: SearchScreen(startPath: tempDir.path),
      ));
      await tester.pump();

      // Type a query to start the 350ms debounce Timer
      final textField = find.byType(TextField);
      expect(textField, findsOneWidget);
      await tester.enterText(textField, 'test');

      // Immediately unmount widget before timer fires
      await tester.pumpWidget(const SizedBox());

      // Advance clock past the 350ms debounce duration
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });

    testWidgets('CbzReaderScreen unmounts safely during file decode', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: CbzReaderScreen(filePath: testCbzPath),
      ));
      await tester.pump();

      // Immediately unmount while readAsBytes and decode are in-flight
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });

    testWidgets('CbzReaderScreen unmounts safely on non-existent file', (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: CbzReaderScreen(filePath: '/non/existent.cbz'),
      ));
      await tester.pump();

      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });

    testWidgets('EpubReaderScreen unmounts safely during XML parsing', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: EpubReaderScreen(filePath: testEpubPath),
      ));
      await tester.pump();

      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });

    testWidgets('DuplicatesScreen unmounts safely during file hashing and length calculation', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: DuplicatesScreen(scanPaths: [tempDir.path]),
      ));
      await tester.pump();

      // Immediately unmount while _scan() is traversing and awaiting length()
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });

    testWidgets('ConvertDialog unmounts safely when dismissed during async conversion setup', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () {
                showDialog(
                  context: ctx,
                  builder: (_) => ConvertDialog(filePath: testTextPath),
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ));
      await tester.pump();

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.byType(ConvertDialog), findsOneWidget);

      // Dismiss dialog and unmount
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });

    testWidgets('PreviewPanel unmounts safely during async text/content load', (tester) async {
      final fileItem = FileItem(
        entity: File(testTextPath),
        path: testTextPath,
        name: 'test.txt',
        isDirectory: false,
        size: 11,
        lastModified: DateTime.now(),
      );

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: PreviewPanel(item: fileItem, width: 300),
        ),
      ));
      await tester.pump();

      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });

    testWidgets('NotepadScreen unmounts safely during file load', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: NotepadScreen(filePath: testTextPath),
      ));
      await tester.pump();

      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });

    testWidgets('MoreScreen unmounts safely during account check and theme init', (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: MoreScreen()),
      ));
      await tester.pump();

      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });

    testWidgets('BluetoothScreen unmounts safely during stream listening and permissions check', (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: BluetoothScreen(),
      ));
      await tester.pump();

      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });

    testWidgets('NetworkScreen unmounts safely during profile initialization', (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: NetworkScreen(),
      ));
      await tester.pump();

      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });

    testWidgets('DocumentScannerScreen unmounts safely during OCR warmup', (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: DocumentScannerScreen(),
      ));
      await tester.pump();

      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });

    testWidgets('FilePickerScreen unmounts safely without throwing onSelectionChanged errors', (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: FilePickerScreen(),
      ));
      await tester.pump();

      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });

    testWidgets('PdfMergeSplitScreen unmounts safely', (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: PdfMergeSplitScreen(mode: PdfToolMode.merge),
      ));
      await tester.pump();

      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });

    testWidgets('SafBrowserScreen unmounts safely during tree refresh', (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: SafBrowserScreen(),
      ));
      await tester.pump();

      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });

    testWidgets('LANSharingScreen unmounts safely during initialization', (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: LANSharingScreen(),
      ));
      await tester.pump();

      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });
  });
}
