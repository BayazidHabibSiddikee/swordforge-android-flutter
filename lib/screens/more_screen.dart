import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart' as fa;
import 'package:url_launcher/url_launcher.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../theme/theme.dart';
import '../theme/app_colors.dart';
import '../utils/file_utils.dart';
import '../services/auth_service.dart';
import '../services/donation_service.dart';
import '../widgets/file_browser.dart'
    show
        ViewMode,
        viewModeNotifier,
        savePersistedViewMode,
        showHiddenNotifier,
        savePersistedShowHidden,
        rootModeNotifier,
        savePersistedRootMode,
        SortOption,
        sortOptionNotifier,
        loadPersistedSortOption,
        savePersistedSortOption,
        loadPersistedLanPort,
        savePersistedLanPort,
        loadPersistedBluetoothAutoConnect,
        savePersistedBluetoothAutoConnect;
import 'privacy_policy_screen.dart';
import 'auth_screen.dart';
import 'help_screen.dart';
import 'earn_points_screen.dart';
import '../services/points_service.dart';
import '../services/ad_manager.dart';
import '../screens/cloud_browser_screen.dart';
import '../screens/network_screen.dart';
import '../screens/lan_screen.dart';
import '../widgets/sf_buttons.dart';

class MoreScreen extends StatefulWidget {
  final VoidCallback? onOpenDrawer;

  const MoreScreen({super.key, this.onOpenDrawer});

  @override
  State<MoreScreen> createState() => _MoreScreenState();
}

class _MoreScreenState extends State<MoreScreen> {
  String? _email;
  bool? _emailVerified;
  String? _authError;
  bool _loading = true;
  String _sortBy = 'Name';
  bool _bluetoothAutoConnect = false;
  int _lanPort = 8080;
  int _trashAutoEmpty = 0;
  bool _deleteConfirmation = true;
  bool _autoThemeEnabled = false;
  int _autoThemeStartHour = 19;
  int _autoThemeStartMinute = 0;
  int _autoThemeEndHour = 7;
  int _autoThemeEndMinute = 0;

  @override
  void initState() {
    super.initState();
    _refreshAccount();
    _loadTrashAutoEmpty();
    _loadDeleteConfirmation();
    _loadAutoThemeSettings();
    _loadConnectionAndSortSettings();
  }

  Future<void> _loadConnectionAndSortSettings() async {
    final lanPort = await loadPersistedLanPort();
    final btAuto = await loadPersistedBluetoothAutoConnect();
    await loadPersistedSortOption();
    final sortName = sortOptionNotifier.value.name[0].toUpperCase() +
        sortOptionNotifier.value.name.substring(1);
    if (mounted) {
      setState(() {
        _lanPort = lanPort;
        _bluetoothAutoConnect = btAuto;
        _sortBy = sortName;
      });
    }
  }

  Future<void> _loadDeleteConfirmation() async {
    final value = await FileUtils.loadDeleteConfirmation();
    if (mounted) setState(() => _deleteConfirmation = value);
  }

  Future<void> _loadTrashAutoEmpty() async {
    final policy = await FileUtils.loadTrashAutoEmpty();
    if (mounted) setState(() => _trashAutoEmpty = policy);
  }

  Future<void> _loadAutoThemeSettings() async {
    final (enabled, startH, startM, endH, endM) = await loadAutoThemeSettings();
    if (mounted) {
      setState(() {
        _autoThemeEnabled = enabled;
        _autoThemeStartHour = startH;
        _autoThemeStartMinute = startM;
        _autoThemeEndHour = endH;
        _autoThemeEndMinute = endM;
      });
    }
  }

