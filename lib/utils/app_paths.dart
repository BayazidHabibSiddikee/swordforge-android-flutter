import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:permission_handler/permission_handler.dart';

export 'constants.dart' show AppPaths;

/// Handles all storage-related permissions for Android.
class StoragePermissions {
  static int? _cachedSdkInt;

  /// Returns the current Android SDK int, or null on non-Android / failure.
  static Future<int?> get sdkInt async {
    if (_cachedSdkInt != null) return _cachedSdkInt;
    if (!Platform.isAndroid) return null;
    try {
      final info = await DeviceInfoPlugin().androidInfo;
      _cachedSdkInt = info.version.sdkInt;
      return _cachedSdkInt;
    } catch (_) {
      return null;
    }
  }

  /// Allows setting mock SDK int in unit tests.
  @visibleForTesting
  static void setMockSdkInt(int? sdk) {
    _cachedSdkInt = sdk;
  }

  static bool _isAllowed(PermissionStatus status) =>
      status.isGranted || status.isLimited;

  /// Requests all required media/storage permissions.
  ///
  /// On Android 11+ (API 30+) full file access requires the special
  /// MANAGE_EXTERNAL_STORAGE permission which must be granted through the
  /// system "All files access" settings page — it cannot be requested with a
  /// normal runtime dialog. This method prompts that page when needed.
  ///
  /// On Android 13+ (API 33+) granular media permissions (photos, videos, audio)
  /// are requested if full file access is not granted.
  /// On Android <= 32 generic storage permission is requested.
  ///
  /// Returns true if storage or media access is available.
  static Future<bool> ensurePermissions() async {
    if (!Platform.isAndroid) return true;

    final apiLevel = await sdkInt ?? 33;

    // Android 13+ (API 33): notifications are a RUNTIME permission. Without
    // the grant, the audio_service media notification is silently dropped —
    // the user has no way to see or stop background audio from the shade.
    // Request it up front along with storage.
    if (apiLevel >= 33) {
      try {
        await Permission.notification.request();
      } catch (_) {}
    }

    // Android 11+: the app relies on MANAGE_EXTERNAL_STORAGE for arbitrary
    // file access. Try it first so the browser can read past scoped-storage
    // boundaries (Downloads, DCIM, external SD, etc.).
    final manage = await Permission.manageExternalStorage.status;
    if (manage.isGranted) return true;

    // Below API 30, fall back to legacy runtime permissions; on API 30+,
    // prompt "All files access" settings page.
    if (apiLevel >= 30) {
      final granted = await requestAllFilesAccess();
      if (granted) return true;
    }

    // Granular media permissions on Android 13+ (API 33+)
    if (apiLevel >= 33) {
      final statuses = await [
        Permission.photos,
        Permission.videos,
        Permission.audio,
      ].request();

      final photos = statuses[Permission.photos] ?? PermissionStatus.denied;
      final videos = statuses[Permission.videos] ?? PermissionStatus.denied;
      final audio = statuses[Permission.audio] ?? PermissionStatus.denied;

      debugPrint(
        'Granular media permissions (API $apiLevel): manage=$manage, '
        'photos=$photos, videos=$videos, audio=$audio',
      );

      return _isAllowed(photos) || _isAllowed(videos) || audio.isGranted;
    } else {
      // Android <= 32: legacy broad storage permission
      final storageStatus = await Permission.storage.request();
      debugPrint(
        'Storage permissions (API $apiLevel): manage=$manage, storage=$storageStatus',
      );
      return storageStatus.isGranted;
    }
  }

  /// Opens the system "All files access" page. Returns true once granted.
  static Future<bool> requestAllFilesAccess() async {
    try {
      final status = await Permission.manageExternalStorage.request();
      return status.isGranted || await _isAllFilesAccessGranted();
    } catch (_) {
      return await _isAllFilesAccessGranted();
    }
  }

  static Future<bool> _isAllFilesAccessGranted() async {
    final status = await Permission.manageExternalStorage.status;
    return status.isGranted;
  }

  /// Opens the app settings page or re-requests permissions.
  static Future<void> openStorageSettings() async {
    if (!Platform.isAndroid) return;

    final apiLevel = await sdkInt ?? 33;
    if (apiLevel >= 33) {
      final photosDenied = await Permission.photos.isPermanentlyDenied;
      final videosDenied = await Permission.videos.isPermanentlyDenied;
      final audioDenied = await Permission.audio.isPermanentlyDenied;

      if (photosDenied || videosDenied || audioDenied) {
        await openAppSettings();
      } else {
        await [
          Permission.photos,
          Permission.videos,
          Permission.audio,
        ].request();
      }
    } else {
      if (await Permission.storage.isPermanentlyDenied) {
        await openAppSettings();
      } else {
        await Permission.storage.request();
      }
    }
  }

  /// Returns whether storage or media permissions are currently granted.
  static Future<bool> isGranted() async {
    if (!Platform.isAndroid) return true;
    final manage = await Permission.manageExternalStorage.status;
    if (manage.isGranted) return true;

    final apiLevel = await sdkInt ?? 33;
    if (apiLevel >= 33) {
      final photos = await Permission.photos.status;
      final videos = await Permission.videos.status;
      final audio = await Permission.audio.status;

      return _isAllowed(photos) || _isAllowed(videos) || audio.isGranted;
    } else {
      final storage = await Permission.storage.status;
      return storage.isGranted;
    }
  }
}
