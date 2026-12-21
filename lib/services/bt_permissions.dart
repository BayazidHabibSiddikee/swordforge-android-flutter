import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:permission_handler/permission_handler.dart';

/// Handles runtime Bluetooth permissions across Android versions:
/// - Android 12+ (API 31+): BLUETOOTH_SCAN, BLUETOOTH_CONNECT, BLUETOOTH_ADVERTISE.
/// - Android 9, 10, 11 (API ≤ 30): ACCESS_FINE_LOCATION / ACCESS_COARSE_LOCATION
///   (required for Bluetooth discovery; BLUETOOTH & BLUETOOTH_ADMIN are install-time).
class BtPermissions {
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

  /// Requests all required BT permissions and returns true if granted.
  static Future<bool> ensurePermissions() async {
    if (!Platform.isAndroid) return true;
    final sdk = await sdkInt ?? 31;
    try {
      if (sdk >= 31) {
        final scanStatus = await Permission.bluetoothScan.request();
        final connectStatus = await Permission.bluetoothConnect.request();
        final advertiseStatus = await Permission.bluetoothAdvertise.request();
        return scanStatus.isGranted &&
            connectStatus.isGranted &&
            advertiseStatus.isGranted;
      } else {
        // Android <= 11 (API <= 30):
        // Bluetooth discovery/scanning requires runtime location permission.
        final locStatus = await Permission.location.request();
        return locStatus.isGranted ||
            await Permission.locationWhenInUse.isGranted;
      }
    } catch (_) {
      return false;
    }
  }

  /// Returns whether all Bluetooth permissions are currently granted.
  static Future<bool> areGranted() async {
    if (!Platform.isAndroid) return true;
    final sdk = await sdkInt ?? 31;
    if (sdk >= 31) {
      final scan = await Permission.bluetoothScan.status;
      final connect = await Permission.bluetoothConnect.status;
      final advertise = await Permission.bluetoothAdvertise.status;
      return scan.isGranted && connect.isGranted && advertise.isGranted;
    } else {
      return await Permission.location.isGranted ||
          await Permission.locationWhenInUse.isGranted;
    }
  }

  /// Requests each permission individually and reports which are granted.
  static Future<Map<Permission, PermissionStatus>> requestAll() async {
    final sdk = await sdkInt ?? 31;
    if (sdk >= 31) {
      return {
        Permission.bluetoothScan: await Permission.bluetoothScan.request(),
        Permission.bluetoothConnect: await Permission.bluetoothConnect
            .request(),
        Permission.bluetoothAdvertise: await Permission.bluetoothAdvertise
            .request(),
      };
    } else {
      final locStatus = await Permission.location.request();
      return {Permission.location: locStatus};
    }
  }

  /// Opens the system settings so the user can grant BT permissions manually.
  static Future<void> openSettings() async => openAppSettings();

  /// Human-readable reason to show the user when permissions are denied.
  static String denialMessage(String perm, PermissionStatus status) {
    if (status.isPermanentlyDenied) {
      return '$perm was permanently denied. Please enable it in Settings.';
    }
    return '$perm was denied. Please allow it to use Bluetooth sharing.';
  }
}