  Future<void> _refreshAccount() async {
    final auth = AuthService();
    fa.User? user;
    String? authError;
    try {
      if (!auth.isFirebaseAvailable) {
        final initErr = AuthService.initializationError ?? '';
        if (initErr.contains('no-app')) {
          authError = 'Firebase uninitialized (offline / test mode)';
        } else if (initErr.isNotEmpty) {
          authError = 'Firebase configuration error: $initErr';
        } else {
          authError = 'Account service unavailable (offline)';
        }
      } else {
        user = auth.currentUser;
      }
    } catch (e) {
      authError = 'Authentication error: $e';
    }
    if (mounted) {
      setState(() {
        _email = user?.email;
        _emailVerified = user?.emailVerified;
        _authError = authError;
        _loading = false;
      });
    }
  }

  Future<void> _handleSignOut() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: OneDarkColors.bg,
        title: Text('Sign Out', style: TextStyle(color: OneDarkColors.fg)),
        content: Text(
          'Are you sure you want to sign out?',
          style: TextStyle(color: OneDarkColors.fgDim),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            style: FilledButton.styleFrom(
              foregroundColor: OneDarkColors.red,
              backgroundColor: OneDarkColors.red.withValues(alpha: 0.15),
            ),
            child: const Text('Sign Out'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await AuthService().signOut();
      if (!mounted) return;
      setState(() {
        _email = null;
        _emailVerified = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Signed out'),
          backgroundColor: OneDarkColors.green,
        ),
      );
    }
  }

  Widget _sectionTitle(String title) {
    return Padding(
      padding: const EdgeInsets.only(top: 24, bottom: 8, left: 16, right: 16),
      child: Text(
        title.toUpperCase(),
        style: TextStyle(
          color: context.appCyan,
          fontSize: 11,
          fontWeight: FontWeight.bold,
          letterSpacing: 1.4,
        ),
      ),
    );
  }

