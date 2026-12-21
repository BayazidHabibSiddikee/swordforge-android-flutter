import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import '../services/doc_converter.dart';
import '../services/docx_reader.dart';
import '../theme/app_colors.dart';
import '../widgets/doc_view_scaffold.dart';
import 'docx_editor_screen.dart';
import '../services/open_with_service.dart';

class DocxReaderScreen extends StatefulWidget {
  final String filePath;
  const DocxReaderScreen({super.key, required this.filePath});

  @override
  State<DocxReaderScreen> createState() => _DocxReaderScreenState();
}

class _DocxReaderScreenState extends State<DocxReaderScreen> {
  double _fontScale = 1.0;
  late String _fileName;

  @override
  void initState() {
    super.initState();
    _fileName = p.basename(widget.filePath);
  }

  void _showEditSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: context.appBgDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    color: ctx.appFgDim.withValues(alpha: 0.4),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Text(
                'Edit Document',
                style: TextStyle(
                  color: ctx.appFg,
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                _fileName,
                style: TextStyle(color: ctx.appFgDim, fontSize: 12),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 20),
              _SheetOption(
                icon: Icons.edit_note_rounded,
                color: ctx.appCyan,
                title: 'Edit in SwordForge',
                subtitle: 'Basic rich text — bold, italic, lists, headings. Fully offline.',
                onTap: () {
                  Navigator.pop(ctx);
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => DocxEditorScreen(filePath: widget.filePath),
                    ),
                  );
                },
              ),
              const SizedBox(height: 12),
              _SheetOption(
                icon: Icons.open_in_new_rounded,
                color: ctx.appGreen,
                title: 'Open in Office App',
                subtitle: 'Full formatting support via external app.',
                onTap: () {
                  Navigator.pop(ctx);
                  OpenWithService.openDefault(widget.filePath);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return DocViewScaffold(
      fileName: _fileName,
      rawBody: true,
      actions: [
        IconButton(
          icon: Icon(Icons.text_decrease, color: context.appFgDim, size: 20),
          tooltip: 'Decrease font size',
          onPressed: () {
            setState(() => _fontScale = (_fontScale - 0.1).clamp(0.5, 3.0));
          },
        ),
        IconButton(
          icon: Icon(Icons.text_increase, color: context.appFgDim, size: 20),
          tooltip: 'Increase font size',
          onPressed: () {
            setState(() => _fontScale = (_fontScale + 0.1).clamp(0.5, 3.0));
          },
        ),
        IconButton(
          icon: Icon(Icons.edit_rounded, color: context.appCyan, size: 20),
          tooltip: 'Edit document',
          onPressed: _showEditSheet,
        ),
      ],
      body: DocxFileView(
                  key: ValueKey(widget.filePath),
                  path: widget.filePath,
                  fontScale: _fontScale,
                  onOpenLink: (url) async {
                    final uri = Uri.tryParse(url);
                    if (uri != null && await canLaunchUrl(uri)) {
                      await launchUrl(
                        uri,
                        mode: LaunchMode.externalApplication,
                      );
                    }
                  },
                ),
    );
  }
}

class _SheetOption extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _SheetOption({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color.withValues(alpha: 0.25)),
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, color: color, size: 22),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: context.appFg,
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(color: context.appFgDim, fontSize: 12),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right, color: context.appFgDim, size: 20),
          ],
        ),
      ),
    );
  }
}
