import 'dart:io';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:path/path.dart' as p;
import 'package:webview_flutter/webview_flutter.dart';
import '../theme/theme.dart';
import '../widgets/doc_view_scaffold.dart';

/// Top-level isolate entry for [compute] — reads a text file without
/// blocking the UI thread.
String _readTextFile(String path) => File(path).readAsStringSync();

/// Full-screen reader for text, code, HTML, and Markdown files.
///
/// - **HTML** (`.html`, `.htm`): rendered in a WebView with injected CSS that
///   gives the page proper margins, a readable font, and respects the system
///   font-size preference. No JS is blocked — hyperlinks open in the WebView.
/// - **Markdown** (`.md`, `.markdown`): rendered with `flutter_markdown` inside
///   the shared page-paper layout. Zoom adjusts font size (not Transform.scale)
///   so text reflows properly.
/// - **Plain text / code**: monospaced with a left-gutter line-number column.
///   Zoom also adjusts font size.
///
/// All three modes share the same [DocViewScaffold] app bar so the chrome is
/// visually identical across the document viewers.
class TextReaderScreen extends StatefulWidget {
  final String filePath;
  const TextReaderScreen({super.key, required this.filePath});

  @override
  State<TextReaderScreen> createState() => _TextReaderScreenState();
}

class _TextReaderScreenState extends State<TextReaderScreen> {
  String? _content;
  String? _error;

  /// Base font size for Markdown / plain-text; zoom buttons step ±1.
  double _fontSize = 14.0;

  /// Shared scroll controller for the line-number gutter and text body.
  final ScrollController _verticalScroll = ScrollController();

  /// WebView controller — created once for HTML files and reused on refresh.
  WebViewController? _webController;

  bool get _isMarkdown {
    final ext = p.extension(widget.filePath).toLowerCase();
    return ext == '.md' || ext == '.markdown';
  }

  bool get _isHtml {
    final ext = p.extension(widget.filePath).toLowerCase();
    return ext == '.html' || ext == '.htm';
  }