  Widget _settingTile({
    required IconData icon,
    required String title,
    Color? iconColor,
    String? subtitle,
    Widget? trailing,
    VoidCallback? onTap,
    EdgeInsetsGeometry? contentPadding,
  }) {
    return ListTile(
      contentPadding: contentPadding ?? const EdgeInsets.symmetric(horizontal: 16),
      leading: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: (iconColor ?? OneDarkColors.cyan).withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(icon, color: iconColor ?? OneDarkColors.cyan, size: 20),
      ),
      title: Text(title, style: TextStyle(color: OneDarkColors.fg, fontWeight: FontWeight.w500)),
      subtitle: subtitle != null
          ? Text(subtitle, style: TextStyle(color: OneDarkColors.fgDim, fontSize: 12))
          : null,
      trailing: trailing,
      onTap: onTap,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.appBg,
      appBar: AppBar(
        title: const Text('More'),
        backgroundColor: context.appBg,
        foregroundColor: context.appFg,
        elevation: 0,
        leading: Navigator.of(context).canPop()
            ? IconButton(
                icon: Icon(Icons.arrow_back, color: context.appFg),
                onPressed: () => Navigator.of(context).pop(),
              )
            : IconButton(
                icon: Icon(Icons.menu, color: context.appFg),
                onPressed: widget.onOpenDrawer ?? () => Scaffold.of(context).openDrawer(),
              ),
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          // ── Group 1: Account ──────────────────────────────────────────────
          _sectionTitle('Account'),
          if (_loading)
            _settingTile(
              icon: Icons.person_outline,
              title: 'Loading…',
            )
          else if (_email != null) ...[
            _settingTile(
              icon: Icons.person,
              title: _email!,
              subtitle: _emailVerified == true ? 'Email verified' : 'Tap to verify email',
              iconColor: _emailVerified == true ? OneDarkColors.green : OneDarkColors.amber,
              onTap: _emailVerified == false
                  ? () async {
                      final messenger = ScaffoldMessenger.of(context);
                      await AuthService().sendEmailVerification();
                      messenger.showSnackBar(
                        SnackBar(
                          content: const Text('Verification email sent'),
                          backgroundColor: OneDarkColors.green,
                        ),
                      );
                    }
                  : null,
            ),
            _settingTile(
              icon: Icons.logout,
              iconColor: OneDarkColors.red,
              title: 'Sign Out',
              subtitle: 'Disconnect your account from this device',
              onTap: _handleSignOut,
            ),
          ] else ...[
            _settingTile(
              icon: _authError != null ? Icons.cloud_off : Icons.person_outline,
              iconColor: _authError != null ? OneDarkColors.amber : OneDarkColors.cyan,
              title: 'Sign In',
              subtitle: _authError != null
                  ? 'Account service unavailable (offline/unconfigured)'
                  : 'Use email/password to sync cloud accounts',
              trailing: Icon(Icons.chevron_right, color: OneDarkColors.fgDim, size: 18),
              onTap: () async {
                final result = await Navigator.push<bool>(
                  context,
                  MaterialPageRoute<bool>(builder: (_) => const AuthScreen()),
                );
                if (result == true && mounted) {
                  _refreshAccount();
                }
              },
            ),
            if (_authError != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Text(
                  'Note: Firebase authentication service is currently unconfigured or offline.',
                  style: TextStyle(color: OneDarkColors.amber, fontSize: 11),
                ),
              ),
          ],

          // ── Group 2: Rewards ──────────────────────────────────────────────
          _sectionTitle('Rewards'),
          _settingTile(
            icon: Icons.stars,
            iconColor: const Color(0xFFE5C07B), // Amber/gold
            title: 'Earn Points',
            subtitle: 'Daily login grants, bonuses, and rewards',
            trailing: Icon(Icons.chevron_right, color: OneDarkColors.fgDim, size: 18),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute<void>(builder: (_) => const EarnPointsScreen()),
            ),
          ),
          _settingTile(
            icon: Icons.favorite,
            iconColor: OneDarkColors.red,
            title: 'Support Development',
            subtitle: 'Donate to support development and earn +10,000 points',
            trailing: Icon(Icons.chevron_right, color: OneDarkColors.fgDim, size: 18),
            onTap: () => DonationService.showDonateDialog(context),
          ),

          // ── Group 3: Preferences ──────────────────────────────────────────
          _sectionTitle('Preferences'),
          ValueListenableBuilder<int>(
            valueListenable: themeNotifier,
            builder: (context, _, _) => _settingTile(
              icon: isDarkTheme ? Icons.dark_mode : Icons.light_mode,
              iconColor: OneDarkColors.cyan,
              title: 'Theme',
              subtitle: isDarkTheme ? 'One Dark (Default)' : 'Cream Light',
              trailing: Icon(Icons.chevron_right, color: OneDarkColors.fgDim, size: 18),
              onTap: () async {
                final newMode = isDarkTheme ? 'light' : 'dark';
                await saveThemeMode(newMode);
                try {
                  final prefs = await SharedPreferences.getInstance();
                  await prefs.setBool('auto_theme_manual_override', true);
                } catch (_) {}
                themeNotifier.value++;
              },
            ),
          ),
          ValueListenableBuilder<ViewMode>(
            valueListenable: viewModeNotifier,
            builder: (context, viewMode, _) {
              return _settingTile(
                icon: Icons.grid_view,
                iconColor: OneDarkColors.cyan,
                title: 'Default View',
                subtitle: viewMode == ViewMode.grid ? 'Grid' : 'Details',
                trailing: PopupMenuButton<ViewMode>(
                  initialValue: viewMode,
                  onSelected: (v) {
                    if (v != viewMode) savePersistedViewMode(v);
                  },
                  icon: Icon(Icons.arrow_drop_down, color: OneDarkColors.fgDim),
                  itemBuilder: (context) => const [
                    PopupMenuItem(value: ViewMode.details, child: Text('Details')),
                    PopupMenuItem(value: ViewMode.grid, child: Text('Grid')),
                  ],
                ),
              );
            },
          ),
          _settingTile(
            icon: Icons.schedule,
            iconColor: OneDarkColors.cyan,
            title: 'Night Mode Schedule',
            subtitle: _autoThemeEnabled
                ? '${_autoThemeStartHour.toString().padLeft(2, '0')}:${_autoThemeStartMinute.toString().padLeft(2, '0')} \u2013 ${_autoThemeEndHour.toString().padLeft(2, '0')}:${_autoThemeEndMinute.toString().padLeft(2, '0')}'
                : 'Disabled',
            trailing: SfGlowSwitch(
              value: _autoThemeEnabled,
              onChanged: (v) async {
                setState(() => _autoThemeEnabled = v);
                await saveAutoThemeSettings(
                  enabled: v,
                  startHour: _autoThemeStartHour,
                  startMinute: _autoThemeStartMinute,
                  endHour: _autoThemeEndHour,
                  endMinute: _autoThemeEndMinute,
                );
                if (v) await checkAutoTheme();
              },
            ),
          ),
          if (_autoThemeEnabled) ...[
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 72),
              dense: true,
              title: Text('Dark starts at', style: TextStyle(color: OneDarkColors.fgDim, fontSize: 13)),
              trailing: TextButton(
                onPressed: () async {
                  final picked = await showTimePicker(
                    context: context,
                    initialTime: TimeOfDay(hour: _autoThemeStartHour, minute: _autoThemeStartMinute),
                  );
                  if (picked != null) {
                    if (!mounted) return;
                    setState(() {
                      _autoThemeStartHour = picked.hour;
                      _autoThemeStartMinute = picked.minute;
                    });
                    await saveAutoThemeSettings(
                      enabled: _autoThemeEnabled,
                      startHour: picked.hour,
                      startMinute: picked.minute,
                      endHour: _autoThemeEndHour,
                      endMinute: _autoThemeEndMinute,
                    );
                    await checkAutoTheme();
                  }
                },
                child: Text(
                  '${_autoThemeStartHour.toString().padLeft(2, '0')}:${_autoThemeStartMinute.toString().padLeft(2, '0')}',
                  style: TextStyle(color: OneDarkColors.cyan),
                ),
              ),
            ),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 72),
              dense: true,
              title: Text('Light starts at', style: TextStyle(color: OneDarkColors.fgDim, fontSize: 13)),
              trailing: TextButton(
                onPressed: () async {
                  final picked = await showTimePicker(
                    context: context,
                    initialTime: TimeOfDay(hour: _autoThemeEndHour, minute: _autoThemeEndMinute),
                  );
                  if (picked != null) {
                    if (!mounted) return;
                    setState(() {
                      _autoThemeEndHour = picked.hour;
                      _autoThemeEndMinute = picked.minute;
                    });
                    await saveAutoThemeSettings(
                      enabled: _autoThemeEnabled,
                      startHour: _autoThemeStartHour,
                      startMinute: _autoThemeStartMinute,
                      endHour: picked.hour,
                      endMinute: picked.minute,
                    );
                    await checkAutoTheme();
                  }
                },
                child: Text(
                  '${_autoThemeEndHour.toString().padLeft(2, '0')}:${_autoThemeEndMinute.toString().padLeft(2, '0')}',
                  style: TextStyle(color: OneDarkColors.cyan),
                ),
              ),
            ),
          ],
          ValueListenableBuilder<bool>(
            valueListenable: showHiddenNotifier,
            builder: (context, showHidden, _) {
              return _settingTile(
                icon: Icons.visibility,
                iconColor: OneDarkColors.cyan,
                title: 'Show Hidden Files',
                subtitle: 'Toggle to show dotfiles',
                trailing: SfGlowSwitch(
                  value: showHidden,
                  onChanged: (v) => savePersistedShowHidden(v),
                ),
              );
            },
          ),
          ValueListenableBuilder<bool>(
            valueListenable: rootModeNotifier,
            builder: (context, rootMode, _) {
              return FutureBuilder<bool>(
                future: FileUtils.isRooted,
                builder: (context, snapshot) {
                  final isRooted = snapshot.data ?? false;
                  return _settingTile(
                    icon: Icons.admin_panel_settings,
                    iconColor: OneDarkColors.cyan,
                    title: 'Root Mode',
                    subtitle: isRooted
                        ? 'System dirs browsable'
                        : 'Requires rooted device for /system, /data',
                    trailing: isRooted
                        ? SfGlowSwitch(
                            value: rootMode,
                            onChanged: (v) => savePersistedRootMode(v),
                          )
                        : IconButton(
                            icon: const Icon(Icons.lock_outline, size: 18),
                            tooltip: 'Device is not rooted',
                            onPressed: () {},
                          ),
                  );
                },
              );
            },
          ),
          _settingTile(
            icon: Icons.delete_outline,
            iconColor: OneDarkColors.cyan,
            title: 'Delete Confirmation',
            subtitle: 'Ask before deleting files',
            trailing: SfGlowSwitch(
              value: _deleteConfirmation,
              onChanged: (v) async {
                await FileUtils.saveDeleteConfirmation(v);
                if (mounted) setState(() => _deleteConfirmation = v);
              },
            ),
          ),
          _settingTile(
            icon: Icons.auto_delete,
            iconColor: OneDarkColors.cyan,
            title: 'Auto-Empty Trash',
            subtitle: {0: 'Never', 1: 'After 7 days', 2: 'After 30 days'}[_trashAutoEmpty] ?? 'Never',
            trailing: PopupMenuButton<int>(
              initialValue: _trashAutoEmpty,
              onSelected: (v) async {
                if (v == _trashAutoEmpty) return;
                await FileUtils.saveTrashAutoEmpty(v);
                if (mounted) setState(() => _trashAutoEmpty = v);
              },
              icon: Icon(Icons.arrow_drop_down, color: OneDarkColors.fgDim),
              itemBuilder: (context) => const [
                PopupMenuItem(value: 0, child: Text('Never')),
                PopupMenuItem(value: 1, child: Text('7 days')),
                PopupMenuItem(value: 2, child: Text('30 days')),
              ],
            ),
          ),
          _settingTile(
            icon: Icons.sort,
            iconColor: OneDarkColors.cyan,
            title: 'Sort By',
            subtitle: _sortBy,
            trailing: Icon(Icons.chevron_right, color: OneDarkColors.fgDim, size: 18),
            onTap: _showSortByPicker,
          ),

          // ── Group 4: Connections ──────────────────────────────────────────
          _sectionTitle('Connections'),
          _settingTile(
            icon: Icons.cloud_rounded,
            iconColor: const Color(0xFF56B6C2), // Cyan-blue
            title: 'Cloud Drives',
            subtitle: 'Drive · Dropbox · OpenDrive',
            trailing: Icon(Icons.chevron_right, color: OneDarkColors.fgDim, size: 18),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute<void>(builder: (_) => const CloudBrowserScreen()),
            ),
          ),
          _settingTile(
            icon: Icons.dns,
            iconColor: const Color(0xFFC678DD), // Purple
            title: 'Network',
            subtitle: 'WebDAV · SFTP · SMB/NAS servers',
            trailing: Icon(Icons.chevron_right, color: OneDarkColors.fgDim, size: 18),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute<void>(builder: (_) => const NetworkScreen()),
            ),
          ),
          _settingTile(
            icon: Icons.wifi_rounded,
            iconColor: const Color(0xFFC678DD),
            title: 'LAN Share',
            subtitle: 'Browse this device over Wi-Fi',
            trailing: Icon(Icons.chevron_right, color: OneDarkColors.fgDim, size: 18),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute<void>(builder: (_) => const LANSharingScreen()),
            ),
          ),
          _settingTile(
            icon: Icons.bluetooth,
            iconColor: const Color(0xFFC678DD),
            title: 'Bluetooth Auto-Connect',
            subtitle: 'Connect to paired devices automatically',
            trailing: SfGlowSwitch(
              value: _bluetoothAutoConnect,
              onChanged: (v) async {
                setState(() => _bluetoothAutoConnect = v);
                await savePersistedBluetoothAutoConnect(v);
              },
            ),
          ),
          _settingTile(
            icon: Icons.wifi,
            iconColor: const Color(0xFFC678DD),
            title: 'LAN Server Port',
            subtitle: '$_lanPort',
            trailing: Icon(Icons.chevron_right, color: OneDarkColors.fgDim, size: 18),
            onTap: _showPortPicker,
          ),

          // ── Group 5: App ──────────────────────────────────────────────────
          _sectionTitle('App'),
          _settingTile(
            icon: Icons.help_outline,
            iconColor: OneDarkColors.fgDim,
            title: 'Help & How-To',
            subtitle: 'Learn how features and cloud features work',
            trailing: Icon(Icons.chevron_right, color: OneDarkColors.fgDim, size: 18),
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const HelpScreen())),
          ),
          _settingTile(
            icon: Icons.warning_amber_rounded,
            iconColor: OneDarkColors.fgDim,
            title: 'Known Limitations',
            subtitle: 'Device capability details',
            trailing: Icon(Icons.chevron_right, color: OneDarkColors.fgDim, size: 18),
            onTap: _showLimitationsDialog,
          ),
          _settingTile(
            icon: Icons.info_outline,
            iconColor: OneDarkColors.fgDim,
            title: 'Version',
            subtitle: '1.0.0',
            trailing: Icon(Icons.chevron_right, color: OneDarkColors.fgDim, size: 18),
            onTap: () => ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('SwordForge Version 1.0.0'))),
          ),
          _settingTile(
            icon: Icons.privacy_tip,
            iconColor: OneDarkColors.fgDim,
            title: 'Privacy Policy',
            subtitle: 'How we handle your data',
            trailing: Icon(Icons.chevron_right, color: OneDarkColors.fgDim, size: 18),
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PrivacyPolicyScreen())),
          ),
          _settingTile(
            icon: Icons.code,
            iconColor: OneDarkColors.fgDim,
            title: 'Source Code',
            subtitle: 'Open source (MIT)',
            trailing: Icon(Icons.chevron_right, color: OneDarkColors.fgDim, size: 18),
            onTap: () async {
              final uri = Uri.parse('https://github.com/BayazidHabibSiddikee/SwordFM_Android');
              try {
                if (await canLaunchUrl(uri)) {
                  await launchUrl(uri, mode: LaunchMode.externalApplication);
                }
              } catch (_) {}
            },
          ),
        ],
      ),
    );
  }

  Future<void> _showSortByPicker() async {
    final options = ['Name', 'Size', 'Date', 'Type'];
    final result = await showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: OneDarkColors.bg,
        title: Text('Sort By', style: TextStyle(color: OneDarkColors.fg)),
        content: RadioGroup<String>(
          groupValue: _sortBy,
          onChanged: (v) => Navigator.pop(context, v),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: options
                .map(
                  (opt) => RadioListTile<String>(
                    value: opt,
                    title: Text(opt, style: TextStyle(color: OneDarkColors.fg)),
                    dense: true,
                  ),
                )
                .toList(),
          ),
        ),
      ),
    );
    if (result != null && mounted) {
      setState(() => _sortBy = result);
      final opt = SortOption.values.firstWhere(
        (e) => e.name.toLowerCase() == result.toLowerCase(),
        orElse: () => SortOption.name,
      );
      await savePersistedSortOption(opt);
    }
  }

  bool _savingPort = false;

  Future<void> _showPortPicker() async {
    if (_savingPort) return;
    final controller = TextEditingController(text: '$_lanPort');
    final result = await showDialog<int>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: OneDarkColors.bg,
        title: Text('LAN Server Port', style: TextStyle(color: OneDarkColors.fg)),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          style: TextStyle(color: OneDarkColors.fg),
          decoration: const InputDecoration(labelText: 'Port', border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              final port = int.tryParse(controller.text);
              if (port != null && port > 0 && port < 65536) Navigator.pop(context, port);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (result != null && result != _lanPort && mounted) {
      _savingPort = true;
      try {
        final txId = 'lan_port_${result}_${DateTime.now().millisecondsSinceEpoch}';
        final txResult = await PointsService.instance.executeTransaction<int>(
          transactionId: txId,
          cost: 3.0,
          actionName: 'Change LAN Port',
          action: () async {
            await savePersistedLanPort(result);
            return result;
          },
        );

        if (txResult.success) {
          if (mounted) {
            setState(() => _lanPort = result);
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('LAN Server Port updated to $result (3 points deducted)'),
                backgroundColor: OneDarkColors.green,
              ),
            );
          }
        } else {
          // If insufficient points, fall back to AdManager so user can watch an ad to unlock
          if (PointsService.instance.points < 3.0 && mounted) {
            await AdManager.gateFeature(
              context: context,
              cost: 3.0,
              actionName: 'Change LAN Port',
              spendAction: () => PointsService.instance.spendSettingsAction(),
              onSuccess: () async {
                await savePersistedLanPort(result);
                if (mounted) {
                  setState(() => _lanPort = result);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('LAN Server Port updated to $result'),
                      backgroundColor: OneDarkColors.green,
                    ),
                  );
                }
              },
            );
          } else if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('Failed to update port: ${txResult.error}'),
                backgroundColor: OneDarkColors.red,
              ),
            );
          }
        }
      } finally {
        _savingPort = false;
      }
    }
  }

  void _showLimitationsDialog() {
    final isSignedIn = _email != null;
    showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: OneDarkColors.bgDark,
        title: Text('Known Limitations', style: TextStyle(color: OneDarkColors.fg)),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildLimitationItem(
                icon: Icons.description_outlined,
                title: 'DOCX viewer — continuous scroll only',
                body: 'The current DOCX reader re-flows the document as one long scrollable page. It cannot produce a fixed A4 page-by-page layout like Word or Google Docs because that requires a full layout engine.',
                fix: isSignedIn ? 'You are signed in with Google — DOCX files open page-by-page automatically using Google Docs rendering.' : 'Sign in with Google (Account → Sign In) to view DOCX files page-by-page.',
                fixColor: isSignedIn ? OneDarkColors.green : OneDarkColors.cyan,
              ),
              const Divider(height: 32),
              _buildLimitationItem(
                icon: Icons.cast,
                title: 'Cast — Chromecast not supported',
                body: 'The Cast feature uses the open DLNA/UPnP protocol and works with smart TVs, Kodi, VLC, and compatible speakers. Chromecast uses a proprietary Google protocol that requires a closed-source SDK not included in this app.',
                fix: 'Use a DLNA-compatible renderer on the same Wi-Fi network.',
              ),
              const Divider(height: 32),
              _buildLimitationItem(
                icon: Icons.videocam_off_outlined,
                title: 'Video — no background playback',
                body: 'The video player (libmpv via media_kit) requires a visible surface to decode frames. When the screen turns off or the app backgrounds, video pauses. Audio-only files use the music player which does support background playback.',
                fix: 'Keep the screen on while watching, or use the Picture-in-Picture button (⪉) in the video player.',
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
        ],
      ),
    );
  }

  Widget _buildLimitationItem({
    required IconData icon,
    required String title,
    required String body,
    required String fix,
    Color? fixColor,
  }) {
    final resolvedFix = fixColor ?? OneDarkColors.cyan;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 24, color: OneDarkColors.amber),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: TextStyle(color: OneDarkColors.fg, fontWeight: FontWeight.w600, fontSize: 14)),
              const SizedBox(height: 6),
              Text(body, style: TextStyle(color: OneDarkColors.fgDim, fontSize: 13, height: 1.4)),
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.lightbulb_outline, size: 14, color: resolvedFix),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(fix, style: TextStyle(color: resolvedFix, fontSize: 13, height: 1.4)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
