with open('lib/screens/docx_reader_screen.dart', 'w') as f:
    f.write("""import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/docx_reader.dart';
import '../theme/theme.dart';
import '../theme/app_colors.dart';
import 'dart:io';

class DocxReaderScreen extends StatefulWidget {
  final String filePath;
  const DocxReaderScreen({super.key, required this.filePath});

  @override
  State<DocxReaderScreen> createState() => _DocxReaderScreenState();
}

class _DocxReaderScreenState extends State<DocxReaderScreen> {
  double _fontScale = 1.0;

  @override
  Widget build(BuildContext context) {
    final title = widget.filePath.split(Platform.pathSeparator).last;
    return Scaffold(
      backgroundColor: context.appBg,
      appBar: AppBar(
        backgroundColor: context.appBgDark,
        title: Text(title, style: TextStyle(color: context.appFg, fontSize: 16)),
        leading: IconButton(
          icon: Icon(Icons.arrow_back, color: context.appFg),
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          IconButton(
            icon: Icon(Icons.zoom_out, color: context.appFg),
            onPressed: () => setState(() => _fontScale = (_fontScale - 0.1).clamp(0.5, 3.0)),
          ),
          IconButton(
            icon: Icon(Icons.zoom_in, color: context.appFg),
            onPressed: () => setState(() => _fontScale = (_fontScale + 0.1).clamp(0.5, 3.0)),
          ),
        ],
      ),
      body: DocxFileView(
        path: widget.filePath,
        fontScale: _fontScale,
        backgroundColor: context.appBg,
        textColor: context.appFg,
        onOpenLink: (url) async {
          final uri = Uri.tryParse(url);
          if (uri != null && await canLaunchUrl(uri)) {
            await launchUrl(uri, mode: LaunchMode.externalApplication);
          }
        },
      ),
    );
  }
}
""")
print("rewrote docx_reader_screen.dart")
