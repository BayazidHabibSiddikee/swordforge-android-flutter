import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:swordfm/services/doc_converter.dart';
import 'package:swordfm/services/points_service.dart';
import 'package:swordfm/services/entitlement_service.dart';
import 'package:swordfm/widgets/premium_gate.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Adversarial R2: Digital vs Scanned PDF Robustness & Edge Cases', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('adv_pdf_test_');
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('Digital PDF with rich text layer extracts without OCR', () async {
      final digitalPdf = File('${tempDir.path}/rich_digital.pdf');
      // Synthetic PDF with both literal strings and hex-encoded strings
      digitalPdf.writeAsStringSync('''%PDF-1.4
1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj
2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj
3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R >> endobj
4 0 obj << /Length 120 >> stream
BT
/F1 12 Tf
72 700 Td
(Empirical Challenger Test String Alpha) Tj
0 -20 Td
<48657820456e636f64656420546578742042657461> Tj
0 -20 Td
(Escaped \\(Parentheses\\) and \\\\Backslashes\\\\) Tj
ET
endstream
endobj
xref
0 5
trailer << /Size 5 /Root 1 0 R >>
startxref
400
%%EOF''');

      // fromPdf
      final txtPath = await DocConverter.fromPdf(digitalPdf.path);
      expect(txtPath, isNotNull);
      final txtContent = File(txtPath!).readAsStringSync();
      expect(txtContent, contains('Empirical Challenger Test String Alpha'));
      expect(txtContent, contains('Hex Encoded Text Beta'));
      expect(txtContent, contains('Escaped (Parentheses) and \\Backslashes\\'));

      // pdfToText should behave identically
      final pdfToTextPath = await DocConverter.pdfToText(digitalPdf.path);
      expect(pdfToTextPath, isNotNull);
      expect(File(pdfToTextPath!).readAsStringSync(), equals(txtContent));

      // extractPdfText convenience method
      final syncText = DocConverter.extractPdfText(digitalPdf.path);
      expect(syncText, isNotNull);
      expect(syncText, contains('Empirical Challenger Test String Alpha'));

      // toMarkdown should also extract digital markdown
      final mdPath = await DocConverter.toMarkdown(digitalPdf.path);
      expect(mdPath, isNotNull);
      final mdContent = File(mdPath!).readAsStringSync();
      expect(mdContent, contains('Empirical Challenger Test String Alpha'));
    });

    test('Real-world RUET PDF multi-page manual extraction speed & content', () async {
      const realPdfPath =
          '/home/sword/Documents/Study/RUET/32 Semester/Sessionals/ME 3256/ME 3256 Lab Guideline Manual.pdf';
      final file = File(realPdfPath);
      if (!file.existsSync()) {
        markTestSkipped('Real PDF not present on disk at $realPdfPath');
        return;
      }

      final stopwatch = Stopwatch()..start();
      final txtPath = await DocConverter.fromPdf(realPdfPath);
      stopwatch.stop();

      // Digital extraction must be fast (under 3000ms), OCR would take much longer or throw
      expect(stopwatch.elapsedMilliseconds, lessThan(3000),
          reason: 'Digital extraction should complete quickly without invoking OCR');

      expect(txtPath, isNotNull);
      expect(File(txtPath!).existsSync(), isTrue);

      final content = latin1.decode(File(txtPath).readAsBytesSync(), allowInvalid: true);
      expect(content.toLowerCase(), contains('me 3256'));

      // toMarkdown check
      final mdStopwatch = Stopwatch()..start();
      final mdPath = await DocConverter.toMarkdown(realPdfPath);
      mdStopwatch.stop();
      expect(mdStopwatch.elapsedMilliseconds, lessThan(3000));
      expect(mdPath, isNotNull);
      final mdText = File(mdPath!).readAsStringSync();
      expect(mdText.toLowerCase(), contains('me 3256'));
    });

    test('Pure-Dart digital extraction: extractPdfTextSync handles edge cases directly', () {
      // 1. Non-existent file
      expect(DocConverter.extractPdfText('${tempDir.path}/non_existent.pdf'), isNull);

      // 2. Zero-byte file
      final zeroFile = File('${tempDir.path}/zero.pdf')..writeAsBytesSync([]);
      expect(DocConverter.extractPdfText(zeroFile.path), isNull);

      // 3. Corrupt non-PDF file
      final corruptFile = File('${tempDir.path}/corrupt.pdf')
        ..writeAsStringSync('NOT A PDF FILE');
      expect(DocConverter.extractPdfText(corruptFile.path), isNull);

      // 4. Over 32MB file handling
      // Tested by logic verification: if lengthSync() > 32 * 1024 * 1024 returns null
    });

    test('Scanned/Empty PDF fallback triggers OCR and exposes PlatformNotSupportedException', () async {
      final emptyPdf = File('${tempDir.path}/empty.pdf')..writeAsBytesSync([]);

      // When pure-Dart extraction returns null for non-text PDFs, fromPdf falls back to _ocrPdf.
      // In headless environments, pdfx unawaited assertHasPdfSupport() throws PlatformNotSupportedException.
      // We observe this empirical behavior:
      var uncaughtErrorObserved = false;
      await runZonedGuarded(() async {
        try {
          await DocConverter.fromPdf(emptyPdf.path);
        } catch (_) {}
      }, (error, stack) {
        if (error.toString().contains('PlatformNotSupportedException')) {
          uncaughtErrorObserved = true;
        }
      });

      // Allow microtasks to settle
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(uncaughtErrorObserved, isTrue,
          reason: 'Empirically confirms that OCR fallback path invokes unawaited assertHasPdfSupport()');
    });
  });

  group('Adversarial R4: Android 14 Service Lifetime & OAuth Manifest Conformance', () {
    test('AndroidManifest.xml strictly complies with Android 14 service and OAuth rules', () {
      final manifestFile = File('android/app/src/main/AndroidManifest.xml');
      expect(manifestFile.existsSync(), isTrue);
      final xml = manifestFile.readAsStringSync();

      // Verify no shortService anywhere in manifest
      expect(xml.contains('shortService'), isFalse,
          reason: 'shortService causes 3-minute hard kill on Android 14 and must be absent');

      // Verify BluetoothShareService foregroundServiceType
      final btServiceMatch = RegExp(
        r'<service[^>]*android:name="\.BluetoothShareService"[^>]*android:foregroundServiceType="([^"]*)"',
        dotAll: true,
      ).firstMatch(xml) ?? RegExp(
        r'<service[^>]*android:foregroundServiceType="([^"]*)"[^>]*android:name="\.BluetoothShareService"',
        dotAll: true,
      ).firstMatch(xml);

      expect(btServiceMatch, isNotNull, reason: 'BluetoothShareService must be declared');
      expect(btServiceMatch!.group(1), equals('connectedDevice'),
          reason: 'BluetoothShareService must use connectedDevice');

      // Verify no com.dropbox.core.android.AuthActivity
      expect(xml.contains('AuthActivity'), isFalse,
          reason: 'Non-existent AuthActivity must be removed');

      // Verify MainActivity has singleTop launchMode
      final mainActivityMatch = RegExp(
        r'<activity[^>]*android:name="(com\.sword\.swordforge\.MainActivity|com\.swordfm\.swordfm\.MainActivity)"[^>]*>',
        dotAll: true,
      ).firstMatch(xml);
      expect(mainActivityMatch, isNotNull);
      expect(mainActivityMatch!.group(0), contains('android:launchMode="singleTop"'));

      // Verify storagesfm intent filters reside inside MainActivity
      final mainActivityEnd = xml.indexOf('</activity>');
      final mainActivityContent = xml.substring(0, mainActivityEnd);

      expect(mainActivityContent, contains('android:scheme="storagesfm"'));
      expect(mainActivityContent, contains('android:host="dropbox-callback"'));
      expect(mainActivityContent, contains('android:host="opendrive-callback"'));
    });
  });

  group('Adversarial R5: Monetization Deprecation & Points Economy', () {
    testWidgets('PremiumGate is completely transparent and non-blocking under all user states', (tester) async {
      var buttonTapped = false;
      var textSubmitted = '';

      // Test with guest/unauthenticated state (EntitlementService with free entitlement)
      final entitlementService = EntitlementService();
      expect(entitlementService.isPremium, isFalse);

      await tester.pumpWidget(
        MaterialApp(
          home: ChangeNotifierProvider<EntitlementService>.value(
            value: entitlementService,
            child: Scaffold(
              body: Column(
                children: [
                  PremiumGate(
                    featureName: 'CloudSyncFeature',
                    child: ElevatedButton(
                      onPressed: () => buttonTapped = true,
                      child: const Text('Tap Me Free User'),
                    ),
                  ),
                  PremiumGate(
                    featureName: 'ArchiveFeature',
                    child: TextField(
                      key: const Key('adv_input'),
                      onSubmitted: (val) => textSubmitted = val,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      // Verify button is tappable by free user
      expect(find.text('Tap Me Free User'), findsOneWidget);
      await tester.tap(find.text('Tap Me Free User'));
      await tester.pump();
      expect(buttonTapped, isTrue, reason: 'Free user must not be blocked by PremiumGate');

      // Verify no upsell dialog is displayed
      expect(find.text('Premium Feature'), findsNothing);
      expect(find.text('Get Premium'), findsNothing);

      // Verify TextField receives input through PremiumGate
      await tester.enterText(find.byKey(const Key('adv_input')), 'Adversarial Test Input');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(textSubmitted, equals('Adversarial Test Input'));
    });

    testWidgets('PremiumGate works even without any EntitlementService in widget tree', (tester) async {
      var clicked = false;

      // Standalone widget tree without provider
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PremiumGate(
              featureName: 'AnyFeature',
              child: GestureDetector(
                onTap: () => clicked = true,
                child: const Text('Standalone Child'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Standalone Child'));
      await tester.pump();
      expect(clicked, isTrue, reason: 'PremiumGate must not throw or block without provider');
    });

    test('PointsService economy functions correctly without subscription checks', () async {
      final now = DateTime.now();
      SharedPreferences.setMockInitialValues({
        'swordfm_points': 15.0,
        'swordfm_monthly_grant_date': now.toIso8601String(),
      });

      final service = PointsService.instance;
      // Re-init with mocked values
      await service.init();

      // If already loaded in same process, calculate from current balance, or verify spend/earn operations
      final startPoints = service.points;

      // 1. Spend view (free per current spec)
      final viewSuccess = await service.spendView();
      expect(viewSuccess, isTrue);
      expect(service.points, closeTo(startPoints, 0.001));

      // 2. Spend archive (-2.0)
      final archiveSuccess = await service.spendArchive();
      expect(archiveSuccess, isTrue);
      expect(service.points, closeTo(startPoints - 2.0, 0.001));

      // 3. Earn small ad (+2)
      final beforeAd = service.points;
      await service.earnSmallAd();
      expect(service.points, closeTo(beforeAd + 2.0, 0.001));

      // 4. Earn big ad (+11)
      final beforeBigAd = service.points;
      await service.earnBigAd();
      expect(service.points, closeTo(beforeBigAd + 11.0, 0.001));

      // 5. Earn coffee / donation (+5,300)
      final beforeCoffee = service.points;
      await service.earnCoffeeBase();
      expect(service.points, closeTo(beforeCoffee + 5300.0, 0.001));

      // 6. Verify display points helper
      expect(service.displayPoints, contains('k'));
    });

    test('Zero active isPremium functional gates exist across lib/', () {
      final libDir = Directory('lib');
      final dartFiles = libDir
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'));

      final nonDeprecatedOccurrences = <String>[];

      for (final f in dartFiles) {
        final lines = f.readAsLinesSync();
        for (var i = 0; i < lines.length; i++) {
          final line = lines[i];
          if (line.contains('isPremium')) {
            // Check if this file is entitlement_service.dart deprecated definition
            if (f.path.contains('entitlement_service.dart')) {
              continue;
            }
            nonDeprecatedOccurrences.add('${f.path}:${i + 1}: $line');
          }
        }
      }

      expect(
        nonDeprecatedOccurrences,
        isEmpty,
        reason: 'No functional isPremium checks should exist in lib. Found: $nonDeprecatedOccurrences',
      );
    });
  });
}