  String get _fileName => p.basename(widget.filePath);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _verticalScroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (_isHtml) {
      await _initWebView();
      return;
    }
    try {
      final file = File(widget.filePath);
      if (!file.existsSync()) {
        setState(() => _error = 'File not found');
        return;
      }
      final length = await file.length();
      if (length > 5 * 1024 * 1024) {
        setState(() => _error = 'File is too large to preview (5 MB cap)');
        return;
      }
      // Read off the UI thread — multi-MB text files used to jank-frame here.
      final text = await compute(_readTextFile, widget.filePath);
      if (!mounted) return;
      setState(() => _content = text);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    }
  }

  // ── HTML / WebView ─────────────────────────────────────────────────────────

    Future<void> _initWebView() async {
    _webController = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.disabled);
    try {
      String htmlStr = await File(widget.filePath).readAsString();
      const css = '<style>body { margin: 0 auto; max-width: 860px; padding: 40px 32px 56px; font-family: Georgia, "Times New Roman", serif; font-size: 15px; line-height: 1.7; color: #1a1a1a; background: #fff; word-wrap: break-word; } h1,h2,h3,h4,h5,h6 { font-family: system-ui, sans-serif; margin-top: 1.4em; } pre, code { font-family: monospace; background: #f5f5f5; border-radius: 4px; } pre { padding: 12px 16px; overflow-x: auto; font-size: 13px; } code { padding: 2px 5px; font-size: 0.9em; } img { max-width: 100%; height: auto; } a { color: #1a73e8; } table { border-collapse: collapse; width: 100%; } th, td { border: 1px solid #ddd; padding: 8px 12px; text-align: left; } th { background: #f2f2f2; }</style>';
      if (!htmlStr.toLowerCase().contains('<head>')) {
        htmlStr = '<head>\n$css\n</head>\n$htmlStr';
      } else {
        htmlStr = htmlStr.replaceFirst(RegExp(r'<head>', caseSensitive: false), '<head>\n$css');
      }
      await _webController!.loadHtmlString(htmlStr, baseUrl: 'file://${widget.filePath}');
    } catch (e) {
      await _webController!.loadFile(widget.filePath);
    }
    if (mounted) setState(() {});
  }


  /// Injects a <style> block that makes raw HTML files look like a document
  /// rather than a bare browser page — proper margins, readable serif body,
  /// and a white background so the page-paper metaphor holds.
  Future<void> _injectHtmlCss() async {
    await _webController?.runJavaScript('''
      (function() {
        if (document.getElementById('__sfm_style')) return;
        var s = document.createElement('style');
        s.id = '__sfm_style';
        s.textContent = [
          'body {',
          '  margin: 0 auto;',
          '  max-width: 860px;',
          '  padding: 40px 32px 56px;',
          '  font-family: Georgia, "Times New Roman", serif;',
          '  font-size: 15px;',
          '  line-height: 1.7;',
          '  color: #1a1a1a;',
          '  background: #fff;',
          '  word-wrap: break-word;',
          '}',
          'h1,h2,h3,h4,h5,h6 { font-family: system-ui, sans-serif; margin-top: 1.4em; }',
          'pre, code { font-family: monospace; background: #f5f5f5; border-radius: 4px; }',
          'pre { padding: 12px 16px; overflow-x: auto; font-size: 13px; }',
          'code { padding: 2px 5px; font-size: 0.9em; }',
          'img { max-width: 100%; height: auto; }',
          'a { color: #1a73e8; }',
          'table { border-collapse: collapse; width: 100%; }',
          'th, td { border: 1px solid #ddd; padding: 8px 12px; text-align: left; }',
          'th { background: #f2f2f2; }',
          'blockquote { border-left: 4px solid #dadada; margin: 0; padding-left: 16px; color: #555; }',
        ].join("\\n");
        document.head.appendChild(s);
      })();
    ''');
  }

  // ── Actions ────────────────────────────────────────────────────────────────

  void _copyAll() async {
    if (_content == null) return;
    await Clipboard.setData(ClipboardData(text: _content!));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Copied to clipboard'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  void _zoomIn() =>
      setState(() => _fontSize = (_fontSize + 1).clamp(8.0, 32.0));
  void _zoomOut() =>
      setState(() => _fontSize = (_fontSize - 1).clamp(8.0, 32.0));

  void _refresh() {
    setState(() {
      _content = null;
      _error = null;
      _webController = null;
    });
    _load();
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return DocViewScaffold(
      fileName: _fileName,
      rawBody: _isHtml, // HTML WebView fills the full body area
      actions: [
        // Zoom out — not shown for HTML (the browser handles zoom).
        if (!_isHtml) ...[
          IconButton(
            icon: Icon(
              Icons.text_decrease,
              color: OneDarkColors.fgDim,
              size: 20,
            ),
            tooltip: 'Decrease font size',
            onPressed: _zoomOut,
          ),
          IconButton(
            icon: Icon(
              Icons.text_increase,
              color: OneDarkColors.fgDim,
              size: 20,
            ),
            tooltip: 'Increase font size',
            onPressed: _zoomIn,
          ),
        ],
        // Copy — not available for HTML (no raw text loaded).
        if (!_isHtml)
          IconButton(
            icon: Icon(Icons.content_copy, color: OneDarkColors.cyan, size: 20),
            tooltip: 'Copy all',
            onPressed: _content == null ? null : _copyAll,
          ),
        IconButton(
          icon: Icon(Icons.refresh, color: OneDarkColors.fgDim, size: 20),
          tooltip: 'Refresh',
          onPressed: _refresh,
        ),
      ],
      body: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_isHtml) return _buildHtmlBody();
    if (_error != null) return _buildError(_error!);
    if (_content == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_isMarkdown) return _buildMarkdownBody();
    return _buildPlainTextBody();
  }

  // ── HTML ───────────────────────────────────────────────────────────────────

  Widget _buildHtmlBody() {
    // Use a grey canvas behind the WebView so the white-page metaphor carries
    // even when the CSS injection hasn't fired yet.
    return ColoredBox(
      color: OneDarkColors.bgDark,
      child: _webController != null
          ? WebViewWidget(controller: _webController!)
          : const Center(child: CircularProgressIndicator()),
    );
  }

  // ── Markdown ───────────────────────────────────────────────────────────────

  /// Builds the Markdown view inside the shared page-paper container.
  /// Zoom changes [_fontSize] so text reflows properly — no Transform.scale.
  ///
  /// Uses [MarkdownBody] (non-scrolling) instead of [Markdown] (ListView-based).
  /// [Markdown] has its own internal scroll and renders with zero height when
  /// placed inside the outer [SingleChildScrollView] in [_PagePaper], making
  /// the content invisible. [MarkdownBody] is a plain Column-like widget that
  /// grows to fit its content, letting the outer scroll handle all scrolling.
  Widget _buildMarkdownBody() {
    final base = _fontSize;
    return MarkdownBody(
      data: _content!,
      selectable: true,
      softLineBreak: true,
      styleSheet: MarkdownStyleSheet(
        p: TextStyle(
          color: const Color(0xFF1A1A1A),
          fontSize: base,
          height: 1.7,
        ),
        h1: TextStyle(
          color: const Color(0xFF111111),
          fontSize: base * 1.8,
          fontWeight: FontWeight.w700,
          height: 1.3,
        ),
        h2: TextStyle(
          color: const Color(0xFF111111),
          fontSize: base * 1.45,
          fontWeight: FontWeight.w600,
          height: 1.35,
        ),
        h3: TextStyle(
          color: const Color(0xFF111111),
          fontSize: base * 1.2,
          fontWeight: FontWeight.w600,
          height: 1.4,
        ),
        h4: TextStyle(
          color: const Color(0xFF222222),
          fontSize: base * 1.05,
          fontWeight: FontWeight.w600,
        ),
        h5: TextStyle(color: const Color(0xFF333333), fontSize: base),
        h6: TextStyle(color: const Color(0xFF444444), fontSize: base * 0.9),
        em: TextStyle(fontStyle: FontStyle.italic),
        strong: const TextStyle(fontWeight: FontWeight.w700),
        del: const TextStyle(decoration: TextDecoration.lineThrough),
        a: TextStyle(
          color: const Color(0xFF1A73E8),
          decoration: TextDecoration.underline,
        ),
        blockquote: TextStyle(
          color: const Color(0xFF555555),
          fontSize: base,
          fontStyle: FontStyle.italic,
        ),
        blockquoteDecoration: const BoxDecoration(
          border: Border(left: BorderSide(color: Color(0xFFDADADA), width: 4)),
          color: Color(0xFFF9F9F9),
        ),
        blockquotePadding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        code: TextStyle(
          color: const Color(0xFF1565C0),
          fontFamily: 'monospace',
          fontSize: base * 0.88,
          backgroundColor: const Color(0xFFF5F5F5),
        ),
        codeblockDecoration: BoxDecoration(
          color: const Color(0xFFF5F5F5),
          borderRadius: BorderRadius.circular(4),
        ),
        codeblockPadding: const EdgeInsets.all(16),
        listBullet: TextStyle(color: const Color(0xFF1A1A1A), fontSize: base),
        tableHead: TextStyle(
          color: const Color(0xFF111111),
          fontWeight: FontWeight.w600,
          fontSize: base * 0.95,
        ),
        tableBody: TextStyle(
          color: const Color(0xFF1A1A1A),
          fontSize: base * 0.95,
        ),
        tableBorder: TableBorder.all(color: const Color(0xFFDDDDDD)),
        tableHeadAlign: TextAlign.left,
        horizontalRuleDecoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: Color(0xFFDDDDDD))),
        ),
      ),
    );
  }

  // ── Plain text / code ──────────────────────────────────────────────────────

  Widget _buildPlainTextBody() {
    final lines = _content!.split('\n');
    return _LineNumberedText(
      lines: lines,
      fontSize: _fontSize,
      scrollController: _verticalScroll,
    );
  }

  // ── Error ──────────────────────────────────────────────────────────────────

  Widget _buildError(String message) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline, size: 48, color: OneDarkColors.red),
            const SizedBox(height: 12),
            Text(
              'Cannot open file',
              style: TextStyle(
                color: OneDarkColors.fg,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              message,
              style: TextStyle(color: OneDarkColors.fgDim, fontSize: 12),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

// ── Line-numbered plain-text renderer ─────────────────────────────────────────

/// Plain-text / code viewer with a left-gutter line-number column.
///
/// The gutter and text body share the same [ScrollController] so they scroll
/// in sync. [fontSize] is controlled by the zoom buttons in the app bar.
class _LineNumberedText extends StatelessWidget {
  final List<String> lines;
  final double fontSize;
  final ScrollController scrollController;

  const _LineNumberedText({
    required this.lines,
    required this.fontSize,
    required this.scrollController,
  });

  @override
  Widget build(BuildContext context) {
    // Estimate content width from the longest line so horizontal scrolling
    // works. ~0.6× the font size approximates the advance width of a
    // monospace character.
    final charWidth = fontSize * 0.6;
    final longestLine = lines.fold<int>(
      0,
      (w, l) => l.length > w ? l.length : w,
    );
    final contentWidth = (longestLine * charWidth + 60).clamp(
      0.0,
      MediaQuery.of(context).size.width * 4,
    );

    final gutterStyle = TextStyle(
      color: const Color(0xFF999999),
      fontFamily: 'monospace',
      fontSize: fontSize,
      height: 1.55,
    );
    final textStyle = TextStyle(
      color: const Color(0xFF1A1A1A),
      fontFamily: 'monospace',
      fontSize: fontSize,
      height: 1.55,
    );

    // Gutter sized to the widest line number: digits × char at ~0.6× font.
    final digits = lines.length.toString().length;
    final gutterWidth = (digits * fontSize * 0.6 + 20).clamp(36.0, 140.0);

    return Scrollbar(
      controller: scrollController,
      thumbVisibility: true,
      child: SingleChildScrollView(
        controller: scrollController,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: contentWidth + gutterWidth,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < lines.length; i++)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: gutterWidth,
                        child: Padding(
                          padding: const EdgeInsets.only(right: 12),
                          child: Text(
                            '${i + 1}',
                            style: gutterStyle,
                            textAlign: TextAlign.right,
                          ),
                        ),
                      ),
                      Flexible(
                        child: Text(
                          lines[i].isEmpty ? ' ' : lines[i],
                          style: textStyle,
                          softWrap: false,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
