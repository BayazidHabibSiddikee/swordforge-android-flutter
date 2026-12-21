
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/app_colors.dart';
import '../services/epub_parser.dart';


class EpubReaderScreen extends StatefulWidget {
  final String filePath;
  const EpubReaderScreen({super.key, required this.filePath});

  @override
  State<EpubReaderScreen> createState() => _EpubReaderScreenState();
}

class _EpubReaderScreenState extends State<EpubReaderScreen> {
  bool _loading = true;
  String? _error;
  final List<EpubChapter> _chapters = [];
  int _chapterIndex = 0;
  double _fontScale = 1.0;

  WebViewController? _controller;

  @override
  void initState() {
    super.initState();
    if (WebViewPlatform.instance != null) {
      _controller = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setBackgroundColor(Colors.transparent)
        ..setNavigationDelegate(
          NavigationDelegate(
            onNavigationRequest: (request) async {
              if (request.url.startsWith('http')) {
                final uri = Uri.tryParse(request.url);
                if (uri != null && await canLaunchUrl(uri)) {
                  await launchUrl(uri, mode: LaunchMode.externalApplication);
                }
              }
              return NavigationDecision.prevent;
            },
          ),
        );
    }
    _parseEpub();
  }

  Future<void> _parseEpub() async {
    try {
      final chapters = await EpubParser.parse(widget.filePath);
      if (chapters.isEmpty) throw Exception('No readable content found in EPUB');
      
      if (!mounted) return;
      setState(() {
        _chapters.addAll(chapters);
        _loading = false;
      });
      _updateWebView();
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.toString();
        });
      }
    }
  }

  void _updateWebView() {
    if (_chapters.isEmpty) return;
    
    final bg = context.appBg.toARGB32().toRadixString(16).padLeft(8, '0').substring(2);
    final fg = context.appFg.toARGB32().toRadixString(16).padLeft(8, '0').substring(2);
    final fgDim = context.appFgDim.toARGB32().toRadixString(16).padLeft(8, '0').substring(2);
    final border = context.appFgDim.withValues(alpha: 0.2).toARGB32().toRadixString(16).padLeft(8, '0').substring(2);
    
    final zoom = _fontScale * 100;
    final htmlContent = _chapters[_chapterIndex].html;

    final fullHtml = '''
<!DOCTYPE html>
<html>
<head>
  <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=5.0">
  <style>
    :root {
      --bg: #$bg;
      --fg: #$fg;
      --fg-dim: #$fgDim;
      --border: #$border;
    }
    body {
      background-color: var(--bg);
      color: var(--fg);
      font-family: -apple-system, Georgia, serif;
      padding: 16px;
      margin: 0;
      zoom: $zoom%;
      line-height: 1.6;
      word-wrap: break-word;
      font-size: 16px;
    }
    img, svg {
      max-width: 100%;
      height: auto;
      display: none; /* Ignore embedded images for now to avoid broken links */
    }
    a { color: #61AFEF; text-decoration: none; }
    h1, h2, h3, h4, h5, h6 { color: var(--fg); }
    blockquote {
      border-left: 4px solid var(--border);
      margin: 0;
      padding-left: 12px;
      color: var(--fg-dim);
    }
  </style>
</head>
<body>
  $htmlContent
</body>
</html>
''';
    _controller?.loadHtmlString(fullHtml);
  }

  void _goToChapter(int index) {
    setState(() => _chapterIndex = index);
    _updateWebView();
  }

  @override
  Widget build(BuildContext context) {
    final bookName = widget.filePath.split('/').last;

    if (_loading) {
      return Scaffold(
        backgroundColor: context.appBg,
        body: Center(
          child: CircularProgressIndicator(color: context.appCyan),
        ),
      );
    }

    if (_error != null) {
      return Scaffold(
        backgroundColor: context.appBg,
        appBar: AppBar(
          backgroundColor: context.appBgDark,
          title: Text(
            bookName,
            style: TextStyle(color: context.appFg, fontSize: 14),
          ),
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              'Could not open EPUB:\n$_error',
              style: TextStyle(color: context.appRed, fontSize: 13),
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: context.appBg,
      appBar: AppBar(
        backgroundColor: context.appBgDark,
        title: Text(
          _chapters[_chapterIndex].title,
          style: TextStyle(color: context.appFg, fontSize: 14),
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            icon: Icon(Icons.text_decrease, color: context.appFgDim),
            onPressed: () {
              setState(() => _fontScale = (_fontScale - 0.1).clamp(0.5, 3.0));
              _updateWebView();
            },
            tooltip: 'Smaller text',
          ),
          IconButton(
            icon: Icon(Icons.text_increase, color: context.appFgDim),
            onPressed: () {
              setState(() => _fontScale = (_fontScale + 0.1).clamp(0.5, 3.0));
              _updateWebView();
            },
            tooltip: 'Larger text',
          ),
          IconButton(
            icon: Icon(Icons.list, color: context.appFgDim),
            onPressed: () => _showChapterList(context),
            tooltip: 'Chapters',
          ),
        ],
      ),
      body: _controller != null
          ? WebViewWidget(controller: _controller!)
          : const SizedBox.shrink(),
      bottomNavigationBar: SafeArea(
        child: Container(
          color: context.appBgDark,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              TextButton.icon(
                onPressed: _chapterIndex > 0
                    ? () => _goToChapter(_chapterIndex - 1)
                    : null,
                icon: Icon(
                  Icons.chevron_left,
                  color: context.appCyan,
                  size: 20,
                ),
                label: Text(
                  'Prev',
                  style: TextStyle(color: context.appCyan),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: context.appBg,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '${_chapterIndex + 1} / ${_chapters.length}',
                  style: TextStyle(
                    color: context.appFgDim,
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: _chapterIndex < _chapters.length - 1
                    ? () => _goToChapter(_chapterIndex + 1)
                    : null,
                icon: Text('Next', style: TextStyle(color: context.appCyan)),
                label: Icon(
                  Icons.chevron_right,
                  color: context.appCyan,
                  size: 20,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showChapterList(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: context.appBg,
      builder: (_) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              'Chapters',
              style: TextStyle(
                color: context.appFg,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: _chapters.length,
              itemBuilder: (_, i) {
                final isCurrent = i == _chapterIndex;
                return ListTile(
                  dense: true,
                  title: Text(
                    _chapters[i].title,
                    style: TextStyle(
                      color: isCurrent ? context.appCyan : context.appFg,
                      fontWeight: isCurrent
                          ? FontWeight.bold
                          : FontWeight.normal,
                    ),
                  ),
                  trailing: isCurrent
                      ? Icon(
                          Icons.bookmark,
                          color: context.appCyan,
                          size: 16,
                        )
                      : null,
                  onTap: () {
                    Navigator.pop(context);
                    _goToChapter(i);
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

