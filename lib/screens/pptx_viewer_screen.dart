
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:webview_flutter/webview_flutter.dart';

import '../theme/app_colors.dart';

import '../services/pptx_parser.dart';

// ─── HTML builder ────────────────────────────────────────────────────────────

String _buildSlideHtml(
  PptxSlideData slide,
  bool isDark,
  double fontScale,
) {
  final bg = slide.bgColor != null ? '#${slide.bgColor}' : (isDark ? '#1e2127' : '#ffffff');
  final fg = isDark ? '#e0e0e0' : '#1a1a1a';
  final titleColor = isDark ? '#61afef' : '#1565C0';
  final accentBg = isDark ? '#282c34' : '#f5f5f5';
  final baseFontPx = (16 * fontScale).round();

  final imageHtml = slide.images
      .map(
        (img) =>
            '<img src="data:${img.mimeType};base64,${img.base64Data}" '
            'style="max-width:100%;border-radius:6px;margin:8px 0;" />',
      )
      .join('\n');

  final bodyHtml = slide.bodyLines
      .map((line) => '<p class="body-line">${_escapeHtml(line)}</p>')
      .join('\n');

  return '''<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=3.0">
<style>
  * { box-sizing: border-box; margin: 0; padding: 0; }
  html, body {
    background: $bg;
    color: $fg;
    font-family: 'Segoe UI', Roboto, Arial, sans-serif;
    font-size: ${baseFontPx}px;
    padding: 20px 16px 32px;
    min-height: 100vh;
    line-height: 1.5;
  }
  .slide-num {
    font-size: 11px;
    color: ${isDark ? '#5c6370' : '#9e9e9e'};
    margin-bottom: 12px;
    letter-spacing: 0.5px;
    text-transform: uppercase;
  }
  h1 {
    font-size: ${(baseFontPx * 1.6).round()}px;
    color: $titleColor;
    font-weight: 700;
    line-height: 1.25;
    margin-bottom: 18px;
    word-break: break-word;
  }
  .images { margin-bottom: 12px; }
  .body-line {
    font-size: ${baseFontPx}px;
    margin-bottom: 8px;
    padding: 6px 10px;
    background: $accentBg;
    border-radius: 4px;
    border-left: 3px solid $titleColor;
    word-break: break-word;
  }
  .empty {
    text-align: center;
    color: ${isDark ? '#5c6370' : '#bdbdbd'};
    margin-top: 40px;
    font-style: italic;
  }
</style>
</head>
<body>
  <div class="slide-num">Slide ${slide.index}</div>
  <h1>${_escapeHtml(slide.title)}</h1>
  ${imageHtml.isNotEmpty ? '<div class="images">$imageHtml</div>' : ''}
  ${bodyHtml.isNotEmpty ? bodyHtml : '<p class="empty">No content on this slide</p>'}
</body>
</html>''';
}

