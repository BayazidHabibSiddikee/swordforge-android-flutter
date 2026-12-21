import 'dart:async';
import 'package:flutter/material.dart';
import '../services/ad_manager.dart';
import '../services/points_service.dart';
import 'package:path/path.dart' as p;
import '../services/bluetooth_share_service.dart';
import '../services/bt_permissions.dart';
import '../widgets/sf_buttons.dart';
import '../theme/app_colors.dart';
import '../theme/theme.dart';
import '../widgets/sf_design.dart';

/// Full Bluetooth sharing screen with device list, connection state, send/receive
/// progress bar, and file transfer controls.
class BluetoothScreen extends StatefulWidget {
  const BluetoothScreen({super.key});

  @override
  State<BluetoothScreen> createState() => _BluetoothScreenState();
}

class _BluetoothScreenState extends State<BluetoothScreen> {
  final _service = BluetoothShareService();
  final List<BluetoothDeviceItem> _devices = [];
  String? _statusMessage;
  // SHA-256 of the most recently transferred file (null when unavailable)
  String? _lastSha256;
  // Whether the last transfer passed SHA-256 verification (see protocol doc)
  bool _lastVerified = false;
  // ignore: prefer_final_fields — mutated via setState
  bool _permissionsReady = false;
  // Tracks filenames currently queued for sending so we can show a queue indicator.
  List<String> _sendingFiles = [];
  // Active stream subscriptions — cancelled in dispose.
  final List<StreamSubscription<dynamic>> _subscriptions = [];

  @override
  void initState() {
    super.initState();
    _listenStreams();
  }

  @override
  void dispose() {
    for (final sub in _subscriptions) {
      sub.cancel();
    }
    super.dispose();
  }

  void _listenStreams() {
    _subscriptions.add(
      _service.stateStream.listen((state) {
        if (!mounted) return;
        setState(() {});
      }),
    );
    _subscriptions.add(
      _service.progressStream.listen((progress) {
        if (!mounted) return;
        setState(() {
          _lastProgress = progress;
          _statusMessage =
              '${progress.filename}: ${(progress.percentage * 100).toStringAsFixed(0)}%';
        });
      }),
    );
    _subscriptions.add(
      _service.messageStream.listen((msg) {
        if (!mounted) return;
        setState(() {
          _statusMessage = msg;
          // Extract trailing SHA-256 hash (64 hex chars) if present
          final match = RegExp(r'\b[0-9a-f]{64}\b').firstMatch(msg);
          _lastSha256 = match?.group(0);
          _lastVerified = _service.lastTransferVerified;
        });
      }),
    );
    _subscriptions.add(
      _service.filePickedStream.listen((paths) {
        if (!mounted) return;
        setState(() {
          _sendingFiles = paths.map((path) => p.basename(path)).toList();
        });
      }),
    );
  }

  Future<void> _requestPermissions() async {
    try {
      final supported = await _service.isSupported();
      if (!mounted) return;
      if (!supported) {
        setState(
          () => _statusMessage = 'Bluetooth not supported on this device.',
        );
        return;
      }
      final granted = await BtPermissions.ensurePermissions();
      if (granted) {
        final enabled = await _service.isEnabled();
        if (!enabled) {
          await _service.requestEnable();
        }
        if (!mounted) return;
        final nowEnabled = await _service.isEnabled();
        if (nowEnabled) await _refreshDevices();
      }
      if (!mounted) return;
      setState(() {
        _permissionsReady = granted;
        if (!granted) {
          _statusMessage = 'Bluetooth permissions were denied.';
        } else {
          _statusMessage = null;
        }
      });
    } catch (e) {
      if (mounted) {
        if (mounted) setState(() => _statusMessage = 'BT init error: $e');
      }
    }
  }

  Future<void> _refreshDevices() async {
    try {
      final devices = await _service.getPairedDevices();
      if (!mounted) return;
      setState(() {
        _devices.clear();
        _devices.addAll(devices);
      });
    } catch (e) {
      if (mounted) {
        if (mounted) setState(() => _statusMessage = 'Failed to list devices: $e');
      }
    }
  }

  Future<void> _startServer() async {
    AdManager.gateFeature(
      context: context,
      cost: 6,
      actionName: 'LAN/Bluetooth operation',
      spendAction: () => PointsService.instance.spendNetwork(),
      onSuccess: () {
        _doStartServer();
      },
    );
  }
  Future<void> _doStartServer() async {
    try {
      if (mounted) setState(() => _statusMessage = 'Waiting for connections...');
      await _service.startServer();
    } catch (e) {
      if (mounted) {
        if (mounted) setState(() => _statusMessage = 'Server error: $e');
      }
    }
  }

