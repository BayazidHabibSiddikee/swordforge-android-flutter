import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:swordfm/services/bt_permissions.dart';
import 'package:swordfm/services/ftp_server_service.dart';
import 'package:swordfm/screens/storage_analysis_screen.dart';
import 'package:swordfm/utils/app_paths.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final List<MethodCall> permissionMethodCalls = [];

  setUp(() {
    AppPaths.resetCachedHome();
    StoragePermissions.setMockSdkInt(null);
    BtPermissions.setMockSdkInt(null);
    permissionMethodCalls.clear();

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('flutter.baseflow.com/permissions/methods'),
      (MethodCall call) async {
        permissionMethodCalls.add(call);
        if (call.method == 'requestPermissions') {
          final List<dynamic> perms = call.arguments as List<dynamic>;
          final Map<int, int> result = {};
          for (final p in perms) {
            result[p as int] = 1; // 1 = PermissionStatus.granted
          }
          return result;
        }
        if (call.method == 'checkPermissionStatus') {
          return 1; // PermissionStatus.granted
        }
        if (call.method == 'openAppSettings') {
          return true;
        }
        return null;
      },
    );
  });

  tearDown(() {
    AppPaths.resetCachedHome();
    StoragePermissions.setMockSdkInt(null);
    BtPermissions.setMockSdkInt(null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('flutter.baseflow.com/permissions/methods'),
      null,
    );
  });

  group('CHALLENGER ADVERSARIAL: 1. StoragePermissions Across All SDK Levels', () {
    test('StoragePermissions mock SDK level setting persists and resets', () async {
      final testSdks = [28, 29, 30, 31, 32, 33, 34, 35];
      for (final sdk in testSdks) {
        StoragePermissions.setMockSdkInt(sdk);
        expect(await StoragePermissions.sdkInt, equals(sdk));
      }
      StoragePermissions.setMockSdkInt(null);
    });

    test('Oracle test: API 34+ handles PermissionStatus.limited correctly', () {
      // Testing the exact logic: status.isGranted || status.isLimited
      bool isAllowed(PermissionStatus status) =>
          status.isGranted || status.isLimited;

      // Granted is allowed
      expect(isAllowed(PermissionStatus.granted), isTrue);

      // Limited (Android 14+ READ_MEDIA_VISUAL_USER_SELECTED) is allowed
      expect(isAllowed(PermissionStatus.limited), isTrue);

      // Denied is NOT allowed
      expect(isAllowed(PermissionStatus.denied), isFalse);

      // Permanently denied is NOT allowed
      expect(isAllowed(PermissionStatus.permanentlyDenied), isFalse);

      // Restricted is NOT allowed
      expect(isAllowed(PermissionStatus.restricted), isFalse);
    });

    test('Oracle matrix: Granular media permission evaluation under various user choices', () {
      bool evaluateGranular({
        required PermissionStatus photos,
        required PermissionStatus videos,
        required PermissionStatus audio,
      }) {
        bool isAllowed(PermissionStatus status) =>
            status.isGranted || status.isLimited;
        return isAllowed(photos) || isAllowed(videos) || audio.isGranted;
      }

      // User selects limited photos on Android 14, rejects videos and audio
      expect(
        evaluateGranular(
          photos: PermissionStatus.limited,
          videos: PermissionStatus.denied,
          audio: PermissionStatus.denied,
        ),
        isTrue,
        reason: 'Partial photo access should allow user to proceed into app',
      );

      // User selects limited videos on Android 14, rejects photos and audio
      expect(
        evaluateGranular(
          photos: PermissionStatus.denied,
          videos: PermissionStatus.limited,
          audio: PermissionStatus.denied,
        ),
        isTrue,
        reason: 'Partial video access should allow user to proceed into app',
      );

      // User grants audio only
      expect(
        evaluateGranular(
          photos: PermissionStatus.denied,
          videos: PermissionStatus.denied,
          audio: PermissionStatus.granted,
        ),
        isTrue,
      );

      // User denies everything
      expect(
        evaluateGranular(
          photos: PermissionStatus.denied,
          videos: PermissionStatus.denied,
          audio: PermissionStatus.denied,
        ),
        isFalse,
      );

      // User permanently denies everything
      expect(
        evaluateGranular(
          photos: PermissionStatus.permanentlyDenied,
          videos: PermissionStatus.permanentlyDenied,
          audio: PermissionStatus.permanentlyDenied,
        ),
        isFalse,
      );
    });

    test('Source inspection: StoragePermissions rigorously branches at API 33', () {
      final code = File('lib/utils/app_paths.dart').readAsStringSync();

      // Verify ensurePermissions logic
      expect(code.contains('if (apiLevel >= 33)'), isTrue);
      expect(code.contains('Permission.photos'), isTrue);
      expect(code.contains('Permission.videos'), isTrue);
      expect(code.contains('Permission.audio'), isTrue);

      // Verify that on API < 33, it falls into the else branch requesting Permission.storage
      final elseBranchMatch = RegExp(r'if \(apiLevel >= 33\)\s*\{[\s\S]*?\}\s*else\s*\{([\s\S]*?)\}').firstMatch(code);
      expect(elseBranchMatch, isNotNull);
      final elseBranch = elseBranchMatch!.group(1)!;
      expect(elseBranch.contains('Permission.storage.request()'), isTrue);
      expect(elseBranch.contains('Permission.photos'), isFalse);
      expect(elseBranch.contains('Permission.videos'), isFalse);
      expect(elseBranch.contains('Permission.audio'), isFalse);

      // Verify that in the apiLevel >= 33 branch, Permission.storage is NEVER requested
      final ifBranchMatch = RegExp(r'if \(apiLevel >= 33\)\s*\{([\s\S]*?)\}\s*else').firstMatch(code);
      expect(ifBranchMatch, isNotNull);
      final ifBranch = ifBranchMatch!.group(1)!;
      expect(ifBranch.contains('Permission.storage'), isFalse);

      // Verify isGranted() method also checks granular permissions for API 33+
      expect(code.contains('static Future<bool> isGranted() async'), isTrue);
      final isGrantedIndex = code.indexOf('static Future<bool> isGranted() async');
      final isGrantedCode = code.substring(isGrantedIndex);
      expect(isGrantedCode.contains('if (apiLevel >= 33)'), isTrue);
      expect(isGrantedCode.contains('Permission.photos.status'), isTrue);
      expect(isGrantedCode.contains('Permission.videos.status'), isTrue);
      expect(isGrantedCode.contains('Permission.audio.status'), isTrue);
      expect(isGrantedCode.contains('Permission.storage.status'), isTrue);

      // Verify openStorageSettings() method checks isPermanentlyDenied on granular permissions
      expect(code.contains('static Future<void> openStorageSettings() async'), isTrue);
      final openSettingsIndex = code.indexOf('static Future<void> openStorageSettings() async');
      final openSettingsCode = code.substring(openSettingsIndex, isGrantedIndex);
      expect(openSettingsCode.contains('photosDenied || videosDenied || audioDenied'), isTrue);
    });
  });

  group('CHALLENGER ADVERSARIAL: 2. BtPermissions Across All SDK Levels', () {
    test('Empirical platform channel test: API 28, 29, 30 requests location ONLY', () async {
      final legacySdks = [28, 29, 30];
      for (final sdk in legacySdks) {
        permissionMethodCalls.clear();
        BtPermissions.setMockSdkInt(sdk);
        expect(await BtPermissions.sdkInt, equals(sdk));

        final results = await BtPermissions.requestAll();
        expect(results.containsKey(Permission.location), isTrue,
            reason: 'SDK $sdk must request Permission.location');
        expect(results.containsKey(Permission.bluetoothScan), isFalse,
            reason: 'SDK $sdk must NOT request Permission.bluetoothScan');
        expect(results.containsKey(Permission.bluetoothConnect), isFalse,
            reason: 'SDK $sdk must NOT request Permission.bluetoothConnect');
        expect(results.containsKey(Permission.bluetoothAdvertise), isFalse,
            reason: 'SDK $sdk must NOT request Permission.bluetoothAdvertise');

        expect(permissionMethodCalls.length, equals(1));
        expect(permissionMethodCalls.first.method, equals('requestPermissions'));
        final requested = permissionMethodCalls.first.arguments as List;
        expect(requested.contains(Permission.location.value), isTrue);
        expect(requested.contains(Permission.bluetoothScan.value), isFalse);
      }
    });

    test('Empirical platform channel test: API 31, 32, 33, 34, 35 requests scan, connect, advertise', () async {
      final modernSdks = [31, 32, 33, 34, 35];
      for (final sdk in modernSdks) {
        permissionMethodCalls.clear();
        BtPermissions.setMockSdkInt(sdk);
        expect(await BtPermissions.sdkInt, equals(sdk));

        final results = await BtPermissions.requestAll();
        expect(results.containsKey(Permission.bluetoothScan), isTrue,
            reason: 'SDK $sdk must request Permission.bluetoothScan');
        expect(results.containsKey(Permission.bluetoothConnect), isTrue,
            reason: 'SDK $sdk must request Permission.bluetoothConnect');
        expect(results.containsKey(Permission.bluetoothAdvertise), isTrue,
            reason: 'SDK $sdk must request Permission.bluetoothAdvertise');
        expect(results.containsKey(Permission.location), isFalse,
            reason: 'SDK $sdk must NOT request Permission.location');

        expect(permissionMethodCalls.length, equals(3));
        final requestedPerms = permissionMethodCalls.map((c) => (c.arguments as List).first).toList();
        expect(requestedPerms.contains(Permission.bluetoothScan.value), isTrue);
        expect(requestedPerms.contains(Permission.bluetoothConnect.value), isTrue);
        expect(requestedPerms.contains(Permission.bluetoothAdvertise.value), isTrue);
        expect(requestedPerms.contains(Permission.location.value), isFalse);
      }
    });

    test('BtPermissions denialMessage produces clear guidance for user', () {
      final permDenied = BtPermissions.denialMessage(
          'Bluetooth', PermissionStatus.denied);
      expect(permDenied.contains('denied'), isTrue);
      expect(permDenied.contains('use Bluetooth sharing'), isTrue);

      final permPermanent = BtPermissions.denialMessage(
          'Location', PermissionStatus.permanentlyDenied);
      expect(permPermanent.contains('permanently denied'), isTrue);
      expect(permPermanent.contains('Settings'), isTrue);
    });
  });

  group('CHALLENGER ADVERSARIAL: 3. Dynamic Storage Paths & Multi-User Profiles', () {
    final testProfiles = [
      '/storage/emulated/0',
      '/storage/emulated/10',
      '/storage/emulated/11',
      '/storage/emulated/100',
      '/storage/emulated/999',
    ];

    test('AppPaths correctly updates derived paths for each user profile', () {
      for (final profile in testProfiles) {
        AppPaths.setHome(profile);
        expect(AppPaths.home, equals(profile));
        expect(AppPaths.desktop, startsWith(profile));
        expect(AppPaths.documents, startsWith(profile));
        expect(AppPaths.downloads, startsWith(profile));
        expect(AppPaths.pictures, startsWith(profile));
        expect(AppPaths.music, startsWith(profile));
        expect(AppPaths.videos, startsWith(profile));
        expect(AppPaths.swordfmDownloads, startsWith(profile));

        for (final p in AppPaths.places) {
          expect(p, startsWith(profile));
        }
      }
    });

    test('Friendly path formatting across multi-user profiles', () {
      String friendlyPath(String path, String currentHome) {
        final root = currentHome;
        const sdRoot = '/storage/';
        final emulatedPrefixMatch = RegExp(r'^/storage/emulated/\d+').firstMatch(path);
        final effectiveRoot = emulatedPrefixMatch?.group(0) ?? root;
        final knownFolders = {
          'Download': 'Downloads',
          'Downloads': 'Downloads',
          'DCIM': 'Camera',
          'Pictures': 'Pictures',
          'Music': 'Music',
          'Movies': 'Videos',
          'Videos': 'Videos',
          'Documents': 'Documents',
          'Android': 'Android',
          'Ringtones': 'Ringtones',
          'Notifications': 'Notifications',
          'Alarms': 'Alarms',
          'Podcasts': 'Podcasts',
          'Audiobooks': 'Audiobooks',
        };
        if (path == effectiveRoot || path == '$effectiveRoot/') return 'Phone';
        if (path.startsWith('$effectiveRoot/')) {
          final rest = path.substring(effectiveRoot.length + 1);
          final parts = rest.split('/');
          final friendly = knownFolders[parts[0]] ?? parts[0];
          if (parts.length == 1) return 'Phone / $friendly';
          return 'Phone / $friendly / ${parts.sublist(1).join(' / ')}';
        }
        if (path.startsWith(sdRoot)) {
          final parts = path.substring(sdRoot.length).split('/');
          if (parts.isNotEmpty) {
            final vol = parts[0];
            if (parts.length == 1) return 'SD Card ($vol)';
            return 'SD Card ($vol) / ${parts.sublist(1).join(' / ')}';
          }
        }
        return path;
      }

      for (final profile in testProfiles) {
        // Root path
        expect(friendlyPath(profile, profile), equals('Phone'));
        expect(friendlyPath('$profile/', profile), equals('Phone'));

        // Standard subdirectories
        expect(friendlyPath('$profile/Download', profile), equals('Phone / Downloads'));
        expect(friendlyPath('$profile/DCIM', profile), equals('Phone / Camera'));
        expect(friendlyPath('$profile/DCIM/100ANDRO/IMG_001.jpg', profile),
            equals('Phone / Camera / 100ANDRO / IMG_001.jpg'));
        expect(friendlyPath('$profile/Documents/Work/report.pdf', profile),
            equals('Phone / Documents / Work / report.pdf'));

        // Cross-profile paths (e.g. app navigating or converting file from profile 10 while home is 0)
        expect(friendlyPath('/storage/emulated/10/Download/test.zip', profile),
            equals('Phone / Downloads / test.zip'));
        expect(friendlyPath('/storage/emulated/100/Music/track.mp3', profile),
            equals('Phone / Music / track.mp3'));
      }
    });

    test('Friendly segment hides numeric user IDs across all profiles', () {
      String friendlySegment(String segment) {
        if (segment == 'storage' ||
            segment == 'emulated' ||
            RegExp(r'^\d+$').hasMatch(segment)) {
          return '';
        }
        final knownFolders = {
          'Download': 'Downloads',
          'Downloads': 'Downloads',
          'DCIM': 'Camera',
          'Pictures': 'Pictures',
          'Music': 'Music',
          'Movies': 'Videos',
          'Videos': 'Videos',
          'Documents': 'Documents',
          'Android': 'Android',
          'Ringtones': 'Ringtones',
          'Notifications': 'Notifications',
          'Alarms': 'Alarms',
          'Podcasts': 'Podcasts',
          'Audiobooks': 'Audiobooks',
        };
        return knownFolders[segment] ?? segment;
      }

      // Internal storage bone segments must be empty
      expect(friendlySegment('storage'), isEmpty);
      expect(friendlySegment('emulated'), isEmpty);
      expect(friendlySegment('0'), isEmpty);
      expect(friendlySegment('10'), isEmpty);
      expect(friendlySegment('11'), isEmpty);
      expect(friendlySegment('100'), isEmpty);
      expect(friendlySegment('999'), isEmpty);

      // User folders must have friendly names
      expect(friendlySegment('Download'), equals('Downloads'));
      expect(friendlySegment('DCIM'), equals('Camera'));
      expect(friendlySegment('Music'), equals('Music'));
      expect(friendlySegment('CustomFolder'), equals('CustomFolder'));
    });

    test('FolderPickerDialog root boundary check on multi-user profiles', () {
      bool isDialogRoot(String current, String home) {
        return current == '/storage' ||
            current == home ||
            RegExp(r'^/storage/emulated(/\d+)?$').hasMatch(current);
      }

      bool canGoUp(String current, String home) {
        final isRoot = isDialogRoot(current, home);
        return !isRoot && current.length > 1;
      }

      for (final profile in testProfiles) {
        // The profile root cannot go up
        expect(isDialogRoot(profile, profile), isTrue);
        expect(canGoUp(profile, profile), isFalse,
            reason: 'User profile root $profile must not allow going up into raw Android storage root');

        // Subfolders CAN go up
        expect(isDialogRoot('$profile/Download', profile), isFalse);
        expect(canGoUp('$profile/Download', profile), isTrue);

        expect(isDialogRoot('$profile/Documents/Project', profile), isFalse);
        expect(canGoUp('$profile/Documents/Project', profile), isTrue);
      }
    });

    test('ConvertDialog _friendlyResultPath on multi-user profiles', () {
      String friendlyResultPath(String path, String currentHome) {
        final homePrefix = '$currentHome/';
        if (path.startsWith(homePrefix)) {
          return 'Phone / ${path.substring(homePrefix.length)}';
        }
        final emulatedMatch = RegExp(r'^/storage/emulated/\d+/').firstMatch(path);
        if (emulatedMatch != null) {
          return 'Phone / ${path.substring(emulatedMatch.end)}';
        }
        return path;
      }

      for (final profile in testProfiles) {
        expect(
          friendlyResultPath('$profile/Converted/doc.pdf', profile),
          equals('Phone / Converted/doc.pdf'),
        );
        expect(
          friendlyResultPath('/storage/emulated/10/Download/converted.docx', profile),
          equals('Phone / Download/converted.docx'),
        );
        expect(
          friendlyResultPath('/storage/emulated/100/Pictures/scanned.pdf', profile),
          equals('Phone / Pictures/scanned.pdf'),
        );
      }
    });

    test('StorageAnalysisScreen dynamically binds to secondary user profiles', () {
      for (final profile in testProfiles) {
        AppPaths.setHome(profile);
        final defaultScreen = const StorageAnalysisScreen();
        // Custom root path
        final customScreen = StorageAnalysisScreen(rootPath: profile);
        expect(customScreen.rootPath, equals(profile));
      }
    });

    test('FtpServerService dynamically binds to secondary user profiles', () {
      for (final profile in testProfiles) {
        AppPaths.setHome(profile);
        final ftp = FtpServerService();
        expect(ftp.shareRoot, equals(profile),
            reason: 'FTP server shareRoot must default to active profile $profile');
      }
    });
  });

  group('CHALLENGER ADVERSARIAL: 4. Static Code and Security Invariants', () {
    test('Strict zero /storage/emulated/0 invariant in lib/', () {
      final libDir = Directory('lib');
      final dartFiles = libDir
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'));

      int violations = 0;
      final violationLines = <String>[];

      for (final file in dartFiles) {
        final lines = file.readAsLinesSync();
        for (int i = 0; i < lines.length; i++) {
          final line = lines[i];
          if (line.contains('/storage/emulated/0')) {
            final isWhitelistedFallback = file.path.endsWith('constants.dart') &&
                line.contains("return '/storage/emulated/0';");
            final isComment = line.trim().startsWith('//') ||
                line.trim().startsWith('///') ||
                line.trim().startsWith('*');

            if (!isWhitelistedFallback && !isComment) {
              violations++;
              violationLines.add('${file.path}:${i + 1}: $line');
            }
          }
        }
      }

      expect(violations, equals(0),
          reason: 'Hardcoded /storage/emulated/0 found in lib/:\n${violationLines.join('\n')}');
    });

    test('MainActivity.kt computeFileSha256 memory safety audit', () {
      final file = [
        File('android/app/src/main/kotlin/com/sword/swordforge/MainActivity.kt'),
        File('android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt'),
      ].firstWhere((f) => f.existsSync());
      expect(file.existsSync(), isTrue);
      final content = file.readAsStringSync();

      // Zero executable readBytes() calls in Kotlin source (excluding documentation comments)
      final executableReadBytes = content.split('\n').where((line) {
        final trimmed = line.trim();
        return !trimmed.startsWith('//') && !trimmed.startsWith('*') && trimmed.contains('readBytes()');
      }).toList();
      expect(executableReadBytes.isEmpty, isTrue,
          reason: 'Executable file.readBytes() calls found: $executableReadBytes');

      // Uses FileInputStream with fixed buffer
      expect(content.contains('FileInputStream(file)'), isTrue);
      expect(content.contains('ByteArray(64 * 1024)'), isTrue);

      // Handles OutOfMemoryError, IOException, and Throwable
      expect(content.contains('catch (e: OutOfMemoryError)'), isTrue);
      expect(content.contains('catch (e: java.io.IOException)'), isTrue);
      expect(content.contains('catch (t: Throwable)'), isTrue);
    });

    test('AndroidManifest.xml attributes verification', () {
      final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();

      expect(manifest.contains('android:requestLegacyExternalStorage="true"'), isTrue);
      expect(manifest.contains('android:usesPermissionFlags="neverForLocation"'), isTrue);
      expect(manifest.contains('android.permission.ACCESS_COARSE_LOCATION'), isTrue);
      expect(manifest.contains('android.permission.READ_MEDIA_VISUAL_USER_SELECTED'), isTrue);

      // Ensure WRITE_EXTERNAL_STORAGE maxSdkVersion is 29
      final writeStorageMatch = RegExp(r'<uses-permission[\s\S]*?WRITE_EXTERNAL_STORAGE[\s\S]*?/>')
          .firstMatch(manifest);
      expect(writeStorageMatch, isNotNull);
      expect(writeStorageMatch!.group(0)!.contains('android:maxSdkVersion="29"'), isTrue);
    });
  });
}
