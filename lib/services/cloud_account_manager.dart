import 'package:flutter/foundation.dart';
import 'google_drive_service.dart';
import 'dropbox_service.dart';
import 'opendrive_service.dart';
import '../screens/cloud_browser_screen.dart' show CloudProvider;

class CloudAccount {
  final CloudProvider provider;
  final String id;
  final String title;
  final String subtitle;
  final bool isConnected;

  CloudAccount({
    required this.provider,
    required this.id,
    required this.title,
    required this.subtitle,
    required this.isConnected,
  });
}

class CloudAccountManager extends ChangeNotifier {
  static final CloudAccountManager _instance = CloudAccountManager._internal();
  factory CloudAccountManager() => _instance;
  CloudAccountManager._internal();

  final _gDrive = GoogleDriveService();
  final _dropbox = DropboxService();
  final _openDrive = OpenDriveService();

  List<CloudAccount> getAccounts() {
    return [
      CloudAccount(
        provider: CloudProvider.googleDrive,
        id: 'cloud_gdrive',
        title: 'Google Drive',
        subtitle: _gDrive.isConnected 
            ? (_gDrive.userEmail ?? _gDrive.userName ?? 'Connected') 
            : 'Disconnected',
        isConnected: _gDrive.isConnected,
      ),
      CloudAccount(
        provider: CloudProvider.dropbox,
        id: 'cloud_dropbox',
        title: 'Dropbox',
        subtitle: _dropbox.isConnected 
            ? (_dropbox.accountEmail ?? _dropbox.accountName ?? 'Connected') 
            : 'Disconnected',
        isConnected: _dropbox.isConnected,
      ),
      CloudAccount(
        provider: CloudProvider.openDrive,
        id: 'cloud_opendrive',
        title: 'OpenDrive',
        subtitle: _openDrive.isConnected ? 'Connected' : 'Disconnected',
        isConnected: _openDrive.isConnected,
      ),
    ];
  }
}