  Future<void> _stopServer() async {
    try {
      await _service.stopServer();
    } catch (_) {}
    if (mounted) setState(() => _statusMessage = null);
  }

  Future<void> _connectToDevice(BluetoothDeviceItem device) async {
    try {
      if (mounted) setState(() => _statusMessage = 'Connecting to ${device.name}...');
      await _service.connectToDevice(device.address);
      if (!mounted) return;
      if (mounted) setState(() => _statusMessage = 'Connected to ${device.name}');
    } catch (e) {
      if (mounted) {
        if (mounted) setState(() => _statusMessage = 'Connection failed: $e');
      }
    }
  }

  /// Open the native Android file picker and send selected files.
  /// Bridges to MainActivity.kt's "pickFile" handler which launches
  /// ACTION_OPEN_DOCUMENT and returns results via onActivityResult.
  Future<void> _pickAndSendFiles() async {
    if (_service.state != BluetoothState.connected) {
      _showSnackBar('Connect to a device first.');
      return;
    }
    if (_service.isSending) {
      _showSnackBar('Transfer in progress — please wait or cancel.');
      return;
    }

    // Invoke native file picker; results arrive via onFilePicked stream.
    try {
      await _service.pickFile();
    } catch (e) {
      _showSnackBar('Could not open file picker: $e');
    }
  }

  void _cancelTransfer() {
    _service.cancelTransfer();
  }

