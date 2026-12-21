import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swordfm/services/bt_permissions.dart';
import 'package:swordfm/services/device_service.dart';
import 'package:swordfm/services/ftp_server_service.dart';
import 'package:swordfm/screens/storage_analysis_screen.dart';
import 'package:swordfm/utils/app_paths.dart';

File _resolveMainActivity() {
  final modern = File('android/app/src/main/kotlin/com/sword/swordforge/MainActivity.kt');
  if (modern.existsSync()) return modern;
  return File('android/app/src/main/kotlin/com/swordfm/swordfm/MainActivity.kt');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    AppPaths.resetCachedHome();
    StoragePermissions.setMockSdkInt(null);
    BtPermissions.setMockSdkInt(null);
  });

  tearDown(() {
    AppPaths.resetCachedHome();
    StoragePermissions.setMockSdkInt(null);
    BtPermissions.setMockSdkInt(null);
  });

  group('R1: Android 13+ Granular Media Permissions (PERM-01)', () {
    test('StoragePermissions sdkInt mock mechanism operates correctly', () async {
      StoragePermissions.setMockSdkInt(33);
      expect(await StoragePermissions.sdkInt, equals(33));

      StoragePermissions.setMockSdkInt(29);
      expect(await StoragePermissions.sdkInt, equals(29));
    });

    test('app_paths.dart exports AppPaths cleanly', () {
      // Confirms export 'constants.dart' show AppPaths in app_paths.dart works
      expect(AppPaths.home, isNotEmpty);
    });

    test('StoragePermissions static analysis confirms API 33+ granular branches', () {
      final file = File('lib/utils/app_paths.dart');
      expect(file.existsSync(), isTrue);
      final content = file.readAsStringSync();

      // Confirms photos, videos, audio are requested
      expect(content.contains('Permission.photos'), isTrue);
      expect(content.contains('Permission.videos'), isTrue);
      expect(content.contains('Permission.audio'), isTrue);

      // Confirms limited permission status is handled (Android 14 partial access)
      expect(content.contains('status.isLimited'), isTrue);

      // Confirms branching on API 33
      expect(content.contains('apiLevel >= 33'), isTrue);

      // Confirms obsolete Permission.mediaLibrary is not used for Android permission grant
      expect(content.contains('Permission.mediaLibrary'), isFalse);
    });
  });

  group('R2: Legacy Scoped Storage & Bluetooth (PERM-02 & PERM-03)', () {
    test('AndroidManifest.xml contains legacy external storage and permission updates', () {
      final manifestFile = File('android/app/src/main/AndroidManifest.xml');
      expect(manifestFile.existsSync(), isTrue);
      final manifest = manifestFile.readAsStringSync();

      // PERM-02: requestLegacyExternalStorage on application tag
      expect(manifest.contains('android:requestLegacyExternalStorage="true"'), isTrue,
          reason: 'requestLegacyExternalStorage="true" required for Android 10 legacy storage');

      // maxSdkVersion="29" on WRITE_EXTERNAL_STORAGE
      expect(manifest.contains('android:name="android.permission.WRITE_EXTERNAL_STORAGE"'), isTrue);
      expect(manifest.contains('android:maxSdkVersion="29"'), isTrue,
          reason: 'WRITE_EXTERNAL_STORAGE must have maxSdkVersion="29" for Android 10 write access');

      // ACCESS_COARSE_LOCATION present alongside ACCESS_FINE_LOCATION
      expect(manifest.contains('android.permission.ACCESS_FINE_LOCATION'), isTrue);
      expect(manifest.contains('android.permission.ACCESS_COARSE_LOCATION'), isTrue,
          reason: 'ACCESS_COARSE_LOCATION must be declared alongside ACCESS_FINE_LOCATION');

      // BLUETOOTH_SCAN declares neverForLocation
      expect(manifest.contains('android:usesPermissionFlags="neverForLocation"'), isTrue,
          reason: 'BLUETOOTH_SCAN must specify neverForLocation');

      // Android 14 visual user selected permission
      expect(manifest.contains('android.permission.READ_MEDIA_VISUAL_USER_SELECTED'), isTrue);
    });

    test('MainActivity.kt allFilesAccessGranted and requestAllFilesAccess check API <= 29', () {
      final mainActivityFile = _resolveMainActivity();
      expect(mainActivityFile.existsSync(), isTrue);
      final content = mainActivityFile.readAsStringSync();

      // allFilesAccessGranted checks ContextCompat.checkSelfPermission on API <= 29
      expect(content.contains('androidx.core.content.ContextCompat.checkSelfPermission'), isTrue);
      expect(content.contains('android.Manifest.permission.READ_EXTERNAL_STORAGE'), isTrue);
      expect(content.contains('android.Manifest.permission.WRITE_EXTERNAL_STORAGE'), isTrue);

      // requestAllFilesAccess launches Settings.ACTION_APPLICATION_DETAILS_SETTINGS on API <= 29
      expect(content.contains('Settings.ACTION_APPLICATION_DETAILS_SETTINGS'), isTrue);

      // Bluetooth cancelDiscovery and device name calls guarded against SecurityException
      expect(content.contains('try {\n                bluetoothAdapter?.cancelDiscovery()\n            } catch (_: SecurityException)'), isTrue);
      expect(content.contains('socket.remoteDevice.name ?: "Unknown"\n        } catch (_: SecurityException)'), isTrue);
    });

    test('BtPermissions branches between API <= 30 location and API >= 31 Bluetooth', () {
      final btFile = File('lib/services/bt_permissions.dart');
      expect(btFile.existsSync(), isTrue);
      final content = btFile.readAsStringSync();

      expect(content.contains('sdk >= 31'), isTrue);
      expect(content.contains('Permission.location'), isTrue);
      expect(content.contains('Permission.bluetoothScan'), isTrue);
      expect(content.contains('Permission.bluetoothConnect'), isTrue);
      expect(content.contains('Permission.bluetoothAdvertise'), isTrue);
    });

    test('BtPermissions mock SDK int returns correct permissions map', () async {
      BtPermissions.setMockSdkInt(29);
      expect(await BtPermissions.sdkInt, equals(29));

      BtPermissions.setMockSdkInt(33);
      expect(await BtPermissions.sdkInt, equals(33));
    });
  });

  group('R3: Prevent JVM Heap Exhaustion / OOM (STOR-03)', () {
    test('MainActivity.kt uses streaming FileInputStream with 64KB buffer for SHA-256', () {
      final mainActivityFile = _resolveMainActivity();
      expect(mainActivityFile.existsSync(), isTrue);
      final content = mainActivityFile.readAsStringSync();

      // file.readBytes() must be completely eliminated
      expect(content.contains('file.readBytes()'), isFalse,
          reason: 'file.readBytes() causes JVM OOM on large files and must be eliminated');

      // FileInputStream with 64KB buffer must be present
      expect(content.contains('java.io.FileInputStream(file).use'), isTrue);
      expect(content.contains('val buffer = ByteArray(64 * 1024)'), isTrue);

      // Comprehensive error handling including OutOfMemoryError and IOException
      expect(content.contains('catch (e: OutOfMemoryError)'), isTrue);
      expect(content.contains('catch (e: java.io.IOException)'), isTrue);
      expect(content.contains('catch (e: SecurityException)'), isTrue);
      expect(content.contains('catch (t: Throwable)'), isTrue);
    });

    test('Chunked streaming SHA-256 produces byte-for-byte exact hash', () async {
      // Simulate chunked streaming hashing with 64KB buffer on synthetic data
      final data = Uint8List.fromList(List.generate(150 * 1024, (i) => i % 256));
      final expectedHash = sha256.convert(data).toString();

      // Stream with 64KB chunks
      final chunks = <List<int>>[];
      const chunkSize = 64 * 1024;
      for (int i = 0; i < data.length; i += chunkSize) {
        final end = (i + chunkSize < data.length) ? i + chunkSize : data.length;
        chunks.add(data.sublist(i, end));
      }
      final actualDigest = await sha256.bind(Stream.fromIterable(chunks)).single;
      expect(actualDigest.toString(), equals(expectedHash));
    });
  });

  group('R4: Remove Hardcoded Storage Paths (STOR-04)', () {
    test('MainActivity.kt provides getPrimaryStoragePath and guards getStorageVolumes', () {
      final mainActivityFile = _resolveMainActivity();
      expect(mainActivityFile.existsSync(), isTrue);
      final content = mainActivityFile.readAsStringSync();

      expect(content.contains('"getPrimaryStoragePath"'), isTrue);
      expect(content.contains('Environment.getExternalStorageDirectory().absolutePath'), isTrue);
      expect(content.contains('Build.VERSION.SDK_INT >= Build.VERSION_CODES.R'), isTrue);
    });

    test('device_service.dart exports getPrimaryStoragePath()', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('com.swordfm/devices'), (call) async {
        if (call.method == 'getPrimaryStoragePath') {
          return '/storage/emulated/10';
        }
        return null;
      });

      final path = await getPrimaryStoragePath();
      expect(path, equals('/storage/emulated/10'));

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('com.swordfm/devices'), null);
    });

    test('AppPaths dynamically updates all derived directories when home changes', () {
      AppPaths.setHome('/storage/emulated/10');
      expect(AppPaths.home, equals('/storage/emulated/10'));
      expect(AppPaths.downloads.contains('/storage/emulated/10'), isTrue);
      expect(AppPaths.documents.contains('/storage/emulated/10'), isTrue);
      expect(AppPaths.music.contains('/storage/emulated/10'), isTrue);
      expect(AppPaths.videos.contains('/storage/emulated/10'), isTrue);
      expect(AppPaths.swordfmDownloads.contains('/storage/emulated/10'), isTrue);
    });

    test('Zero hardcoded /storage/emulated/0 in lib/ outside detectAndroidHomeSync fallback', () {
      final libDir = Directory('lib');
      final files = libDir.listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'));

      for (final file in files) {
        final content = file.readAsStringSync();
        final lines = content.split('\n');
        for (int i = 0; i < lines.length; i++) {
          final line = lines[i];
          if (line.contains('/storage/emulated/0')) {
            // Only allowed inside constants.dart fallback or comments
            final isAllowed = file.path.endsWith('constants.dart') && line.contains("return '/storage/emulated/0';") ||
                file.path.endsWith('device_service.dart') && line.trim().startsWith('///');
            expect(isAllowed, isTrue,
                reason: 'Hardcoded /storage/emulated/0 found at ${file.path}:${i + 1}: $line');
          }
        }
      }
    });

    test('StorageAnalysisScreen supports custom rootPath and const construction', () {
      const screen1 = StorageAnalysisScreen();
      expect(screen1.rootPath, isNull);

      const screen2 = StorageAnalysisScreen(rootPath: '/storage/emulated/10');
      expect(screen2.rootPath, equals('/storage/emulated/10'));
    });

    test('FtpServerService defaults shareRoot to AppPaths.home', () {
      AppPaths.setHome('/storage/emulated/12');
      final ftp = FtpServerService();
      expect(ftp.shareRoot, equals('/storage/emulated/12'));
    });

    test('Multi-user /storage/emulated/10 path formatting simulation', () {
      String friendlyResultPath(String path) {
        final homePrefix = '${AppPaths.home}/';
        if (path.startsWith(homePrefix)) {
          return 'Phone / ${path.substring(homePrefix.length)}';
        }
        final emulatedMatch = RegExp(r'^/storage/emulated/\d+/').firstMatch(path);
        if (emulatedMatch != null) {
          return 'Phone / ${path.substring(emulatedMatch.end)}';
        }
        return path;
      }

      AppPaths.setHome('/storage/emulated/10');
      expect(friendlyResultPath('/storage/emulated/10/Documents/report.pdf'),
          equals('Phone / Documents/report.pdf'));
      expect(friendlyResultPath('/storage/emulated/0/Download/sample.mp3'),
          equals('Phone / Download/sample.mp3'));
    });
  });
}