String _escapeHtml(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

// ─── Screen ──────────────────────────────────────────────────────────────────

class PptxViewerScreen extends StatefulWidget {
  final String filePath;
  const PptxViewerScreen({super.key, required this.filePath});

  @override
  State<PptxViewerScreen> createState() => _PptxViewerScreenState();
}

class _PptxViewerScreenState extends State<PptxViewerScreen> {
  List<PptxSlideData> _slides = [];
  bool _loading = true;
  String? _error;

  int _currentSlide = 0;
  double _fontScale = 1.0;
  bool _showChrome = true;

  late final PageController _pageController;
  final List<WebViewController> _controllers = [];

  String get _fileName => p.basenameWithoutExtension(widget.filePath);

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
    _load();
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final slides = await Future(() => PptxParser.parse(widget.filePath));
      if (!mounted) return;
      if (slides.isEmpty) {
        setState(() {
          _loading = false;
          _error = 'No slides found in this presentation.';
        });
        return;
      }
      // Build a WebViewController per slide
      final controllers = <WebViewController>[];
      for (final _ in slides) {
        final wvc = WebViewController()
          ..setJavaScriptMode(JavaScriptMode.unrestricted)
          ..setBackgroundColor(Colors.transparent);
        controllers.add(wvc);
      }
      setState(() {
        _slides = slides;
        _controllers.clear();
        _controllers.addAll(controllers);
        _loading = false;
      });
      // Load HTML for first two slides immediately
      _loadSlideHtml(0);
      if (slides.length > 1) _loadSlideHtml(1);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Failed to open presentation: $e';
      });
    }
  }

  void _loadSlideHtml(int index) {
    if (index < 0 || index >= _slides.length) return;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final html = _buildSlideHtml(_slides[index], isDark, _fontScale);
    _controllers[index].loadHtmlString(html);
  }

  void _onPageChanged(int index) {
    setState(() => _currentSlide = index);
    // Pre-load next slide
    _loadSlideHtml(index);
    if (index + 1 < _slides.length) _loadSlideHtml(index + 1);
  }

  void _goTo(int index) {
    if (index < 0 || index >= _slides.length) return;
    _pageController.animateToPage(
      index,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeInOut,
    );
  }

  void _refreshAllSlides() {
    for (var i = 0; i < _slides.length; i++) {
      _loadSlideHtml(i);
    }
  }

  void _showSlideList() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: context.appBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) {
        return ListView.builder(
          itemCount: _slides.length,
          itemBuilder: (_, i) {
            final slide = _slides[i];
            return ListTile(
              leading: CircleAvatar(
                backgroundColor: i == _currentSlide
                    ? ctx.appFg.withAlpha(30)
                    : ctx.appFg.withAlpha(12),
                child: Text(
                  '${slide.index}',
                  style: TextStyle(
                    color: ctx.appFg,
                    fontWeight: i == _currentSlide
                        ? FontWeight.bold
                        : FontWeight.normal,
                    fontSize: 12,
                  ),
                ),
              ),
              title: Text(
                slide.title,
                style: TextStyle(color: ctx.appFg),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: slide.bodyLines.isNotEmpty
                  ? Text(
                      slide.bodyLines.first,
                      style: TextStyle(color: ctx.appFgDim, fontSize: 12),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    )
                  : null,
              selected: i == _currentSlide,
              onTap: () {
                Navigator.pop(ctx);
                _goTo(i);
              },
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: context.appBg,
      appBar: _showChrome
          ? AppBar(
              backgroundColor: context.appBg,
              elevation: 0,
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _fileName,
                    style: TextStyle(
                      color: context.appFg,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (_slides.isNotEmpty)
                    Text(
                      'Slide ${_currentSlide + 1} of ${_slides.length}',
                      style: TextStyle(color: context.appFgDim, fontSize: 12),
                    ),
                ],
              ),
              actions: [
                if (_slides.isNotEmpty) ...[
                  IconButton(
                    icon: const Icon(Icons.format_size),
                    tooltip: 'Font size',
                    onPressed: () => _showFontScaleSheet(),
                    color: context.appFg,
                  ),
                  IconButton(
                    icon: const Icon(Icons.view_list),
                    tooltip: 'All slides',
                    onPressed: _showSlideList,
                    color: context.appFg,
                  ),
                ],
              ],
            )
          : null,
      body: _buildBody(cs),
    );
  }

  Widget _buildBody(ColorScheme cs) {
    if (_loading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: cs.primary),
            const SizedBox(height: 16),
            Text(
              'Parsing presentation…',
              style: TextStyle(color: context.appFgDim),
            ),
          ],
        ),
      );
    }

    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.slideshow, size: 64, color: context.appFgDim),
              const SizedBox(height: 16),
              Text(
                _error!,
                style: TextStyle(color: context.appFgDim),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              FilledButton.icon(
                onPressed: _load,
                icon: const Icon(Icons.refresh),
                label: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      children: [
        // Slide PageView
        Expanded(
          child: GestureDetector(
            onTap: () => setState(() => _showChrome = !_showChrome),
            child: PageView.builder(
              controller: _pageController,
              itemCount: _slides.length,
              onPageChanged: _onPageChanged,
              itemBuilder: (_, i) {
                return WebViewWidget(controller: _controllers[i]);
              },
            ),
          ),
        ),
        // Navigation bar
        if (_showChrome)
          _NavBar(
            current: _currentSlide,
            total: _slides.length,
            onPrev: () => _goTo(_currentSlide - 1),
            onNext: () => _goTo(_currentSlide + 1),
          ),
      ],
    );
  }

  void _showFontScaleSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: context.appBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx2, setSheet) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Font Size',
                    style: TextStyle(
                      color: ctx2.appFg,
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Text('A', style: TextStyle(color: ctx2.appFg, fontSize: 12)),
                      Expanded(
                        child: Slider(
                          value: _fontScale,
                          min: 0.7,
                          max: 1.8,
                          divisions: 11,
                          onChanged: (v) {
                            setSheet(() => _fontScale = v);
                            setState(() {});
                          },
                          onChangeEnd: (_) => _refreshAllSlides(),
                        ),
                      ),
                      Text('A', style: TextStyle(color: ctx2.appFg, fontSize: 20)),
                    ],
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

// ─── Nav bar widget ───────────────────────────────────────────────────────────

class _NavBar extends StatelessWidget {
  final int current;
  final int total;
  final VoidCallback onPrev;
  final VoidCallback onNext;

  const _NavBar({
    required this.current,
    required this.total,
    required this.onPrev,
    required this.onNext,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      color: context.appBg,
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          IconButton(
            icon: const Icon(Icons.chevron_left),
            onPressed: current > 0 ? onPrev : null,
            color: context.appFg,
          ),
          // Slide dot indicators (max 10 shown)
          Expanded(
            child: total <= 12
                ? Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: List.generate(total, (i) {
                      return AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        width: i == current ? 18 : 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: i == current
                              ? Theme.of(context).colorScheme.primary
                              : context.appFgDim.withAlpha(80),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      );
                    }),
                  )
                : Text(
                    '${current + 1} / $total',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: context.appFg, fontSize: 14),
                  ),
          ),
          IconButton(
            icon: const Icon(Icons.chevron_right),
            onPressed: current < total - 1 ? onNext : null,
            color: context.appFg,
          ),
        ],
      ),
    );
  }
}
