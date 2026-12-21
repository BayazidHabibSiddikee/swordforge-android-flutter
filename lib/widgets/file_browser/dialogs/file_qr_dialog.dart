import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../../../theme/theme.dart';
import '../../../utils/file_utils.dart';

class FileQrDialog extends StatelessWidget {
  final FileItem item;

  const FileQrDialog({super.key, required this.item});

  @override
  Widget build(BuildContext context) {
    final data = 'swordfm://open?path=${Uri.encodeComponent(item.path)}';
    return AlertDialog(
      backgroundColor: OneDarkColors.bgDark,
      title: Row(
        children: [
          Icon(Icons.qr_code, color: OneDarkColors.cyan, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'QR Code',
              style: TextStyle(color: OneDarkColors.fg, fontSize: 16),
            ),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            color: Colors.white,
            child: QrImageView(
              data: data,
              version: QrVersions.auto,
              size: 200,
              gapless: false,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            item.name,
            style: TextStyle(
              color: OneDarkColors.fg,
              fontSize: 13,
              fontWeight: FontWeight.bold,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 4),
          SelectableText(
            data,
            style: TextStyle(color: OneDarkColors.fgDim, fontSize: 10),
            textAlign: TextAlign.center,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
