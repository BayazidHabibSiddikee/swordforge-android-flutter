import 'package:flutter/material.dart';
import '../utils/constants.dart';
import '../screens/cloud_browser_screen.dart';
import '../screens/unified_network_screen.dart';
import '../services/device_service.dart';

class StorageSwitcher {
  static void show(
    BuildContext context, {
    required String currentPath,
    required List<StorageVolume>? volumes,
    required void Function(String path) onPathSelected,
  }) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) {
        return Material(
          color: Colors.transparent,
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
                      child: Text(
                        'Local Storage',
                        style: TextStyle(
                          color: Theme.of(ctx).colorScheme.primary,
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 1.2,
                        ),
                      ),
                    ),
                    ListTile(
                      leading: const Icon(Icons.smartphone),
                      title: const Text('Phone'),
                      subtitle: const Text('Internal storage'),
                      onTap: () {
                        Navigator.of(ctx).pop();
                        onPathSelected(AppPaths.home);
                      },
                    ),
                    if (volumes != null)
                      ...volumes.where((v) => v.isRemovable).map(
                        (vol) => ListTile(
                          leading: const Icon(Icons.sd_storage),
                          title: Text(vol.label.isNotEmpty ? vol.label : 'SD Card'),
                          subtitle: Text(vol.path),
                          onTap: () {
                            Navigator.of(ctx).pop();
                            onPathSelected(vol.path);
                          },
                        ),
                      ),
                    const Divider(height: 1),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
                      child: Text(
                        'Network & Cloud',
                        style: TextStyle(
                          color: Theme.of(ctx).colorScheme.primary,
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 1.2,
                        ),
                      ),
                    ),
                    ListTile(
                      leading: const Icon(Icons.wifi, color: Color(0xFF98C379)),
                      title: const Text('Network (LAN & Servers)'),
                      onTap: () {
                        Navigator.of(ctx).pop();
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const UnifiedNetworkScreen(),
                          ),
                        );
                      },
                    ),
                    ListTile(
                      leading: const Icon(Icons.cloud, color: Color(0xFF56B6C2)),
                      title: const Text('Google Drive'),
                      onTap: () {
                        Navigator.of(ctx).pop();
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const CloudBrowserScreen(
                              
                            ),
                          ),
                        );
                      },
                    ),
                    ListTile(
                      leading: const Icon(Icons.storage, color: Color(0xFF56B6C2)),
                      title: const Text('Dropbox'),
                      onTap: () {
                        Navigator.of(ctx).pop();
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const CloudBrowserScreen(
                              
                            ),
                          ),
                        );
                      },
                    ),
                    ListTile(
                      leading: const Icon(Icons.cloud_sync, color: Color(0xFF56B6C2)),
                      title: const Text('OpenDrive'),
                      onTap: () {
                        Navigator.of(ctx).pop();
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const CloudBrowserScreen(
                              
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
