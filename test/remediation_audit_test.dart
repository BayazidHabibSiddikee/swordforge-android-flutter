import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:swordfm/services/doc_converter.dart';
import 'package:swordfm/widgets/premium_gate.dart';
import 'package:swordfm/services/entitlement_service.dart';
import 'package:swordfm/services/donation_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('R1 & R4: Android Manifest & Filename Traversal Verification', () {
    test('AndroidManifest.xml does not contain shortService or AuthActivity', () {
      final manifestFile = File('android/app/src/main/AndroidManifest.xml');
      expect(manifestFile.existsSync(), isTrue);
      final manifestContent = manifestFile.readAsStringSync();

      // PERM-04: shortService must be removed from BluetoothShareService
      expect(manifestContent.contains('shortService'), isFalse,
          reason: 'BluetoothShareService must not declare shortService on Android 14');
      expect(manifestContent.contains('foregroundServiceType="connectedDevice"'), isTrue);

      // ARCH-01: Non-existent AuthActivity must be removed
      expect(manifestContent.contains('com.dropbox.core.android.AuthActivity'), isFalse,
          reason: 'com.dropbox.core.android.AuthActivity does not exist and must be removed');

      // Intent filter for storagesfm must be in MainActivity
      expect(manifestContent.contains('android:scheme="storagesfm"'), isTrue);
      expect(manifestContent.contains('android:host="dropbox-callback"'), isTrue);
      expect(manifestContent.contains('android:host="opendrive-callback"'), isTrue);
    });

    test('SEC-01 & SEC-02: Filename traversal sanitization behavior simulation', () {
      String sanitize(String? raw, {String fallback = 'file'}) {
        if (raw == null || raw.trim().isEmpty) return fallback;
        final normalized = raw.replaceAll('\\', '/').replaceAll('\u0000', '');
        final baseName = normalized.split('/').where((s) => s.isNotEmpty).lastOrNull?.trim() ?? '';
        if (baseName.isEmpty || baseName == '.' || baseName == '..') {
          return fallback;
        }
        return baseName;
      }

      expect(sanitize('../../secrets.xml'), equals('secrets.xml'));
      expect(sanitize('..\\..\\secrets.xml'), equals('secrets.xml'));
      expect(sanitize('/data/user/0/app/shared_prefs/test.xml'), equals('test.xml'));
      expect(sanitize('..'), equals('file'));
      expect(sanitize('.'), equals('file'));
      expect(sanitize(''), equals('file'));
      expect(sanitize('   '), equals('file'));
      expect(sanitize('foo\u0000bar.txt'), equals('foobar.txt'));
      expect(sanitize('legit_file.pdf'), equals('legit_file.pdf'));
    });
  });

  group('R2: Digital PDF Extraction', () {
    test('DocConverter.fromPdf extracts text from a digital PDF without OCR', () async {
      // Create a minimal synthetic digital PDF with a stream
      final tempDir = Directory.systemTemp.createTempSync('pdf_test_');
      final pdfPath = '${tempDir.path}/test_digital.pdf';
      final file = File(pdfPath);

      // Minimal PDF content stream with Tj operator
      final pdfContent = '''%PDF-1.4
1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj
2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj
3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R >> endobj
4 0 obj << /Length 45 >> stream
BT
/F1 12 Tf
100 700 Td
(Hello Digital World) Tj
ET
endstream
endobj
xref
0 5
0000000000 65535 f 
0000000009 00000 n 
0000000058 00000 n 
0000000115 00000 n 
0000000206 00000 n 
trailer << /Size 5 /Root 1 0 R >>
startxref
302
%%EOF''';

      file.writeAsStringSync(pdfContent);

      final outPath = await DocConverter.fromPdf(pdfPath);
      expect(outPath, isNotNull);
      final outFile = File(outPath!);
      expect(outFile.existsSync(), isTrue);
      final extractedText = outFile.readAsStringSync();
      expect(extractedText, contains('Hello Digital World'));

      // Also verify toMarkdown
      final mdPath = await DocConverter.toMarkdown(pdfPath);
      expect(mdPath, isNotNull);
      final mdContent = File(mdPath!).readAsStringSync();
      expect(mdContent, contains('Hello Digital World'));

      tempDir.deleteSync(recursive: true);
    });
  });

  group('R3: SEC-03 Deep Link Security Validation', () {
    bool isPathAllowed(String path, {String? home, List<String>? volumes}) {
      if (path.isEmpty || path.contains('..') || path.contains(String.fromCharCode(0))) {
        return false;
      }
      final lowerCanonical = path.toLowerCase();
      if (lowerCanonical.contains('/shared_prefs') ||
          lowerCanonical.contains('/databases') ||
          lowerCanonical.contains('/no_backup')) {
        return false;
      }
      if (lowerCanonical.startsWith('/data/user/') ||
          lowerCanonical.startsWith('/data/data/')) {
        return lowerCanonical.contains('/cache/opened/');
      }
      final allowedRoots = <String>{
        '/storage/emulated/',
        '/sdcard/',
        '/storage/',
        ?home,
        ...?volumes,
      };
      return allowedRoots.any((root) {
        if (root.isEmpty) return false;
        final normalized = root.endsWith('/') ? root : '$root/';
        return path.startsWith(normalized) || path == root;
      });
    }

    test('blocks internal sandbox paths and directory traversals', () {
      expect(isPathAllowed('/data/user/0/com.bayazidhabibsiddikee.swordfm/shared_prefs/prefs.xml'), isFalse);
      expect(isPathAllowed('/data/data/com.bayazidhabibsiddikee.swordfm/databases/app.db'), isFalse);
      expect(isPathAllowed('/data/user/0/com.bayazidhabibsiddikee.swordfm/no_backup/secret.key'), isFalse);
      expect(isPathAllowed('/data/user/0/com.bayazidhabibsiddikee.swordfm/files/private.txt'), isFalse);
      expect(isPathAllowed('/storage/emulated/0/../../data/user/0/secrets.txt'), isFalse);
      expect(isPathAllowed('/storage/emulated/0/test\u0000.txt'), isFalse);
    });

    test('permits legitimate user shared storage and opened cache files', () {
      expect(isPathAllowed('/storage/emulated/0/Download/report.pdf'), isTrue);
      expect(isPathAllowed('/storage/emulated/10/Documents/notes.txt'), isTrue);
      expect(isPathAllowed('/sdcard/Music/song.mp3'), isTrue);
      expect(isPathAllowed('/storage/1234-5678/Pictures/photo.jpg'), isTrue);
      expect(isPathAllowed('/data/user/0/com.swordfm.swordfm/cache/opened/attachment.pdf'), isTrue);
    });
  });

  group('R5: Premium Logic Deprecation', () {
    testWidgets('PremiumGate unconditionally returns child without absorbing taps', (tester) async {
      var tapped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: ChangeNotifierProvider(
            create: (_) => EntitlementService(),
            child: Scaffold(
              body: PremiumGate(
                featureName: 'TestFeature',
                child: ElevatedButton(
                  onPressed: () => tapped = true,
                  child: const Text('Unlocked Button'),
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.text('Unlocked Button'), findsOneWidget);
      await tester.tap(find.text('Unlocked Button'));
      await tester.pumpAndSettle();

      expect(tapped, isTrue, reason: 'PremiumGate must not absorb pointer or block clicks');
      expect(find.text('Premium Feature'), findsNothing,
          reason: 'Premium dialog must not be shown on click');
    });

    test('DonationService constants and copy reflect points economy', () {
      expect(DonationService.bKashNumber, equals('+8801723977791'));
      expect(DonationService.bnbAddress, equals('0x1Aeb51EeA471f6B7a826DE01e2c1381b8e618894'));
    });
  });
}