  void _showSnackBar(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 3)),
    );
  }

  // Progress bar value (0.0–1.0), driven by progressStream updates via setState.
  BluetoothTransferProgress? _lastProgress;

  @override
  Widget build(BuildContext context) {
    final state = _service.state;
    final stateColor = _stateColor(state);

    return Scaffold(
      backgroundColor: context.appBg,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(context),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                children: [
                  _buildStatusCard(context, state, stateColor),
                  const SizedBox(height: 14),
                  if (state == BluetoothState.sending ||
                      state == BluetoothState.receiving) ...[
                    _buildProgress(context, state),
                    const SizedBox(height: 14),
                  ],
                  _buildActions(context, state),
                  const SizedBox(height: 22),
                  Text(
                    'PAIRED DEVICES',
                    style: TextStyle(
                      color: context.appFgDim,
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.2,
                    ),
                  ),
                  const SizedBox(height: 10),
                  _buildDeviceList(context, state),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 20, 0),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Back',
            icon: Icon(Icons.arrow_back, color: context.appFgDim),
            onPressed: () => Navigator.of(context).pop(),
          ),
          SfIconChip(
            icon: Icons.bluetooth,
            color: context.appAccent,
            size: 42,
            iconSize: 22,
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Bluetooth Transfer',
                style: TextStyle(
                  color: context.appHeading,
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                ),
              ),
              Text(
                'Send files to nearby devices',
                style: TextStyle(color: context.appFgDim, fontSize: 13),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildStatusCard(
    BuildContext context,
    BluetoothState state,
    Color stateColor,
  ) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: stateColor.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: stateColor.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          SfIconChip(
            icon: _stateIcon(state),
            color: stateColor,
            size: 44,
            iconSize: 22,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _stateLabel(state),
                  style: TextStyle(
                    color: context.appFg,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (_statusMessage != null &&
                    state != BluetoothState.disconnected)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(
                      _statusMessage!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: context.appFgDim,
                        fontSize: 11.5,
                      ),
                    ),
                  ),
                if (_lastSha256 != null &&
                    state != BluetoothState.disconnected)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(
                      'SHA-256: ${_lastSha256!}${_lastVerified ? ' · verified' : ' · not verified'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: _lastVerified
                            ? context.appGreen
                            : context.appAmber,
                        fontSize: 10,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
                if (_sendingFiles.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(
                      'Queue: ${_sendingFiles.join(', ')}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: context.appFgDim, fontSize: 10.5),
                    ),
                  ),
              ],
            ),
          ),
          if (state == BluetoothState.listening ||
              state == BluetoothState.connected)
            IconButton(
              tooltip: 'Stop',
              icon: Icon(
                Icons.stop_circle_rounded,
                color: context.appRed,
                size: 30,
              ),
              onPressed: _stopServer,
            ),
        ],
      ),
    );
  }

  Widget _buildProgress(BuildContext context, BluetoothState state) {
    final progress = _lastProgress;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: context.appBgDark,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.appBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                progress?.filename ?? 'Transfer',
                style: TextStyle(
                  color: context.appFgDim,
                  fontSize: 11.5,
                ),
              ),
              const Spacer(),
              Text(
                '${((progress?.percentage ?? 0.0) * 100).toStringAsFixed(0)}%',
                style: TextStyle(
                  color: context.appFg,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: progress?.percentage ?? 0.0,
              minHeight: 7,
              backgroundColor: context.appBgDim,
              valueColor: AlwaysStoppedAnimation<Color>(
                state == BluetoothState.sending
                    ? context.appPurple
                    : context.appAccent,
              ),
            ),
          ),
          if (state == BluetoothState.sending) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: _cancelTransfer,
              style: OutlinedButton.styleFrom(
                foregroundColor: context.appRed,
                side: BorderSide(color: context.appRed.withValues(alpha: 0.5)),
                minimumSize: const Size.fromHeight(40),
              ),
              icon: const Icon(Icons.close, size: 18),
              label: const Text('Cancel transfer'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildActions(BuildContext context, BluetoothState state) {
    final canListen = _permissionsReady && state == BluetoothState.disconnected;
    final canSend =
        state == BluetoothState.connected && !_service.isSending;

    return Row(
      children: [
        Expanded(
          child: SfGlassButton(
            label: 'Permissions',
            icon: Icons.privacy_tip_outlined,
            height: 46,
            onPressed: _requestPermissions,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: SfPrimaryButton(
            label: 'Listen',
            icon: Icons.bluetooth_audio,
            height: 46,
            base: context.appAccent,
            onPressed: canListen ? _startServer : null,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: SfPrimaryButton(
            label: 'Send',
            icon: Icons.upload_file,
            height: 46,
            base: context.appGreen,
            onPressed: canSend ? _pickAndSendFiles : null,
          ),
        ),
      ],
    );
  }

  Widget _buildDeviceList(BuildContext context, BluetoothState state) {
    if (_devices.isEmpty) {
      return Container(
        padding: const EdgeInsets.symmetric(vertical: 44),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: context.appBgDark,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: context.appBorder),
        ),
        child: Column(
          children: [
            Icon(
              Icons.bluetooth_disabled,
              size: 44,
              color: context.appFgDim.withValues(alpha: 0.45),
            ),
            const SizedBox(height: 10),
            Text(
              'No paired devices yet',
              style: TextStyle(
                color: context.appFgDim,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Pair a device in system settings, then tap Permissions',
              textAlign: TextAlign.center,
              style: TextStyle(color: context.appFgDim.withValues(alpha: 0.7), fontSize: 11.5),
            ),
          ],
        ),
      );
    }

    return Column(
      children: [
        for (final device in _devices) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: context.appBgDark,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: context.appBorder),
            ),
            child: Row(
              children: [
                SfIconChip(
                  icon: Icons.bluetooth,
                  color: context.appAccent,
                  size: 40,
                  iconSize: 20,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        device.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: context.appFg,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        device.address,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: context.appFgDim,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: state == BluetoothState.listening
                      ? () => _connectToDevice(device)
                      : null,
                  style: FilledButton.styleFrom(
                    backgroundColor: context.appGreen,
                    foregroundColor: context.isDark
                        ? const Color(0xFF06121E)
                        : Colors.white,
                    disabledBackgroundColor: context.appBgDim,
                    disabledForegroundColor: context.appFgDim,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    minimumSize: const Size.fromHeight(36),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: const Text(
                    'Connect',
                    style: TextStyle(fontSize: 12.5),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
        ],
      ],
    );
  }

  Color _stateColor(BluetoothState s) {
    switch (s) {
      case BluetoothState.disconnected:
        return OneDarkColors.dim;
      case BluetoothState.listening:
        return OneDarkColors.green;
      case BluetoothState.connecting:
        return OneDarkColors.amber;
      case BluetoothState.connected:
        return OneDarkColors.cyan;
      case BluetoothState.sending:
        return OneDarkColors.purple;
      case BluetoothState.receiving:
        return OneDarkColors.cyan;
    }
  }

  IconData _stateIcon(BluetoothState s) {
    switch (s) {
      case BluetoothState.disconnected:
        return Icons.bluetooth_disabled;
      case BluetoothState.listening:
        return Icons.bluetooth_searching;
      case BluetoothState.connecting:
        return Icons.sync;
      case BluetoothState.connected:
        return Icons.bluetooth_connected;
      case BluetoothState.sending:
        return Icons.upload_file;
      case BluetoothState.receiving:
        return Icons.file_download;
    }
  }

  String _stateLabel(BluetoothState s) {
    switch (s) {
      case BluetoothState.disconnected:
        return 'Disconnected';
      case BluetoothState.listening:
        return 'Listening for connections...';
      case BluetoothState.connecting:
        return 'Connecting...';
      case BluetoothState.connected:
        return 'Connected';
      case BluetoothState.sending:
        return 'Sending file...';
      case BluetoothState.receiving:
        return 'Receiving file...';
    }
  }
}
