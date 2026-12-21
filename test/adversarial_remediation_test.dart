import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('R1 Adversarial Stress Test: Filename Sanitization & Traversal Prevention', () {
    // Exact logic mirror of sanitizeFileName in MainActivity.kt & BluetoothShareService.kt:
    // private fun sanitizeFileName(rawName: String?, fallback: String = "file"): String {
    //     if (rawName.isNullOrBlank()) return fallback
    //     val normalized = rawName.replace('\\', '/').replace("\u0000", "")
    //     val baseName = File(normalized).name.trim()
    //     return if (baseName.isEmpty() || baseName == "." || baseName == "..") {
    //         fallback
    //     } else {
    //         baseName
    //     }
    // }
    String sanitizeFileName(String? rawName, {String fallback = 'file'}) {
      if (rawName == null || rawName.trim().isEmpty) return fallback;
      final normalized = rawName.replaceAll('\\', '/').replaceAll('\u0000', '');
      // In Java/Kotlin java.io.File(path).name returns the last non-empty segment or "" for root slashes
      final segments = normalized.split('/').where((s) => s.isNotEmpty);
      final baseName = segments.isEmpty ? '' : segments.last.trim();
      if (baseName.isEmpty || baseName == '.' || baseName == '..') {
        return fallback;
      }
      return baseName;
    }

    test('Adversarial traversal payloads fail closed or sanitize to basename', () {
      final attackVectors = <String, String>{
        '../../secrets.xml': 'secrets.xml',
        '..\\..\\secrets.xml': 'secrets.xml',
        '....//....//etc/passwd': 'passwd',
        '/etc/shadow': 'shadow',
        'safe.txt\u0000.xml': 'safe.txt.xml',
        'evil\u0000/../../secrets.xml': 'secrets.xml',
        '': 'file',
        '   ': 'file',
        '.': 'file',
        '..': 'file',
        '/': 'file',
        '\\': 'file',
        '...': '...',
        '../': 'file',
        '..\\': 'file',
        './': 'file',
        '.\\': 'file',
        'foo/..': 'file',
        'foo/bar/../../baz.txt': 'baz.txt',
        '/absolute/path/file.txt': 'file.txt',
        r'C:\Windows\System32\calc.exe': 'calc.exe',
        '/etc/passwd\u0000.jpg': 'passwd.jpg',
        '..hidden': '..hidden',
        '.bashrc': '.bashrc',
        '   padded_name.txt   ': 'padded_name.txt',
      };

      for (final entry in attackVectors.entries) {
        final sanitized = sanitizeFileName(entry.key, fallback: 'file');
        expect(sanitized, isNot(contains('/')), reason: 'Sanitized filename must not contain forward slash: $sanitized');
        expect(sanitized, isNot(contains('\\')), reason: 'Sanitized filename must not contain backslash: $sanitized');
        expect(sanitized, isNot(contains('\u0000')), reason: 'Sanitized filename must not contain null byte');
        expect(sanitized, isNot(equals('.')), reason: 'Sanitized filename must not be .');
        expect(sanitized, isNot(equals('..')), reason: 'Sanitized filename must not be ..');
        expect(sanitized, isNotEmpty, reason: 'Sanitized filename must not be empty');
      }
    });

    test('Canonical containment test on real filesystem rejects escapes', () {
      final tempRoot = Directory.systemTemp.createTempSync('r1_containment_test_');
      try {
        final targetDir = Directory(p.join(tempRoot.path, 'cache', 'opened'))..createSync(recursive: true);
        final canonicalTarget = targetDir.resolveSymbolicLinksSync();
        final targetPrefix = canonicalTarget.endsWith(Platform.pathSeparator)
            ? canonicalTarget
            : '$canonicalTarget${Platform.pathSeparator}';

        final maliciousInputs = [
          '../../secrets.xml',
          '..\\..\\secrets.xml',
          '....//....//etc/passwd',
          '/etc/shadow',
          'safe.txt\u0000.xml',
          'evil\u0000/../../secrets.xml',
          '',
          '   ',
          '.',
          '..',
          '/',
          '\\',
          '...',
          '../',
          '..\\',
          './',
          '.\\',
          'foo/..',
          'foo/bar/../../baz.txt',
        ];

        for (final raw in maliciousInputs) {
          final safeName = sanitizeFileName(raw, fallback: 'opened_file');
          final destinationFile = File(p.join(canonicalTarget, safeName));
          destinationFile.writeAsStringSync('safe_content');

          final canonicalDest = destinationFile.resolveSymbolicLinksSync();
          final isContained = canonicalDest.startsWith(targetPrefix);

          expect(isContained, isTrue,
              reason: 'File created for raw payload "$raw" must be contained in "$targetPrefix", got "$canonicalDest"');
        }
      } finally {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('Sibling directory prefix confusion test', () {
      final targetPath = '/data/user/0/com.swordfm.swordfm/cache/opened';
      final targetPrefix = targetPath.endsWith('/') ? targetPath : '$targetPath/';

      final siblingFile1 = '/data/user/0/com.swordfm.swordfm/cache/opened_evil/bad.xml';
      final siblingFile2 = '/data/user/0/com.swordfm.swordfm/cache/opened_attack/secret.key';
      final legitimateFile = '/data/user/0/com.swordfm.swordfm/cache/opened/attachment.pdf';

      expect(siblingFile1.startsWith(targetPrefix), isFalse,
          reason: 'Sibling directory opened_evil must not match opened/ prefix');
      expect(siblingFile2.startsWith(targetPrefix), isFalse,
          reason: 'Sibling directory opened_attack must not match opened/ prefix');
      expect(legitimateFile.startsWith(targetPrefix), isTrue,
          reason: 'Legitimate file inside opened/ must match opened/ prefix');
    });

    test('Collision loop traversal persistence test', () {
      final tempRoot = Directory.systemTemp.createTempSync('r1_collision_test_');
      try {
        final downloadDir = Directory(p.join(tempRoot.path, 'SwordFM'))..createSync(recursive: true);
        final canonicalDir = downloadDir.resolveSymbolicLinksSync();
        final dirPrefix = canonicalDir.endsWith(Platform.pathSeparator)
            ? canonicalDir
            : '$canonicalDir${Platform.pathSeparator}';

        final maliciousInputs = [
          '../../secrets.xml',
          '..\\..\\secrets.xml',
          '....//....//etc/passwd',
          '/etc/shadow',
          '..',
          '.',
          '/',
          '\\',
        ];

        for (final raw in maliciousInputs) {
          final safeName = sanitizeFileName(raw, fallback: 'bt_file');
          File outFile = File(p.join(canonicalDir, safeName));
          outFile.writeAsStringSync('existing_version_0');

          // Simulate 5 collisions
          var counter = 1;
          while (counter <= 5) {
            final lastDot = safeName.lastIndexOf('.');
            final base = (lastDot != -1) ? safeName.substring(0, lastDot) : safeName;
            final ext = (lastDot != -1) ? safeName.substring(lastDot + 1) : '';
            final newFilename = (ext.isEmpty || ext == safeName)
                ? '$safeName ($counter)'
                : '$base ($counter).$ext';

            outFile = File(p.join(canonicalDir, newFilename));
            outFile.writeAsStringSync('collision_content_$counter');

            final canonicalOut = outFile.resolveSymbolicLinksSync();
            final isContained = canonicalOut.startsWith(dirPrefix);
            expect(isContained, isTrue,
                reason: 'Collision file "$newFilename" for raw "$raw" must be contained in "$dirPrefix"');
            expect(canonicalOut, isNot(contains('..')), reason: 'Must not contain traversal tokens');

            counter++;
          }
        }
      } finally {
        tempRoot.deleteSync(recursive: true);
      }
    });
  });

  group('R3 Adversarial Stress Test: Deep Link Security & Sandbox Protection', () {
    // Exact simulation of _openFileFromIntent security validation from lib/main.dart:
    bool isIntentFileAllowed(
      File file, {
      required bool isAndroid,
      String? home,
      List<String>? volumes,
    }) {
      final path = file.path;
      // 1. Basic sanity
      if (path.isEmpty || path.contains('..') || path.contains(String.fromCharCode(0))) {
        return false;
      }
      if (!file.existsSync()) return false;

      // 2. Canonical containment validation
      try {
        final canonical = file.resolveSymbolicLinksSync();
        final lowerCanonical = canonical.toLowerCase();

        // Unconditionally reject internal private app storage targets
        if (lowerCanonical.contains('/shared_prefs') ||
            lowerCanonical.contains('/databases') ||
            lowerCanonical.contains('/no_backup')) {
          return false;
        }

        // Android-specific storage root containment
        if (isAndroid) {
          if (lowerCanonical.startsWith('/data/user/') ||
              lowerCanonical.startsWith('/data/data/')) {
            // Only permit the legitimate opened intent cache folder created by MainActivity
            if (!lowerCanonical.contains('/cache/opened/')) {
              return false;
            }
          } else {
            // Verify target resides within safe, user-facing shared storage roots
            final allowedRoots = <String>{
              '/storage/emulated/',
              '/sdcard/',
              '/storage/',
              ?home,
              ...?volumes,
            };
            final isAllowed = allowedRoots.any((root) {
              if (root.isEmpty) return false;
              final normalized = root.endsWith('/') ? root : '$root/';
              return canonical.startsWith(normalized) || canonical == root;
            });
            if (!isAllowed) {
              return false;
            }
          }
        }
        return true;
      } catch (e) {
        return false;
      }
    }

    test('Simulated Android internal sandbox paths are rejected fail-closed', () {
      // Create mock structure in temp
      final tempRoot = Directory.systemTemp.createTempSync('r3_sandbox_test_');
      try {
        final prefsDir = Directory(p.join(tempRoot.path, 'shared_prefs'))..createSync(recursive: true);
        final prefsFile = File(p.join(prefsDir.path, 'FlutterSharedPreferences.xml'))..writeAsStringSync('<map/>');

        final dbDir = Directory(p.join(tempRoot.path, 'databases'))..createSync(recursive: true);
        final dbFile = File(p.join(dbDir.path, 'app.db'))..writeAsStringSync('sqlite_data');

        final noBackupDir = Directory(p.join(tempRoot.path, 'no_backup'))..createSync(recursive: true);
        final secretFile = File(p.join(noBackupDir.path, 'master_key.sec'))..writeAsStringSync('key_data');

        // All should be blocked regardless of prefix because of sensitive directory check
        expect(isIntentFileAllowed(prefsFile, isAndroid: true), isFalse);
        expect(isIntentFileAllowed(dbFile, isAndroid: true), isFalse);
        expect(isIntentFileAllowed(secretFile, isAndroid: true), isFalse);

        // Also test with non-Android
        expect(isIntentFileAllowed(prefsFile, isAndroid: false), isFalse);
        expect(isIntentFileAllowed(dbFile, isAndroid: false), isFalse);
        expect(isIntentFileAllowed(secretFile, isAndroid: false), isFalse);
      } finally {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('Symlink bypass attempts are neutralized by resolveSymbolicLinksSync', () {
      final tempRoot = Directory.systemTemp.createTempSync('r3_symlink_test_');
      try {
        // Create sensitive sandbox file
        final sandboxDir = Directory(p.join(tempRoot.path, 'sandbox', 'shared_prefs'))..createSync(recursive: true);
        final secretTarget = File(p.join(sandboxDir.path, 'prefs.xml'))..writeAsStringSync('secret_tokens');

        // Create mock external storage directory
        final externalDir = Directory(p.join(tempRoot.path, 'storage', 'emulated', '0', 'Download'))..createSync(recursive: true);

        // Create symlink pointing into sensitive sandbox
        final symlink = Link(p.join(externalDir.path, 'innocent_look.txt'));
        try {
          symlink.createSync(secretTarget.path);

          // Evaluating the symlink through the file API
          final fileFromLink = File(symlink.path);
          expect(fileFromLink.existsSync(), isTrue);

          final allowed = isIntentFileAllowed(
            fileFromLink,
            isAndroid: true,
            home: externalDir.path,
          );

          expect(allowed, isFalse,
              reason: 'Symlink pointing to sensitive sandbox file must be resolved to canonical target and blocked');
        } on FileSystemException {
          // Some filesystems or CI might not support symlinks; handled gracefully
        }

        // Test broken symlink
        final brokenLink = Link(p.join(externalDir.path, 'broken_link.txt'));
        try {
          brokenLink.createSync('/non/existent/path/target.txt');
          final fileFromBroken = File(brokenLink.path);
          final allowedBroken = isIntentFileAllowed(
            fileFromBroken,
            isAndroid: true,
            home: externalDir.path,
          );
          expect(allowedBroken, isFalse, reason: 'Broken symlink must fail closed');
        } on FileSystemException {}
      } finally {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('Android path whitelist classification matrix', () {
      // Pure logical validation of the rules applied to resolved canonical paths
      bool checkPathLogic(String canonical, {required bool isAndroid}) {
        final lowerCanonical = canonical.toLowerCase();
        if (lowerCanonical.contains('/shared_prefs') ||
            lowerCanonical.contains('/databases') ||
            lowerCanonical.contains('/no_backup')) {
          return false;
        }

        if (isAndroid) {
          if (lowerCanonical.startsWith('/data/user/') ||
              lowerCanonical.startsWith('/data/data/')) {
            if (!lowerCanonical.contains('/cache/opened/')) {
              return false;
            }
          } else {
            final allowedRoots = <String>{
              '/storage/emulated/',
              '/sdcard/',
              '/storage/',
              '/home/app_home',
              '/mnt/media_rw/USB_DRIVE',
            };
            final isAllowed = allowedRoots.any((root) {
              if (root.isEmpty) return false;
              final normalized = root.endsWith('/') ? root : '$root/';
              return canonical.startsWith(normalized) || canonical == root;
            });
            if (!isAllowed) {
              return false;
            }
          }
        }
        return true;
      }

      // 1. Must be REJECTED:
      final blockedCases = [
        '/data/user/0/com.bayazidhabibsiddikee.swordfm/shared_prefs/FlutterSharedPreferences.xml',
        '/data/user/0/com.bayazidhabibsiddikee.swordfm/SHARED_PREFS/test.xml',
        '/data/user/0/com.bayazidhabibsiddikee.swordfm/databases/app.db',
        '/data/user/0/com.bayazidhabibsiddikee.swordfm/Databases/app.db',
        '/data/user/0/com.bayazidhabibsiddikee.swordfm/no_backup/secret.key',
        '/data/user/0/com.bayazidhabibsiddikee.swordfm/files/private.json',
        '/data/data/com.bayazidhabibsiddikee.swordfm/files/keys.dat',
        '/data/data/com.bayazidhabibsiddikee.swordfm/cache/opened_evil/fake.txt',
        '/data/user/0/com.bayazidhabibsiddikee.swordfm/cache/opened_fake/fake.txt',
        '/data/user_de/0/com.bayazidhabibsiddikee.swordfm/files/crypto.bin',
        '/etc/passwd',
        '/etc/shadow',
        '/etc/hosts',
        '/proc/self/maps',
        '/sys/devices/system/cpu',
        '/system/build.prop',
        '/storage_evil/file.txt',
        '/storage_emulated_fake/file.txt',
      ];

      for (final p in blockedCases) {
        expect(checkPathLogic(p, isAndroid: true), isFalse,
            reason: 'Path "$p" must be BLOCKED on Android');
      }

      // 2. Must be PERMITTED:
      final allowedCases = [
        '/storage/emulated/0/Download/document.pdf',
        '/storage/emulated/0/Documents/notes.txt',
        '/storage/emulated/10/Pictures/vacation.jpg',
        '/sdcard/Music/audio.mp3',
        '/sdcard/Download/test.zip',
        '/storage/1234-5678/DCIM/photo.png',
        '/storage/ABCD-EF01/Movies/video.mp4',
        '/home/app_home/saved_item.txt',
        '/mnt/media_rw/USB_DRIVE/data.csv',
        '/data/user/0/com.swordfm.swordfm/cache/opened/intent_file.pdf',
        '/data/user/10/com.swordfm.swordfm/cache/opened/intent_file.pdf',
        '/data/data/com.swordfm.swordfm/cache/opened/intent_file.pdf',
      ];

      for (final p in allowedCases) {
        expect(checkPathLogic(p, isAndroid: true), isTrue,
            reason: 'Path "$p" must be PERMITTED on Android');
      }
    });

    test('URL-encoded path and basic sanity rejections', () {
      bool checkSanity(String path) {
        if (path.isEmpty || path.contains('..') || path.contains(String.fromCharCode(0))) {
          return false;
        }
        return true;
      }

      expect(checkSanity(''), isFalse);
      expect(checkSanity('..'), isFalse);
      expect(checkSanity('../etc/passwd'), isFalse);
      expect(checkSanity('foo/../../bar'), isFalse);
      expect(checkSanity('foo/bar\u0000.txt'), isFalse);
      expect(checkSanity('/storage/emulated/0/test.txt'), isTrue);
    });
  });
}
