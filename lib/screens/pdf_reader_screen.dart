import '../services/ad_manager.dart';
import '../services/points_service.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'dart:ui' as ui;
import 'package:pdf/pdf.dart' hide PdfDocument, PdfPage;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfx/pdfx.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sync_pdf;

import '../services/doc_converter.dart';
import '../services/share_service.dart';
import '../theme/app_colors.dart';
import 'file_picker_screen.dart';

// ─── Mark model ───────────────────────────────────────────────────────────────

enum MarkTool { none, highlight, underline, eraser, draw, comment }

/// A committed freehand stroke: fractional page coords + per-stroke style.
class DrawStroke {
  final List<Offset> points;
  final Color color;
  final double width;
  const DrawStroke(this.points, this.color, this.width);
}

class PdfMark {
  final int page;
  final Offset start; // fractional (0–1) coords within the page rect
  final Offset end;
  final MarkTool tool;
  const PdfMark({
    required this.page,
    required this.start,
    required this.end,
    required this.tool,
  });

  Map<String, dynamic> toJson() => {
    'page': page,
    'sx': start.dx,
    'sy': start.dy,
    'ex': end.dx,
    'ey': end.dy,
    'tool': tool.index,
  };

  factory PdfMark.fromJson(Map<String, dynamic> j) => PdfMark(
    page: j['page'] as int,
    start: Offset((j['sx'] as num).toDouble(), (j['sy'] as num).toDouble()),
    end: Offset((j['ex'] as num).toDouble(), (j['ey'] as num).toDouble()),
    tool: MarkTool.values[j['tool'] as int],
  );
}

// ─── Screen ───────────────────────────────────────────────────────────────────

/// Full-featured PDF reader.
///
/// Renders each page as a JPEG image via pdfium (PdfDocument → PdfPage.render)
/// so it works on ALL Android devices including those using the Impeller/Vulkan
/// backend — which breaks PdfViewPinch's SurfaceProducer texture approach.
///
/// Features: pinch-zoom, page-flip / continuous scroll, auto-hiding chrome,
/// thumbnail scrubber, go-to-page, bookmarks, highlight/underline/eraser marks
/// and freehand drawing (per-stroke color + width, persisted), sticky-note
/// comments (edit/delete), undo/redo + long-press select-delete, extract
/// pages, merge another PDF, night mode, brightness, last-page & reading
/// settings restored per document, share.
class PdfReaderScreen extends StatefulWidget {
  final String filePath;
  const PdfReaderScreen({super.key, required this.filePath});

  @override
  State<PdfReaderScreen> createState() => _PdfReaderScreenState();
}

class _PdfReaderScreenState extends State<PdfReaderScreen>
    with TickerProviderStateMixin {
  // ── Document ──────────────────────────────────────────────────────────────
  PdfDocument? _doc;
  int _totalPages = 0;
  final Map<int, Uint8List> _pageCache = {}; // page→JPEG bytes
  final Set<int> _rendering = {};
  final Set<int> _failedPages = {}; // pages whose render failed (show retry)

  // ── State ─────────────────────────────────────────────────────────────────
  int _currentPage = 1;
  String? _error;
  bool _usedFallback = false;
  String _textFallback = '';

  // ── Chrome auto-hide ──────────────────────────────────────────────────────
  bool _barsVisible = true;
  Timer? _autoHideTimer;
  late final AnimationController _barAnim;
  late final Animation<double> _barFade;

  // ── Zoom ──────────────────────────────────────────────────────────────────
  final TransformationController _transform = TransformationController();

  // ── Scroll (continuous mode) ──────────────────────────────────────────────
  late final PageController _pageCtrl;
  bool _horizontalMode = false;

  // ── Display ───────────────────────────────────────────────────────────────
  bool _nightMode = false;
  double _nightOpacity = 0.45;
  double _brightness = 1.0;
  bool _settingsOpen = false;

  // ── Bookmarks ─────────────────────────────────────────────────────────────
  final Set<int> _bookmarks = {};

  // ── Marks ─────────────────────────────────────────────────────────────────
  MarkTool _activeTool = MarkTool.none;
  final List<PdfMark> _marks = [];
  Offset? _dragStart, _dragCurrent;

  // ── Draw (freehand strokes) ───────────────────────────────────────────────
  // Each stroke is a list of fractional-coordinate points on a specific page
  // with its own color & width.
  final Map<int, List<DrawStroke>> _drawStrokes = {}; // page → [stroke, ...]
  List<Offset> _currentStroke = [];
  Color _drawColor = Colors.red;
  double _drawWidth = 3.0;

  static const List<(String, Color)> _drawPalette = [
    ('Red', Color(0xFFF44336)),
    ('Cyan', Color(0xFF61AFEF)),
    ('Green', Color(0xFF98C379)),
    ('Amber', Color(0xFFFFC107)),
    ('Black', Color(0xFF1A1A1A)),
  ];

  // ── Undo / redo ───────────────────────────────────────────────────────────
  final List<(VoidCallback undo, VoidCallback redo)> _undoStack = [];
  final List<(VoidCallback undo, VoidCallback redo)> _redoStack = [];

  void _pushAnnotAction({
    required void Function() undo,
    required void Function() redo,
  }) {
    _undoStack.add((undo, redo));
    _redoStack.clear();
    if (_undoStack.length > 200) _undoStack.removeAt(0);
  }

  void _undoAnnotation() {
    if (_undoStack.isEmpty) return;
    final (undoFn, redoFn) = _undoStack.removeLast();
    undoFn();
    if (mounted) setState(() {});
    _redoStack.add((undoFn, redoFn));
  }

  void _redoAnnotation() {
    if (_redoStack.isEmpty) return;
    final (undoFn, redoFn) = _redoStack.removeLast();
    redoFn();
    if (mounted) setState(() {});
    _undoStack.add((undoFn, redoFn));
  }

  // ── Comments (sticky notes) ───────────────────────────────────────────────
  final List<_PdfComment> _comments = [];
  String get _commentKey => 'pdf_cm_${widget.filePath.hashCode}';

  // ── Read aloud ────────────────────────────────────────────────────────────
  bool _isSpeaking = false;
  final FlutterTts _flutterTts = FlutterTts();
  // ── Search ────────────────────────────────────────────────────────────────
  bool _searchMode = false;
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocus = FocusNode();

  // ── Prefs keys ────────────────────────────────────────────────────────────
  String get _bmKey => 'pdf_bm_${widget.filePath.hashCode}';
  String get _markKey => 'pdf_mk_${widget.filePath.hashCode}';
  String get _drawKey => 'pdf_draw_${widget.filePath.hashCode}';
  String get _startPageKey => 'pdf_pg_${widget.filePath.hashCode}';
  String get _readKey => 'pdf_rd_${widget.filePath.hashCode}';
  String get _fileName => widget.filePath.split('/').last;

  // ── Reading UX persistence ────────────────────────────────────────────────
  int _savedStartPage = 0;
  bool _readPrefsLoaded = false;

  void _persistLastPage() {
    if (!_readPrefsLoaded) return;
    SharedPreferences.getInstance().then(
      (p) => p.setInt(_startPageKey, _currentPage),
    );
  }

  void _persistDisplay() {
    if (!_readPrefsLoaded) return;
    SharedPreferences.getInstance().then((p) {
      p.setString(
        _readKey,
        jsonEncode({
          'night': _nightMode,
          'nOp': _nightOpacity,
          'br': _brightness,
          'mode': _horizontalMode ? 1 : 0,
          'tool': _activeTool.index,
          'cc': _drawColor.toARGB32(),
          'cw': _drawWidth,
        }),
      );
    });
  }

  // ── Thumbnail scrubber ─────────────────────────────────────────────────
  final ScrollController _thumbCtrl = ScrollController();
  bool _thumbSyncing = false;

  void _scrollThumbTo(int page) {
    if (_totalPages <= 0) return;
    final item = (page.clamp(1, _totalPages) - 1) * 58.0;
    Future<void>.delayed(const Duration(milliseconds: 60), () {
      if (!mounted || !_thumbCtrl.hasClients) return;
      final viewport = _thumbCtrl.position.viewportDimension;
      final target = (item - viewport / 2 + 29).clamp(
        0.0,
        _thumbCtrl.position.maxScrollExtent,
      );
      _thumbSyncing = true;
      _thumbCtrl.animateTo(
        target,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOut,
      ).whenComplete(() => _thumbSyncing = false);
    });
  }

  // ── Render resolution ─────────────────────────────────────────────────────
  static const double _renderWidth = 1080.0;

  // ── Page-anchored annotation geometry ────────────────────────────────────
  // Annotations are stored as fractions of the PAGE's on-screen rect (not the
  // whole screen), so marks stay anchored when the page is letterboxed or
  // viewed on tablets/landscape, and export proportions stay correct.
  final Map<int, double> _pageAspects = {}; // page → width/height
  final GlobalKey _pageItemKey = GlobalKey();
  final GlobalKey _viewerStackKey = GlobalKey();

  /// Screen-rect of the current page image within the root stack, or null
  /// while layout isn't ready.
  Rect? _currentPageRect() {
    final box = _pageItemKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    final stackBox = _viewerStackKey.currentContext?.findRenderObject();
    if (stackBox is! RenderBox || !stackBox.hasSize) return null;
    return box.localToGlobal(Offset.zero, ancestor: stackBox) & box.size;
  }

  /// Converts a root-stack position to fractional page coordinates.
  Offset _toPageFrac(Offset stackPos) {
    final rect = _currentPageRect();
    if (rect == null || rect.width <= 0 || rect.height <= 0) {
      final size = MediaQuery.of(context).size;
      return Offset(
        (stackPos.dx / size.width).clamp(0.0, 1.0),
        (stackPos.dy / size.height).clamp(0.0, 1.0),
      );
    }
    return Offset(
      ((stackPos.dx - rect.left) / rect.width).clamp(0.0, 1.0),
      ((stackPos.dy - rect.top) / rect.height).clamp(0.0, 1.0),
    );
  }

  @override
  void initState() {
    super.initState();
    _barAnim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
      value: 1.0,
    );
    _barFade = CurvedAnimation(parent: _barAnim, curve: Curves.easeOut);
    _pageCtrl = PageController(initialPage: 0);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    // Guarded zone: pdfx fires `assertHasPdfSupport()` as an unawaited
    // future — on platforms without a pdfx backend (desktop/test hosts) its
    // PlatformNotSupportedException would otherwise escape the reader's own
    // try/catch and crash the view before the text fallback engages.
    runZonedGuarded(() {
      _openDocument();
    }, (Object e, StackTrace st) {
      debugPrint('PDF reader: unhandled async error routed to fallback: $e');
      _tryTextFallback('$e');
    });
    _loadDraws();
    _loadComments();
  }

  @override
  void dispose() {
    _autoHideTimer?.cancel();
    _barAnim.dispose();
    _transform.dispose();
    _pageCtrl.dispose();
    _thumbCtrl.dispose();
    _searchCtrl.dispose();
    _searchFocus.dispose();
    _doc?.close();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  // ── Open document ─────────────────────────────────────────────────────────
  Future<void> _openDocument() async {
    final file = File(widget.filePath);
    if (!file.existsSync()) {
      _setError('File not found:\n${widget.filePath}');
      return;
    }
    await _loadPrefs();
    try {
      final doc = await PdfDocument.openFile(widget.filePath);
      if (!mounted) return;
      if (mounted) {
        setState(() {
        _doc = doc;
        _totalPages = doc.pagesCount;
      });
      }
      // Render first two pages eagerly
      _renderPage(1).catchError((Object e) { debugPrint('PDF error: $e'); return null; });
      if (doc.pagesCount > 1) _renderPage(2).catchError((Object e) { debugPrint('PDF error: $e'); return null; });
      // Restore last read page once the page count is known.
      final start = _savedStartPage.clamp(1, doc.pagesCount);
      if (start > 1) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _pageCtrl.jumpToPage(start - 1);
          if (mounted) setState(() => _currentPage = start);
        });
        _renderPage(start).catchError((Object e) { debugPrint('PDF error: $e'); return null; });
      }
      _scheduleAutoHide();
    } catch (e) {
      _tryTextFallback('$e');
    }
  }

  /// Renders [pageNum] (1-based) to JPEG bytes and caches them. Failed pages
  /// are remembered (with a retry affordance) instead of silently re-queued on
  /// every build — the old behaviour looped renders forever on render errors.
  Future<Uint8List?> _renderPage(int pageNum) async {
    if (_doc == null) return null;
    if (pageNum < 1 || pageNum > _totalPages) return null;
    if (_pageCache.containsKey(pageNum)) return _pageCache[pageNum];
    if (_rendering.contains(pageNum)) return null;
    _rendering.add(pageNum);
    try {
      final page = await _doc!.getPage(pageNum);
      _pageAspects[pageNum] = page.width / page.height;
      final aspectRatio = page.height / page.width;
      final img = await page.render(
        width: _renderWidth,
        height: _renderWidth * aspectRatio,
        format: PdfPageImageFormat.jpeg,
        backgroundColor: '#FFFFFF',
        quality: 90,
      );
      await page.close();
      if (img == null || img.bytes.isEmpty) {
        if (mounted) setState(() => _failedPages.add(pageNum));
        return null;
      }
      final bytes = img.bytes;
      if (mounted) {
        setState(() {
          _pageCache[pageNum] = bytes;
          _failedPages.remove(pageNum);
        });
      }
      return bytes;
    } catch (_) {
      if (mounted) setState(() => _failedPages.add(pageNum));
      return null;
    } finally {
      _rendering.remove(pageNum);
    }
  }

  void _preloadAround(int page) {
    for (
      int i = (page - 1).clamp(1, _totalPages);
      i <= (page + 2).clamp(1, _totalPages);
      i++
    ) {
      _renderPage(i).catchError((Object e) { debugPrint('PDF error: $e'); return null; });
    }
  }

  // ── Prefs ─────────────────────────────────────────────────────────────────
  Future<void> _loadPrefs() async {
    final p = await SharedPreferences.getInstance();
    final bm = p.getStringList(_bmKey) ?? [];
    final ms = p.getStringList(_markKey) ?? [];
    if (!mounted) return;
    var startPage = p.getInt(_startPageKey) ?? 0;
    var night = false, nOp = 0.45, br = 1.0;
    var mode = 0, tool = 0, cc = 0xFFF44336, cw = 3.0;
    try {
      final raw = p.getString(_readKey);
      if (raw != null) {
        final j = jsonDecode(raw) as Map<String, dynamic>;
        night = (j['night'] as bool?) ?? false;
        nOp = ((j['nOp'] as num?) ?? 0.45).toDouble().clamp(0.1, 0.8);
        br = ((j['br'] as num?) ?? 1.0).toDouble().clamp(0.2, 1.0);
        mode = (j['mode'] as int?) ?? 0;
        tool = (j['tool'] as int?) ?? 0;
        cc = (j['cc'] as int?) ?? 0xFFF44336;
        cw = ((j['cw'] as num?) ?? 3.0).toDouble().clamp(1.0, 8.0);
      }
    } catch (_) {}
    if (mounted) {
      setState(() {
      _bookmarks.addAll(
        bm.map((s) => int.tryParse(s) ?? 0).where((x) => x > 0),
      );
      for (final raw in ms) {
        try {
          _marks.add(PdfMark.fromJson(jsonDecode(raw) as Map<String, dynamic>));
        } catch (_) {}
      }
      _savedStartPage = startPage;
      final restartMode = (mode == 1) != _horizontalMode;
      _horizontalMode = mode == 1;
      if (restartMode) {
        _pageCache.clear();
        _rendering.clear();
        _failedPages.clear();
      }
      _nightMode = night;
      _nightOpacity = nOp;
      _brightness = br;
      _activeTool = MarkTool.values[tool.clamp(0, MarkTool.values.length - 1)];
      if (_activeTool != MarkTool.none) _barsVisible = true;
      _drawColor = Color(cc);
      _drawWidth = cw;
      _readPrefsLoaded = true;
    });
    }
    _scheduleAutoHide();
  }

  Future<void> _saveBookmarks() async {
    final p = await SharedPreferences.getInstance();
    await p.setStringList(_bmKey, _bookmarks.map((x) => '$x').toList());
  }

  Future<void> _saveMarks() async {
    final p = await SharedPreferences.getInstance();
    await p.setStringList(
      _markKey,
      _marks.map((m) => jsonEncode(m.toJson())).toList(),
    );
  }

  /// Persists freehand strokes per page: JSON map shaped
  /// { "page": [ { "c": colorARGB, "w": width, "p": [x, y, … fractional] }, … ] }.
  /// Legacy format (flat [x,y] arrays, red/3px default) is handled on load.
  Future<void> _saveDraws() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _drawKey,
      jsonEncode(_drawStrokes.map(
        (page, strokes) => MapEntry(
          page.toString(),
          strokes
              .map((s) => {
                    'c': s.color.toARGB32(),
                    'w': s.width,
                    'p': s.points
                        .map((o) => [o.dx, o.dy])
                        .expand((xy) => xy)
                        .toList(),
                  })
              .toList(),
        ),
      )),
    );
  }

  Future<void> _loadDraws() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_drawKey);
      if (raw == null) return;
      final map = jsonDecode(raw) as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        for (final entry in map.entries) {
          final page = int.tryParse(entry.key);
          if (page == null || page <= 0) continue;
          final strokes = <DrawStroke>[];
          for (final strokeJson in (entry.value as List)) {
            // New format: {"c": int, "w": double, "p": [x, y, …]}
            if (strokeJson is Map<String, dynamic>) {
              final flat = (strokeJson['p'] as List? ?? const [])
                  .map((o) => (o as num).toDouble())
                  .toList();
              final pts = <Offset>[];
              for (var i = 0; i + 1 < flat.length; i += 2) {
                pts.add(Offset(
                  flat[i].clamp(0.0, 1.0),
                  flat[i + 1].clamp(0.0, 1.0),
                ));
              }
              if (pts.length > 1) {
                strokes.add(DrawStroke(
                  pts,
                  Color((strokeJson['c'] as int?) ?? 0xFFF44336),
                  ((strokeJson['w'] as num?) ?? 3.0).toDouble().clamp(1.0, 8.0),
                ));
              }
            } else if (strokeJson is List) {
              // Legacy flat [x, y, x, y, …] array.
              final flat = strokeJson
                  .map((o) => (o as num).toDouble())
                  .toList();
              final pts = <Offset>[];
              for (var i = 0; i + 1 < flat.length; i += 2) {
                pts.add(Offset(
                  flat[i].clamp(0.0, 1.0),
                  flat[i + 1].clamp(0.0, 1.0),
                ));
              }
              if (pts.length > 1) {
                strokes.add(DrawStroke(pts, Colors.red, 3.0));
              }
            }
          }
          if (strokes.isNotEmpty) _drawStrokes[page] = strokes;
        }
      });
    } catch (e) {
      debugPrint('PdfReader: load draws failed: $e');
    }
  }

  // ── Bookmarks ─────────────────────────────────────────────────────────────
  void _toggleBookmark() {
    if (mounted) {
      setState(
      () => _bookmarks.contains(_currentPage)
          ? _bookmarks.remove(_currentPage)
          : _bookmarks.add(_currentPage),
    );
    }
    _saveBookmarks();
    _toast(
      _bookmarks.contains(_currentPage)
          ? 'Bookmarked page $_currentPage'
          : 'Bookmark removed',
    );
  }

  // ── Marks ─────────────────────────────────────────────────────────────────
  void _selectTool(MarkTool t) {
    if (mounted) setState(() => _activeTool = _activeTool == t ? MarkTool.none : t);
    _persistDisplay();
    _activeTool != MarkTool.none
        ? _autoHideTimer?.cancel()
        : _scheduleAutoHide();
  }

  void _onMarkEnd(DragEndDetails d) {
    if (_activeTool == MarkTool.draw) {
      // Commit the current freehand stroke.
      if (_currentStroke.length > 1) {
        final fracStroke = _currentStroke.map(_toPageFrac).toList();
        final stroke =
            DrawStroke(fracStroke, _drawColor, _drawWidth);
        final page = _currentPage;
        if (mounted) {
          setState(() {
          _drawStrokes.putIfAbsent(page, () => []).add(stroke);
          _currentStroke = [];
        });
        }
        _saveDraws();
        _pushAnnotAction(
          undo: () {
            if (mounted) setState(() => _drawStrokes[page]?.remove(stroke));
            _saveDraws();
          },
          redo: () {
            if (mounted) {
              setState(() => _drawStrokes.putIfAbsent(page, () => []).add(stroke));
            }
            _saveDraws();
          },
        );
        if (mounted) setState(() {});
      } else {
        if (mounted) setState(() => _currentStroke = []);
      }
      return;
    }

    if (_activeTool == MarkTool.none ||
        _dragStart == null ||
        _dragCurrent == null) {
      return;
    }
    Offset toFrac(Offset o) => _toPageFrac(o);
    if (_activeTool == MarkTool.eraser) {
      final r = Rect.fromPoints(
        toFrac(_dragStart!),
        toFrac(_dragCurrent!),
      ).inflate(0.02);
      // Capture what the eraser removes so long-press-less undo can restore.
      final removedMarkObjs =
          _marks.where((m) => m.page == _currentPage).toList();
      final removedStrokeObjs = List<DrawStroke>.from(
        _drawStrokes[_currentPage] ?? const <DrawStroke>[],
      );
      if (mounted) {
        setState(
        () => _marks.removeWhere(
          (m) =>
              m.page == _currentPage &&
              r.overlaps(Rect.fromPoints(m.start, m.end).inflate(0.01)),
        ),
      );
      }
      // Also erase draw strokes that start in the eraser rect.
      if (_drawStrokes.containsKey(_currentPage)) {
        if (mounted) {
          setState(() {
          _drawStrokes[_currentPage]!.removeWhere((stroke) {
            if (stroke.points.isEmpty) return false;
            final first = stroke.points.first;
            return r.contains(first);
          });
        });
        _saveDraws();
        }
      }
      final keptMarkObjs =
          List<PdfMark>.from(_marks.where((m) => m.page == _currentPage));
      final erasedMarks = removedMarkObjs
          .where((m) => !keptMarkObjs.contains(m))
          .toList();
      final keptStrokeObjs = List<DrawStroke>.from(
        _drawStrokes[_currentPage] ?? const <DrawStroke>[],
      );
      final erasedStrokes = removedStrokeObjs
          .where((s) => !keptStrokeObjs.contains(s))
          .toList();
      if (erasedMarks.isEmpty && erasedStrokes.isEmpty) {
        _saveMarks();
        if (mounted) {
          setState(() {
          _dragStart = null;
          _dragCurrent = null;
        });
        }
        return;
      }
      final page = _currentPage;
      _saveMarks();
      _pushAnnotAction(
        undo: () {
          if (mounted) {
            setState(() {
              for (final m in erasedMarks) {
                if (!_marks.contains(m)) _marks.add(m);
              }
              if (erasedStrokes.isNotEmpty) {
                _drawStrokes
                    .putIfAbsent(page, () => [])
                    .addAll(erasedStrokes);
              }
            });
          }
          _saveMarks();
          _saveDraws();
        },
        redo: () {
          if (mounted) {
            setState(() {
              _marks.removeWhere(erasedMarks.contains);
              _drawStrokes[page]?.removeWhere(erasedStrokes.contains);
            });
          }
          _saveMarks();
          _saveDraws();
        },
      );
    } else {
      final mark = PdfMark(
        page: _currentPage,
        start: toFrac(_dragStart!),
        end: toFrac(_dragCurrent!),
        tool: _activeTool,
      );
      if (mounted) setState(() => _marks.add(mark));
      _persistLastPage();
      _pushAnnotAction(
        undo: () {
          if (mounted) setState(() => _marks.remove(mark));
          _saveMarks();
        },
        redo: () {
          if (mounted) {
            setState(() {
              if (!_marks.contains(mark)) _marks.add(mark);
            });
          }
          _saveMarks();
        },
      );
    }
    _saveMarks();
    if (mounted) {
      setState(() {
      _dragStart = null;
      _dragCurrent = null;
    });
    }
    if (mounted) setState(() {});
  }

  // ── Draw stroke live tracking ─────────────────────────────────────────────
  void _onDrawUpdate(DragUpdateDetails d) {
    if (_activeTool != MarkTool.draw) return;
    if (mounted) setState(() => _currentStroke.add(d.localPosition));
  }

  // ── Comment tap ───────────────────────────────────────────────────────────
  Future<void> _onCommentTap(Offset position) async {
    if (_activeTool != MarkTool.comment) return;
    final fracPos = _toPageFrac(position);

    // Tapping an existing note (even while the Comment tool is active — the
    // gesture layer sits above the pins and would otherwise swallow the tap)
    // opens its editor instead of stacking a second note on top of it.
    for (final c in _comments.where((c) => c.page == _currentPage)) {
      if ((c.position - fracPos).distance < 0.055) {
        _showCommentDetail(c);
        return;
      }
    }

    final ctrl = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: const Color(0xFF2C2C2C),
        title: const Text('Add Comment', style: TextStyle(color: Colors.white)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLines: 4,
          style: const TextStyle(color: Colors.white),
          decoration: InputDecoration(
            hintText: 'Type your comment…',
            hintStyle: TextStyle(color: Colors.white38),
            filled: true,
            fillColor: Colors.white10,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel', style: TextStyle(color: Colors.white54)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, ctrl.text.trim()),
            child: const Text('Add', style: TextStyle(color: Color(0xFF61AFEF))),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (text != null && text.isNotEmpty) {
      final comment = _PdfComment(
        page: _currentPage,
        position: fracPos,
        text: text,
      );
      if (mounted) {
        setState(() {
        _comments.add(comment);
      });
      }
      _saveComments();
      _pushAnnotAction(
        undo: () {
          if (mounted) setState(() => _comments.remove(comment));
          _saveComments();
        },
        redo: () {
          if (mounted) setState(() {
            if (!_comments.contains(comment)) _comments.add(comment);
          });
          _saveComments();
        },
      );
    }
  }

  void _saveComments() async {
    final prefs = await SharedPreferences.getInstance();
    final json = _comments.map((c) => c.toJson()).toList();
    await prefs.setString(_commentKey, jsonEncode(json));
  }

  Future<void> _loadComments() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_commentKey);
    if (raw == null) return;
    try {
      final list = jsonDecode(raw) as List;
      if (mounted) {
        setState(() {
        _comments
          ..clear()
          ..addAll(list.map((e) => _PdfComment.fromJson(e as Map<String, dynamic>)));
      });
      }
    } catch (_) {}
  }

  void _showCommentDetail(_PdfComment comment) {
    showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: const Color(0xFF2C2C2C),
        title: const Text('Comment', style: TextStyle(color: Colors.white)),
        content: Text(comment.text, style: const TextStyle(color: Colors.white70)),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              _editComment(comment);
            },
            child: const Text('Edit', style: TextStyle(color: Colors.lightBlueAccent)),
          ),
          TextButton(
            onPressed: () {
              if (mounted) {
                setState(() {
                  _comments.remove(comment);
                  _pushAnnotAction(
                    undo: () {
                      if (mounted) {
                        setState(() {
                          if (!_comments.contains(comment)) {
                            _comments.add(comment);
                          }
                        });
                      }
                      _saveComments();
                    },
                    redo: () {
                      if (mounted) setState(() => _comments.remove(comment));
                      _saveComments();
                    },
                  );
                });
              }
              Navigator.pop(context);
            },
            child: const Text('Delete', style: TextStyle(color: Colors.redAccent)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close', style: TextStyle(color: Color(0xFF61AFEF))),
          ),
        ],
      ),
    );
  }

  /// Edits the text of an existing sticky note.
  Future<void> _editComment(_PdfComment comment) async {
    final ctrl = TextEditingController(text: comment.text);
    final text = await showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: const Color(0xFF2C2C2C),
        title: const Text('Edit Comment', style: TextStyle(color: Colors.white)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLines: 4,
          style: const TextStyle(color: Colors.white),
          decoration: InputDecoration(
            hintText: 'Type your comment…',
            hintStyle: TextStyle(color: Colors.white38),
            filled: true,
            fillColor: Colors.white10,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel', style: TextStyle(color: Colors.white54)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, ctrl.text.trim()),
            child: const Text('Save', style: TextStyle(color: Color(0xFF61AFEF))),
          ),
        ],
      ),
    );
    ctrl.dispose();
    final idx = _comments.indexOf(comment);
    if (text == null || text.isEmpty || idx < 0) return;
    final updated = _PdfComment(
      page: comment.page,
      position: comment.position,
      text: text,
    );
    if (mounted) {
      setState(() => _comments[idx] = updated);
    }
    _saveComments();
    _pushAnnotAction(
      undo: () {
        if (mounted) setState(() => _comments[idx] = comment);
        _saveComments();
      },
      redo: () {
        if (mounted) setState(() => _comments[idx] = updated);
        _saveComments();
      },
    );
  }

  // ── Long-press select & delete ────────────────────────────────────────────

  /// Long-press anywhere on the page: picks the topmost annotation under the
  /// finger (note → stroke → mark) and offers delete (plus edit for notes).
  Future<void> _handleSelectAt(Offset position) async {
    final frac = _toPageFrac(position);

    // Sticky note first (they sit on top).
    for (final c in _comments.where((c) => c.page == _currentPage)) {
      if ((c.position - frac).distance < 0.055) {
        _showCommentDetail(c);
        return;
      }
    }

    // Freehand stroke: any point near the finger (topmost stroke wins).
    for (final stroke in (_drawStrokes[_currentPage] ?? const <DrawStroke>[])
        .reversed) {
      for (final pt in stroke.points) {
        if ((pt - frac).distance < 0.04) {
          _showStrokeSelectionSheet(stroke);
          return;
        }
      }
    }

    // Highlight / underline marker.
    for (final m in _marks.reversed) {
      if (m.page != _currentPage) continue;
      if (Rect.fromPoints(m.start, m.end)
          .inflate(0.02)
          .contains(frac)) {
        _showMarkSelectionSheet(m);
        return;
      }
    }

    _toast('Nothing under finger — long-press a mark, stroke, or note');
  }

  void _showStrokeSelectionSheet(DrawStroke stroke) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF1E1E1E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(14),
              child: Text(
                'Freehand stroke',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.redAccent),
              title: const Text('Delete stroke',
                  style: TextStyle(color: Colors.white)),
              onTap: () {
                Navigator.pop(context);
                _deleteStroke(stroke);
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    ).then((_) => _scheduleAutoHide());
  }

  void _deleteStroke(DrawStroke stroke) {
    final page = _currentPage;
    if (mounted) setState(() => _drawStrokes[page]?.remove(stroke));
    _saveDraws();
    _pushAnnotAction(
      undo: () {
        if (mounted) {
          setState(() {
            if (!(_drawStrokes[page]?.contains(stroke) ?? false)) {
              _drawStrokes.putIfAbsent(page, () => []).add(stroke);
            }
          });
        }
        _saveDraws();
      },
      redo: () {
        if (mounted) setState(() => _drawStrokes[page]?.remove(stroke));
        _saveDraws();
      },
    );
    if (mounted) setState(() {});
  }

  void _showMarkSelectionSheet(PdfMark mark) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF1E1E1E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: Text(
                mark.tool == MarkTool.highlight
                    ? 'Highlight mark'
                    : 'Underline mark',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.redAccent),
              title: const Text('Delete mark',
                  style: TextStyle(color: Colors.white)),
              onTap: () {
                Navigator.pop(context);
                _deleteMark(mark);
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    ).then((_) => _scheduleAutoHide());
  }

  void _deleteMark(PdfMark mark) {
    if (mounted) setState(() => _marks.remove(mark));
    _saveMarks();
    _pushAnnotAction(
      undo: () {
        if (mounted) {
          setState(() {
            if (!_marks.contains(mark)) _marks.add(mark);
          });
        }
        _saveMarks();
      },
      redo: () {
        if (mounted) setState(() => _marks.remove(mark));
        _saveMarks();
      },
    );
    if (mounted) setState(() {});
  }

  // ── Read Aloud ────────────────────────────────────────────────────────────
    Future<void> _toggleReadAloud() async {
    if (_isSpeaking) {
      if (mounted) setState(() => _isSpeaking = false);
      await _flutterTts.stop();
      _toast('Read aloud stopped');
      return;
    }
    
    final ps = PointsService.instance;
    bool proceeded = false;
    await AdManager.gateFeature(
      context: context,
      cost: 15,
      actionName: 'Read Aloud (TTS)',
      spendAction: () => ps.spendTTS(),
      onSuccess: () => proceeded = true,
    );
    if (!proceeded) return;

    if (mounted) setState(() => _isSpeaking = true);
    _toast('Preparing text...');
    
    try {
      final bytes = await File(widget.filePath).readAsBytes();
      final syncDoc = sync_pdf.PdfDocument(inputBytes: bytes);
      final extractor = sync_pdf.PdfTextExtractor(syncDoc);
      final text = extractor.extractText(startPageIndex: _currentPage - 1, endPageIndex: _currentPage - 1);
      syncDoc.dispose();

      if (text.trim().isEmpty) {
        _toast('No text found on this page');
        if (mounted) setState(() => _isSpeaking = false);
        return;
      }

      await _flutterTts.setLanguage('en-US');
      await _flutterTts.setSpeechRate(0.5);
      await _flutterTts.setVolume(1.0);
      await _flutterTts.setPitch(1.0);
      
      _flutterTts.setCompletionHandler(() {
        if (mounted) setState(() => _isSpeaking = false);
      });

      await _flutterTts.speak(text);
      
    } catch (e) {
      _toast('Error extracting text');
      if (mounted) setState(() => _isSpeaking = false);
    }
  }

  // ── Extract pages ─────────────────────────────────────────────────────────
  /// Parses a spec like `1-3, 5, 9` into a sorted, de-duplicated page list
  /// valid for this document; returns null if the spec is unusable.
  List<int>? _parsePageRanges(String spec) {
    final pages = <int>{};
    for (final rawPart in spec.split(',')) {
      final part = rawPart.trim();
      if (part.isEmpty) continue;
      final rangeMatch = RegExp(r'^(\d+)\s*-\s*(\d+)$').firstMatch(part);
      if (rangeMatch != null) {
        final a = int.tryParse(rangeMatch.group(1)!);
        final b = int.tryParse(rangeMatch.group(2)!);
        if (a == null || b == null || a < 1 || b < a) return null;
        if (b > _totalPages) return null;
        for (var i = a; i <= b; i++) {
          pages.add(i);
        }
      } else {
        final n = int.tryParse(part);
        if (n == null || n < 1 || n > _totalPages) return null;
        pages.add(n);
      }
    }
    if (pages.isEmpty) return null;
    return pages.toList()..sort();
  }

  Future<String?> _askPageRange() async {
    final tec = TextEditingController(text: '$_currentPage');
    return showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: const Color(0xFF1E1E1E),
        title: const Text('Pages to extract',
            style: TextStyle(color: Colors.white)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'e.g. 1-3, 5, 9  (via 1 – $_totalPages)',
              style: const TextStyle(color: Colors.white38, fontSize: 11),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: tec,
              autofocus: true,
              keyboardType: TextInputType.text,
              style: const TextStyle(color: Colors.white),
              decoration: const InputDecoration(
                enabledBorder: OutlineInputBorder(
                  borderSide: BorderSide(color: Colors.white24),
                ),
                focusedBorder: OutlineInputBorder(
                  borderSide: BorderSide(color: Colors.lightBlueAccent),
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel',
                style: TextStyle(color: Colors.white54)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Colors.lightBlueAccent,
            ),
            onPressed: () => Navigator.pop(context, tec.text.trim()),
            child: const Text('Extract',
                style: TextStyle(color: Colors.black)),
          ),
        ],
      ),
    );
  }

  /// Builds a '<stem>_u1.pdf'-style path avoiding name collisions.
  String _uniquePath(String dir, String name) {
    var out = p.join(dir, name);
    var n = 1;
    while (File(out).existsSync()) {
      out = p.join(dir, '${p.basenameWithoutExtension(name)}_u${n++}.pdf');
    }
    return out;
  }

  Future<void> _extractPages() async {
    if (_doc == null || _totalPages == 0) {
      _toast('PDF is still loading — try again in a moment');
      return;
    }
    _autoHideTimer?.cancel();
    final spec = await _askPageRange();
    if (spec == null || spec.isEmpty) return;
    final pages = _parsePageRanges(spec);
    if (pages == null || pages.isEmpty) {
      _toast('Invalid pages "$spec"');
      return;
    }
    _toast('Extracting ${pages.length} pages…');
    try {
      final pdf = pw.Document();
      for (final pg in pages) {
        final page = await _doc!.getPage(pg);
        final w = page.width.toInt().clamp(800, 2400);
        final h = (page.height * w / page.width).toInt().clamp(800, 3400);
        final img = await page.render(
          width: w.toDouble(),
          height: h.toDouble(),
          format: PdfPageImageFormat.jpeg,
          quality: 95,
          backgroundColor: '#FFFFFF',
        );
        await page.close();
        if (img == null || img.bytes.isEmpty) continue;
        final mem = pw.MemoryImage(img.bytes);
        pdf.addPage(pw.Page(
          pageFormat: PdfPageFormat(w.toDouble(), h.toDouble()),
          margin: pw.EdgeInsets.zero,
          build: (_) => pw.Image(mem, fit: pw.BoxFit.fill),
        ));
      }
      final stem = p.basenameWithoutExtension(widget.filePath);
      final dir = p.dirname(widget.filePath);
      final first = pages.first;
      final last = pages.last;
      final outPath = _uniquePath(
        dir,
        '${stem}_extracted_p$first-$last.pdf',
      );
      final bytes = await pdf.save();
      await File(outPath).writeAsBytes(bytes, flush: true);
      if (mounted) _toast('Saved: ${p.basename(outPath)}');
    } catch (e) {
      if (mounted) _toast('Extraction failed: $e');
    }
  }

  // ── Merge another PDF after the current page ──────────────────────────────
  Future<void> _mergePdf() async {
    if (_doc == null || _totalPages == 0) {
      _toast('PDF is still loading — try again in a moment');
      return;
    }
    _autoHideTimer?.cancel();
    final picked = <String>[];
    try {
      final result = await Navigator.push<List<String>>(
        context,
        MaterialPageRoute(
          builder: (_) => const FilePickerScreen(allowMultiple: false),
        ),
      );
      if (result != null && result.isNotEmpty) picked.addAll(result);
    } catch (e) {
      debugPrint('PdfReader: merge picker failed: $e');
    }
    if (picked.isEmpty) return;
    final otherPath = picked.first;
    if (p.absolute(otherPath) == p.absolute(widget.filePath)) {
      _toast("Can't merge a document into itself");
      return;
    }
    _toast('Merging…');
    PdfDocument? other;
    try {
      other = await PdfDocument.openFile(otherPath);
      final pwOut = pw.Document();
      // Current document pages first.
      for (var i = 1; i <= _totalPages; i++) {
        final page = await _doc!.getPage(i);
        final w = page.width.toInt().clamp(800, 2400);
        final h = (page.height * w / page.width).toInt().clamp(800, 3400);
        final img = await page.render(
          width: w.toDouble(),
          height: h.toDouble(),
          format: PdfPageImageFormat.jpeg,
          quality: 95,
          backgroundColor: '#FFFFFF',
        );
        await page.close();
        if (img == null || img.bytes.isEmpty) continue;
        pwOut.addPage(pw.Page(
          pageFormat: PdfPageFormat(w.toDouble(), h.toDouble()),
          margin: pw.EdgeInsets.zero,
          build: (_) => pw.Image(pw.MemoryImage(img.bytes), fit: pw.BoxFit.fill),
        ));
      }
      // Then the other document.
      for (var i = 1; i <= other.pagesCount; i++) {
        final page = await other.getPage(i);
        final w = page.width.toInt().clamp(800, 2400);
        final h = (page.height * w / page.width).toInt().clamp(800, 3400);
        final img = await page.render(
          width: w.toDouble(),
          height: h.toDouble(),
          format: PdfPageImageFormat.jpeg,
          quality: 95,
          backgroundColor: '#FFFFFF',
        );
        await page.close();
        if (img == null || img.bytes.isEmpty) continue;
        pwOut.addPage(pw.Page(
          pageFormat: PdfPageFormat(w.toDouble(), h.toDouble()),
          margin: pw.EdgeInsets.zero,
          build: (_) => pw.Image(pw.MemoryImage(img.bytes), fit: pw.BoxFit.fill),
        ));
      }
      await other.close();
      other = null;

      final stem = p.basenameWithoutExtension(widget.filePath);
      final dir = p.dirname(widget.filePath);
      final outPath = _uniquePath(dir, '${stem}_merged.pdf');
      final bytes = await pwOut.save();
      await File(outPath).writeAsBytes(bytes, flush: true);
      if (mounted) {
        _toast('Merged file saved: ${p.basename(outPath)}');
      }
    } catch (e) {
      debugPrint('PdfReader: merge failed: $e');
      if (mounted) _toast('Merge failed: $e');
      try {
        await other?.close();
      } catch (_) {}
    }
  }

  // ── Compress PDF ──────────────────────────────────────────────────────────
  Future<void> _compressPdf() async {
    if (_doc == null) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: const Color(0xFF2C2C2C),
        title: const Text('Compress PDF', style: TextStyle(color: Colors.white)),
        content: const Text(
          'This will re-render all pages at 72 DPI and save a compressed copy next to the original.\n\nFor a 100-page document this may take 30–60 seconds.',
          style: TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel', style: TextStyle(color: Colors.white54)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Compress', style: TextStyle(color: Color(0xFF98C379))),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    _toast('Compressing… this may take a moment');
    try {
      final stem = p.basenameWithoutExtension(widget.filePath);
      final dir = p.dirname(widget.filePath);
      final outPath = p.join(dir, '${stem}_compressed.pdf');
      final pdf = pw.Document();
      for (int i = 1; i <= _totalPages; i++) {
        final page = await _doc!.getPage(i);
        final rendered = await page.render(
          width: page.width * 0.5,  // ~72 DPI (half of default 144 DPI)
          height: page.height * 0.5,
          format: PdfPageImageFormat.jpeg,
          quality: 65,
        );
        await page.close();
        if (rendered?.bytes == null) continue;
        final image = pw.MemoryImage(rendered!.bytes);
        pdf.addPage(pw.Page(
          pageFormat: PdfPageFormat(page.width, page.height),
          build: (_) => pw.Image(image),
        ));
      }
      final bytes = await pdf.save();
      await File(outPath).writeAsBytes(bytes);
      if (!mounted) return;
      final originalSize = File(widget.filePath).lengthSync();
      final newSize = bytes.length;
      final saved = ((1 - newSize / originalSize) * 100).round();
      _toast('Saved: $outPath ($saved% smaller)');
    } catch (e) {
      if (mounted) _toast('Compression failed: $e');
    }
  }

  // ── Password Protect ──────────────────────────────────────────────────────
  Future<void> _passwordProtect() async {
    final password = await showDialog<String>(
      context: context,
      builder: (ctx) {
        String input = '';
        return AlertDialog(
          backgroundColor: ctx.appBgDark,
          title: Text('Protect PDF', style: TextStyle(color: ctx.appFg)),
          content: TextField(
            autofocus: true,
            obscureText: true,
            style: TextStyle(color: ctx.appFg),
            decoration: InputDecoration(
              hintText: 'Enter password',
              hintStyle: TextStyle(color: ctx.appFgDim),
              enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: ctx.appFgDim)),
              focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: ctx.appCyan)),
            ),
            onChanged: (v) => input = v,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text('Cancel', style: TextStyle(color: ctx.appFgDim)),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, input),
              child: Text('Protect', style: TextStyle(color: ctx.appCyan)),
            ),
          ],
        );
      },
    );

    if (password == null || password.isEmpty) return;

    try {
      final bytes = await File(widget.filePath).readAsBytes();
      final document = sync_pdf.PdfDocument(inputBytes: bytes);
      
      final security = document.security;
      security.userPassword = password;
      security.ownerPassword = password;
      security.algorithm = sync_pdf.PdfEncryptionAlgorithm.rc4x128Bit;
      
      final outBytes = await document.save();
      document.dispose();
      
      final outName = '${p.basenameWithoutExtension(widget.filePath)}_protected.pdf';
      final outPath = p.join(p.dirname(widget.filePath), outName);
      
      await File(outPath).writeAsBytes(outBytes);
      if (mounted) _toast('Protected PDF saved to $outPath');
    } catch (e) {
      if (mounted) _toast('Failed to protect: $e');
    }
  }

  // ── Chrome ────────────────────────────────────────────────────────────────
  void _onTap() {
    if (_settingsOpen) {
      if (mounted) setState(() => _settingsOpen = false);
      return;
    }
    if (_activeTool != MarkTool.none) return;
    _barsVisible ? _hideBars() : _showBars();
  }

  void _showBars() {
    _barAnim.forward();
    if (mounted) setState(() => _barsVisible = true);
    _scheduleAutoHide();
  }

  void _hideBars() {
    _barAnim.reverse();
    if (mounted) setState(() => _barsVisible = false);
  }

  void _scheduleAutoHide() {
    _autoHideTimer?.cancel();
    if (_activeTool != MarkTool.none || _settingsOpen) return;
    _autoHideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && !_settingsOpen) _hideBars();
    });
  }

  // ── Navigation ────────────────────────────────────────────────────────────
  void _goToPage(int page) {
    page = page.clamp(1, _totalPages);
    if (page == _currentPage) return;
    if (mounted) setState(() => _currentPage = page);
    _pageCtrl.animateToPage(
      page - 1,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
    );
    _persistLastPage();
    _scrollThumbTo(page);
    _preloadAround(page);
  }

  // ── Helpers ───────────────────────────────────────────────────────────────
  void _toast(String msg) {
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.only(bottom: 80, left: 24, right: 24),
      ),
    );
  }

  void _setError(String msg) {
    if (mounted) setState(() => _error = msg);
  }

  void _tryTextFallback(String reason) {
    final text = DocConverter.extractPdfText(widget.filePath);
    if (text != null && text.trim().isNotEmpty) {
      if (mounted) {
        if (mounted) {
          setState(() {
          _textFallback = text;
          _usedFallback = true;
        });
        }
      }
    } else {
      _setError('Cannot open this PDF.\n$reason');
    }
  }

  bool _exportingMarks = false;

  Future<void> _exportMarks() async {
    if (_exportingMarks) return;
    if (_marks.isEmpty) {
      _toast('Mark something first - nothing to save yet');
      return;
    }
    if (_doc == null) {
      _toast('PDF is still loading - try again in a moment');
      return;
    }
    if (mounted) setState(() => _exportingMarks = true);
    _toast('Saving marks into PDF...');
    String? outPath;
    try {
      outPath = await _buildMarkedPdf();
    } catch (e) {
      debugPrint('PdfReader: export marks failed: $e');
    }
    if (!mounted) return;
    if (mounted) setState(() => _exportingMarks = false);
    if (outPath == null) {
      _toast('Could not save - try again');
      return;
    }

    // Clear marks and freehand strokes since they are now embedded in the file
    if (mounted) {
      setState(() {
        _marks.clear();
        _drawStrokes.clear();
      });
    }
    await _saveMarks();
    await _saveDraws();

    _toast('Saved to original file successfully');

    // Reload the document to show the embedded marks
    _restartInMode(_horizontalMode);
  }

  /// Creates a new PDF with marks embedded in the page content.
  /// The resulting PDF can be opened in any PDF viewer and marks will be visible.
  ///
  /// This renders each page to an image, draws the marks on the image,
  /// and creates a new PDF with those marked images.
  Future<String?> _buildMarkedPdf() async {
    final doc = _doc;
    if (doc == null || _totalPages <= 0) return null;

    // Group marks by page
    final byPage = <int, List<PdfMark>>{};
    for (final m in _marks) {
      (byPage[m.page] ??= <PdfMark>[]).add(m);
    }
    final strokesByPage = _drawStrokes;
    final commentsByPage = <int, List<_PdfComment>>{};
    for (final c in _comments) {
      (commentsByPage[c.page] ??= <_PdfComment>[]).add(c);
    }

    // Create new PDF document
    final out = pw.Document();
    var rendered = 0;

    for (var pageNum = 1; pageNum <= _totalPages; pageNum++) {
      PdfPage? page;
      try {
        page = await doc.getPage(pageNum);

        // Render page at high resolution
        final w = page.width.toInt().clamp(800, 2400);
        final h = (page.height * w / page.width).toInt().clamp(800, 3400);

        final img = await page.render(
          width: w.toDouble(),
          height: h.toDouble(),
          format: PdfPageImageFormat.jpeg,
          quality: 98,
          backgroundColor: '#FFFFFF',
        );

        if (img == null || img.bytes.isEmpty) {
          debugPrint('PdfReader: export skipped page $pageNum (render empty)');
          continue;
        }

        // Get marks / drawings / comments for this page and paint them on
        // the image.
        final marks = byPage[pageNum] ?? const <PdfMark>[];
        final strokes = strokesByPage[pageNum] ?? const <DrawStroke>[];
        final comments = commentsByPage[pageNum] ?? const <_PdfComment>[];
        final hasOverlay =
            marks.isNotEmpty || strokes.isNotEmpty || comments.isNotEmpty;
        final bytes = !hasOverlay
            ? img.bytes
            : await _paintMarksOnJpeg(
                img.bytes,
                marks,
                strokes,
                comments,
                w.toDouble(),
                h.toDouble(),
              );

        // Add marked page to PDF
        final mem = pw.MemoryImage(bytes);
        out.addPage(
          pw.Page(
            pageFormat: PdfPageFormat(w.toDouble(), h.toDouble()),
            margin: pw.EdgeInsets.zero,
            build: (_) => pw.Image(mem, fit: pw.BoxFit.fill),
          ),
        );

        rendered++;

        // Keep UI responsive for large PDFs
        if (mounted && _totalPages > 10 && rendered % 10 == 0) {
          _toast('Saving... $rendered/$_totalPages pages');
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
      } catch (e) {
        debugPrint('PdfReader: export skipped page $pageNum: $e');
        continue;
      } finally {
        try {
          await page?.close();
        } catch (_) {}
      }
    }

    if (rendered == 0) return null;

    // Save the PDF
    final bytes = await out.save();

    // Save to the original file to persist marks across devices
    var outPath = widget.filePath;

    try {
      await File(outPath).writeAsBytes(bytes, flush: true);
    } catch (e) {
      debugPrint('PdfReader: export to original failed, using cache: $e');
      final cache = await getTemporaryDirectory();
      final stem = p.basenameWithoutExtension(widget.filePath);
      outPath = p.join(cache.path, '${stem}_marked.pdf');
      await File(outPath).writeAsBytes(bytes, flush: true);
    }

    return outPath;
  }

  Future<Uint8List> _paintMarksOnJpeg(
    Uint8List bytes,
    List<PdfMark> marks,
    List<DrawStroke> strokes,
    List<_PdfComment> comments,
    double w,
    double h,
  ) async {
    try {
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final image = frame.image;
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawImage(image, Offset.zero, Paint());
      for (final m in marks) {
        final sx = m.start.dx * w;
        final sy = m.start.dy * h;
        final ex = m.end.dx * w;
        final ey = m.end.dy * h;
        final left = sx < ex ? sx : ex;
        final right = sx > ex ? sx : ex;
        if (m.tool == MarkTool.highlight) {
          // Band padding scales with page height so marks look identical
          // on small phones and large tablets.
          final pad = (h * 0.008).clamp(4.0, 14.0);
          final top = (sy < ey ? sy : ey) - pad;
          final bottom = (sy > ey ? sy : ey) + pad;
          canvas.drawRect(
            Rect.fromLTRB(left, top, right, bottom),
            Paint()..color = const Color(0x66FFEB3B),
          );
        } else if (m.tool == MarkTool.underline) {
          final y = (sy + ey) / 2 + (h * 0.008).clamp(4.0, 14.0);
          canvas.drawLine(
            Offset(left, y),
            Offset(right, y),
            Paint()
              ..color = const Color(0xFFFF1744)
              ..strokeWidth = (w * 0.0022).clamp(1.5, 4.0),
          );
        }
      }

      // Freehand draw strokes with per-stroke style (fractional coords).
      for (final stroke in strokes) {
        if (stroke.points.length < 2) continue;
        final ink = Paint()
          ..color = stroke.color
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = stroke.width * (w / 1080).clamp(0.6, 2.2);
        final path = Path()
          ..moveTo(stroke.points.first.dx * w, stroke.points.first.dy * h);
        for (final o in stroke.points.skip(1)) {
          path.lineTo(o.dx * w, o.dy * h);
        }
        canvas.drawPath(path, ink);
      }

      // Comment sticky-note pins.
      for (final c in comments) {
        canvas.drawCircle(
          Offset(c.position.dx * w, c.position.dy * h),
          (h * 0.012).clamp(10.0, 22.0),
          Paint()..color = const Color(0xFFFFC107),
        );
      }
      final picture = recorder.endRecording();
      final outImg = await picture.toImage(w.toInt(), h.toInt());
      final data = await outImg.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      outImg.dispose();
      picture.dispose();
      if (data == null) return bytes;
      return data.buffer.asUint8List();
    } catch (_) {
      return bytes;
    }
  }

  Future<void> _share() async {
    final ok = await ShareService.share([widget.filePath]);
    if (!ok && mounted) _toast('Could not share file');
  }

  void _restartInMode(bool horizontal) {
    if (mounted) {
      setState(() {
      _horizontalMode = horizontal;
      _pageCache.clear();
      _rendering.clear();
      _failedPages.clear();
    });
    }
    _persistDisplay();
    _doc?.close().then((_) {
      _doc = null;
      _openDocument();
    });
  }

  // ── Search helpers ────────────────────────────────────────────────────────

  void _openSearch() {
    if (mounted) setState(() => _searchMode = true);
    _autoHideTimer?.cancel();
    _showBars();
    Future.microtask(() => _searchFocus.requestFocus());
  }

  void _closeSearch() {
    if (mounted) setState(() => _searchMode = false);
    _searchCtrl.clear();
    _searchFocus.unfocus();
    _scheduleAutoHide();
  }

  /// Rough estimate: average PDF page is ~3 000 characters.
  static const int _charsPerPage = 3000;

  void _runSearch(String query) {
    if (query.trim().isEmpty) return;
    _searchFocus.unfocus();

    final rawText = DocConverter.extractPdfText(widget.filePath);
    if (rawText == null || rawText.trim().isEmpty) {
      _toast('No text found in this PDF');
      return;
    }

    final q = query.toLowerCase();
    final text = rawText;
    final results = <_SearchResult>[];
    final lines = text.split(RegExp(r'\r?\n'));

    // Walk through lines and collect every line (or pair) containing the query.
    int charOffset = 0;
    for (int i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (line.toLowerCase().contains(q)) {
        // Build a 2-line context snippet.
        final prev = i > 0 ? lines[i - 1].trim() : '';
        final curr = line.trim();
        final next = i + 1 < lines.length ? lines[i + 1].trim() : '';
        final snippet = [
          if (prev.isNotEmpty) prev,
          curr,
          if (next.isNotEmpty) next,
        ].join('\n');
        final pageEstimate = ((charOffset / _charsPerPage) + 1).round().clamp(
          1,
          _totalPages > 0 ? _totalPages : 9999,
        );
        results.add(
          _SearchResult(
            snippet: snippet,
            charOffset: charOffset,
            pageEstimate: pageEstimate,
            matchLine: curr,
            query: query,
          ),
        );
      }
      charOffset += line.length + 1; // +1 for the newline
    }

    if (results.isEmpty) {
      _toast('No results for "$query"');
      return;
    }

    _showSearchResults(query, results);
  }

  void _showSearchResults(String query, List<_SearchResult> results) {
    _autoHideTimer?.cancel();
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF1E1E1E),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) {
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.55,
          minChildSize: 0.3,
          maxChildSize: 0.85,
          builder: (_, scrollCtrl) => Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Handle
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                // Header
                Row(
                  children: [
                    const Icon(
                      Icons.search,
                      color: Colors.lightBlueAccent,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '"$query" — ${results.length} result${results.length == 1 ? '' : 's'}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: ListView.separated(
                    controller: scrollCtrl,
                    itemCount: results.length,
                    separatorBuilder: (_, _) =>
                        const Divider(color: Colors.white12, height: 1),
                    itemBuilder: (ctx, i) {
                      final r = results[i];
                      return ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 4,
                        ),
                        leading: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.lightBlueAccent.withValues(
                              alpha: 0.15,
                            ),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            'p.${r.pageEstimate}',
                            style: const TextStyle(
                              color: Colors.lightBlueAccent,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        title: _buildSnippetText(r.snippet, r.query),
                        onTap: () {
                          Navigator.pop(ctx);
                          _closeSearch();
                          _goToPage(r.pageEstimate);
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ).then((_) => _scheduleAutoHide());
  }

  /// Renders a snippet with the query terms highlighted in amber.
  Widget _buildSnippetText(String snippet, String query) {
    final q = query.toLowerCase();
    final spans = <TextSpan>[];
    int start = 0;
    String lower = snippet.toLowerCase();
    while (true) {
      final idx = lower.indexOf(q, start);
      if (idx == -1) {
        spans.add(
          TextSpan(
            text: snippet.substring(start),
            style: const TextStyle(color: Colors.white60, fontSize: 12),
          ),
        );
        break;
      }
      if (idx > start) {
        spans.add(
          TextSpan(
            text: snippet.substring(start, idx),
            style: const TextStyle(color: Colors.white60, fontSize: 12),
          ),
        );
      }
      spans.add(
        TextSpan(
          text: snippet.substring(idx, idx + query.length),
          style: const TextStyle(
            color: Colors.amber,
            fontSize: 12,
            fontWeight: FontWeight.w700,
            backgroundColor: Color(0x33E5C07B),
          ),
        ),
      );
      start = idx + query.length;
    }
    return Text.rich(
      TextSpan(children: spans),
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
    );
  }

  // ─── BUILD ────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    if (_error != null) return _buildError();
    if (_usedFallback) return _buildTextFallback();

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        key: _viewerStackKey,
        children: [
          // ── Page viewer ─────────────────────────────────────────────────
          _buildPageView(),

          // ── Mark gesture layer ──────────────────────────────────────────
          if (_activeTool != MarkTool.none)
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanStart: (d) {
                  if (_activeTool == MarkTool.draw) {
                    if (mounted) setState(() => _currentStroke = [d.localPosition]);
                  } else {
                    if (mounted) {
                      setState(() {
                      _dragStart = d.localPosition;
                      _dragCurrent = d.localPosition;
                    });
                    }
                  }
                },
                onPanUpdate: (d) {
                  if (_activeTool == MarkTool.draw) {
                    _onDrawUpdate(d);
                  } else {
                    if (mounted) setState(() => _dragCurrent = d.localPosition);
                  }
                },
                onPanEnd: _onMarkEnd,
                onTapUp: (d) {
                  if (_activeTool == MarkTool.comment) {
                    _onCommentTap(d.localPosition);
                  }
                },
                child: CustomPaint(
                  painter: _activeTool == MarkTool.draw
                      ? _LiveDrawPainter(
                          stroke: _currentStroke,
                          color: _drawColor,
                          strokeWidth: _drawWidth,
                        )
                      : _LiveMarkPainter(
                          dragStart: _dragStart,
                          dragCurrent: _dragCurrent,
                          tool: _activeTool,
                        ),
                ),
              ),
            ),

          // ── Persisted marks / strokes / comments render inside each page
          //    tile (see _buildPageTile) so they scale with the page, not
          //    the raw screen. Night/brightness overlays stay stack-level.

          // ── Night overlay ───────────────────────────────────────────────
          if (_nightMode)
            IgnorePointer(
              child: Container(
                color: Colors.black.withValues(alpha: _nightOpacity),
              ),
            ),

          // ── Brightness overlay ──────────────────────────────────────────
          if (_brightness < 1.0)
            IgnorePointer(
              child: Container(
                color: Colors.white.withValues(
                  alpha: (1.0 - _brightness) * 0.6,
                ),
              ),
            ),

          // ── Tap to toggle chrome / long-press to select annotations ────
          if (_activeTool == MarkTool.none)
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: _onTap,
                onLongPressStart: (d) => _handleSelectAt(d.localPosition),
              ),
            ),

          // ── Top bar ─────────────────────────────────────────────────────
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: FadeTransition(opacity: _barFade, child: _buildTopBar()),
          ),

          // ── Bottom bar ──────────────────────────────────────────────────
          if (_totalPages > 0)
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: FadeTransition(
                opacity: _barFade,
                child: _buildBottomBar(),
              ),
            ),

          // ── Page pill ───────────────────────────────────────────────────
          if (_totalPages > 0)
            Positioned(
              bottom: _barsVisible ? 88 : 16,
              right: 16,
              child: AnimatedOpacity(
                opacity: _barsVisible ? 0.0 : 1.0,
                duration: const Duration(milliseconds: 200),
                child: _buildPagePill(),
              ),
            ),

          // ── Marking hint / undo-redo pill ───────────────────────────────
          if (_activeTool != MarkTool.none ||
              _undoStack.isNotEmpty ||
              _redoStack.isNotEmpty)
            Positioned(bottom: 32, left: 16, child: _buildMarkHint()),

          // ── Settings panel ──────────────────────────────────────────────
          if (_settingsOpen)
            Positioned(bottom: 0, left: 0, right: 0, child: _buildSettings()),
        ],
      ),
    );
  }

  // ── Page view ─────────────────────────────────────────────────────────────
  Widget _buildPageView() {
    if (_doc == null) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: Colors.white70),
            SizedBox(height: 12),
            Text('Loading PDF…', style: TextStyle(color: Colors.white54)),
          ],
        ),
      );
    }

    return InteractiveViewer(
      transformationController: _transform,
      minScale: 1.0,
      maxScale: 8.0,
      panEnabled: true,
      child: PageView.builder(
        controller: _pageCtrl,
        scrollDirection: _horizontalMode ? Axis.horizontal : Axis.vertical,
        physics: _activeTool != MarkTool.none
            ? const NeverScrollableScrollPhysics()
            : const PageScrollPhysics(),
        itemCount: _totalPages,
        onPageChanged: (idx) {
          if (mounted) setState(() => _currentPage = idx + 1);
          _persistLastPage();
          _scrollThumbTo(idx + 1);
          _preloadAround(idx + 1);
          _showBars();
        },
        itemBuilder: (ctx, idx) => _buildPageTile(idx + 1),
      ),
    );
  }

  Widget _buildPageTile(int pageNum) {
    final bytes = _pageCache[pageNum];
    if (bytes != null) {
      final aspect = _pageAspects[pageNum] ?? 1.0 / 1.414; // A4 portrait fallback
      return Container(
        color: const Color(0xFF1A1A1A),
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
        child: Center(
          child: AspectRatio(
            aspectRatio: aspect,
            key: pageNum == _currentPage ? _pageItemKey : null,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Image.memory(
                  bytes,
                  fit: BoxFit.fill,
                  filterQuality: FilterQuality.high,
                  gaplessPlayback: true,
                ),
                // Marks + strokes: non-interactive overlays.
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: _SavedMarkPainter(
                        marks:
                            _marks.where((m) => m.page == pageNum).toList(),
                      ),
                    ),
                  ),
                ),
                if (_drawStrokes.containsKey(pageNum))
                  Positioned.fill(
                    child: IgnorePointer(
                      child: CustomPaint(
                        painter: _DrawStrokesPainter(
                          strokes: _drawStrokes[pageNum]!,
                        ),
                      ),
                    ),
                  ),
                for (final comment
                    in _comments.where((c) => c.page == pageNum))
                  _CommentPin(
                    comment: comment,
                    onTap: () => _showCommentDetail(comment),
                  ),
              ],
            ),
          ),
        ),
      );
    }
    if (_failedPages.contains(pageNum)) {
      return Container(
        color: const Color(0xFF1A1A1A),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, color: Colors.white38, size: 28),
              const SizedBox(height: 8),
              Text(
                'Could not render page $pageNum',
                style: const TextStyle(color: Colors.white54, fontSize: 12),
              ),
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: () {
                  setState(() => _failedPages.remove(pageNum));
                  _renderPage(pageNum).catchError((Object e) {
                    debugPrint('PDF error: $e');
                    return null;
                  });
                },
                icon: const Icon(Icons.refresh, color: Colors.white70, size: 18),
                label: const Text('Retry',
                    style: TextStyle(color: Colors.white70, fontSize: 12)),
              ),
            ],
          ),
        ),
      );
    }
    // Not yet rendered — trigger render and show loader.
    _renderPage(pageNum).catchError((Object e) { debugPrint('PDF error: $e'); return null; });
    return Container(
      color: const Color(0xFF1A1A1A),
      child: const Center(
        child: CircularProgressIndicator(color: Colors.white54, strokeWidth: 2),
      ),
    );
  }

  // ── Top bar ───────────────────────────────────────────────────────────────
  Widget _buildTopBar() {
    final isBookmarked = _bookmarks.contains(_currentPage);
    return ClipRect(
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 10, sigmaY: 10),
        child: Container(
          color: Colors.black.withValues(alpha: 0.4),
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: 56,
          child: Row(
            children: [
              IconButton(
                icon: const Icon(Icons.arrow_back, color: Colors.white),
                onPressed: () => Navigator.pop(context),
              ),
              Expanded(
                child: _searchMode
                    ? TextField(
                        controller: _searchCtrl,
                        focusNode: _searchFocus,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                        ),
                        cursorColor: Colors.white,
                        decoration: InputDecoration(
                          hintText: 'Search in PDF…',
                          hintStyle: const TextStyle(color: Colors.white54),
                          border: InputBorder.none,
                          suffixIcon: IconButton(
                            icon: const Icon(
                              Icons.close,
                              color: Colors.white70,
                              size: 18,
                            ),
                            onPressed: _closeSearch,
                          ),
                        ),
                        textInputAction: TextInputAction.search,
                        onSubmitted: _runSearch,
                      )
                    : Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _fileName,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
              ),
              // Marking tools
              _toolBtn(
                Icons.highlight,
                MarkTool.highlight,
                Colors.yellow,
                'Highlight',
              ),
              _toolBtn(
                Icons.format_underline,
                MarkTool.underline,
                Colors.redAccent,
                'Underline',
              ),
              _toolBtn(
                Icons.draw_rounded,
                MarkTool.draw,
                Colors.lightBlueAccent,
                'Draw',
              ),
              _toolBtn(
                Icons.comment_outlined,
                MarkTool.comment,
                Colors.amberAccent,
                'Comment',
              ),
              _toolBtn(
                Icons.auto_fix_high,
                MarkTool.eraser,
                Colors.white70,
                'Eraser',
              ),
              // More tools menu — secondary actions live here so the fixed
              // 56dp bar never overflows on narrow screens (was 15 icons + a
              // 153px RenderFlex overflow).
              PopupMenuButton<String>(
                icon: const Icon(Icons.more_vert, color: Colors.white),
                tooltip: 'More tools',
                color: const Color(0xFF2C2C2C),
                onSelected: (value) {
                  switch (value) {
                    case 'compress':
                      _compressPdf();
                    case 'extract':
                      _extractPages();
                    case 'merge':
                      _mergePdf();
                    case 'read_aloud':
                      _toggleReadAloud();
                    case 'password':
                      _passwordProtect();
                    case 'save_marks':
                      _exportMarks();
                    case 'bookmark':
                      _toggleBookmark();
                    case 'bookmarks_list':
                      _showBookmarksList();
                    case 'search':
                      _openSearch();
                    case 'go_to':
                      _showGoToPageDialog();
                    case 'share':
                      _share();
                    case 'reading_settings':
                      if (mounted) setState(() => _settingsOpen = !_settingsOpen);
                      _autoHideTimer?.cancel();
                  }
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'merge',
                    child: Row(children: [
                      Icon(Icons.merge, color: Colors.lightBlueAccent, size: 18),
                      const SizedBox(width: 10),
                      const Text('Merge PDF', style: TextStyle(color: Colors.white)),
                    ]),
                  ),
                  PopupMenuItem(
                    value: 'extract',
                    child: Row(children: [
                      Icon(Icons.file_copy_outlined, color: Colors.cyanAccent, size: 18),
                      const SizedBox(width: 10),
                      const Text('Extract Pages', style: TextStyle(color: Colors.white)),
                    ]),
                  ),
                  PopupMenuItem(
                    value: 'compress',
                    child: Row(children: [
                      Icon(Icons.compress, color: Colors.greenAccent, size: 18),
                      const SizedBox(width: 10),
                      const Text('Compress PDF', style: TextStyle(color: Colors.white)),
                    ]),
                  ),
                  PopupMenuItem(
                    value: 'read_aloud',
                    child: Row(children: [
                      Icon(
                        _isSpeaking ? Icons.stop_circle_outlined : Icons.volume_up_outlined,
                        color: _isSpeaking ? Colors.redAccent : Colors.lightBlueAccent,
                        size: 18,
                      ),
                      const SizedBox(width: 10),
                      Text(
                        _isSpeaking ? 'Stop Reading' : 'Read Aloud',
                        style: const TextStyle(color: Colors.white),
                      ),
                    ]),
                  ),
                  PopupMenuItem(
                    value: 'password',
                    child: Row(children: [
                      Icon(Icons.lock_outline, color: Colors.orangeAccent, size: 18),
                      const SizedBox(width: 10),
                      const Text('Set Password', style: TextStyle(color: Colors.white)),
                    ]),
                  ),
                  const PopupMenuDivider(),
                  PopupMenuItem(
                    value: 'save_marks',
                    enabled: _marks.isNotEmpty && !_exportingMarks,
                    child: Row(children: [
                      Icon(Icons.save_outlined, color: Colors.greenAccent, size: 18),
                      const SizedBox(width: 10),
                      Text(
                        _marks.isEmpty ? 'Save Marks (none yet)' : 'Save Marks into PDF',
                        style: TextStyle(
                          color: _marks.isEmpty ? Colors.white30 : Colors.white,
                        ),
                      ),
                    ]),
                  ),
                  PopupMenuItem(
                    value: 'bookmark',
                    child: Row(children: [
                      Icon(
                        isBookmarked ? Icons.bookmark : Icons.bookmark_border,
                        color: isBookmarked ? Colors.amber : Colors.white70,
                        size: 18,
                      ),
                      const SizedBox(width: 10),
                      Text(
                        isBookmarked ? 'Remove Bookmark' : 'Bookmark Page $_currentPage',
                        style: const TextStyle(color: Colors.white),
                      ),
                    ]),
                  ),
                  if (_bookmarks.isNotEmpty)
                    PopupMenuItem(
                      value: 'bookmarks_list',
                      child: Row(children: [
                        Icon(Icons.list, color: Colors.white70, size: 18),
                        const SizedBox(width: 10),
                        Text('Bookmarks (${_bookmarks.length})',
                            style: const TextStyle(color: Colors.white)),
                      ]),
                    ),
                  PopupMenuItem(
                    value: 'search',
                    child: Row(children: [
                      Icon(Icons.search, color: Colors.white70, size: 18),
                      const SizedBox(width: 10),
                      const Text('Search Text', style: TextStyle(color: Colors.white)),
                    ]),
                  ),
                  PopupMenuItem(
                    value: 'go_to',
                    enabled: _totalPages > 1,
                    child: Row(children: [
                      Icon(Icons.find_in_page_outlined, color: Colors.white70, size: 18),
                      const SizedBox(width: 10),
                      const Text('Go to Page', style: TextStyle(color: Colors.white)),
                    ]),
                  ),
                  PopupMenuItem(
                    value: 'share',
                    child: Row(children: [
                      Icon(Icons.share_outlined, color: Colors.white70, size: 18),
                      const SizedBox(width: 10),
                      const Text('Share Document', style: TextStyle(color: Colors.white)),
                    ]),
                  ),
                  PopupMenuItem(
                    value: 'reading_settings',
                    child: Row(children: [
                      Icon(Icons.tune, color: Colors.white70, size: 18),
                      const SizedBox(width: 10),
                      const Text('Reading Settings', style: TextStyle(color: Colors.white)),
                    ]),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      ),
      ),
    );
  }

  Widget _toolBtn(IconData icon, MarkTool tool, Color color, String tip) {
    final active = _activeTool == tool;
    return Tooltip(
      message: tip,
      child: GestureDetector(
        onTap: () => _selectTool(tool),
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 2),
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: active ? color.withValues(alpha: 0.25) : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            border: active ? Border.all(color: color, width: 1.5) : null,
          ),
          child: Icon(icon, color: active ? color : Colors.white60, size: 20),
        ),
      ),
    );
  }

  // ── Bottom bar ────────────────────────────────────────────────────────────
  Widget _buildBottomBar() {
    return ClipRect(
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 10, sigmaY: 10),
        child: Container(
          color: Colors.black.withValues(alpha: 0.4),
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
          child: SafeArea(
        top: false,
        child: Row(
          children: [
            _navBtn(
              Icons.chevron_left,
              _currentPage > 1,
              () => _goToPage(_currentPage - 1),
            ),
            GestureDetector(
              onTap: _showGoToPageDialog,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '$_currentPage / $_totalPages',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            Expanded(
              child: _buildThumbStrip(),
            ),
            _navBtn(
              Icons.chevron_right,
              _currentPage < _totalPages,
              () => _goToPage(_currentPage + 1),
            ),
            IconButton(
              icon: Icon(
                _horizontalMode ? Icons.swap_vert : Icons.swap_horiz,
                color: Colors.white70,
                size: 20,
              ),
              tooltip: _horizontalMode ? 'Vertical scroll' : 'Page flip',
              onPressed: () => _restartInMode(!_horizontalMode),
            ),
            if (_marks.any((m) => m.page == _currentPage))
              IconButton(
                icon: const Icon(
                  Icons.layers_clear,
                  color: Colors.white60,
                  size: 20,
                ),
                tooltip: 'Clear marks on this page',
                onPressed: () {
                  if (mounted) {
                    setState(
                    () => _marks.removeWhere((m) => m.page == _currentPage),
                  );
                  }
                  _saveMarks();
                  _toast('Marks cleared');
                },
              ),
          ],
        ),
      ),
      ),
      ),
    );
  }

  Widget _navBtn(IconData icon, bool enabled, VoidCallback onTap) => IconButton(
    icon: Icon(icon, color: enabled ? Colors.white : Colors.white30),
    onPressed: enabled ? onTap : null,
    padding: const EdgeInsets.all(4),
    constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
  );

  // ── Thumbnail scrubber ─────────────────────────────────────────────────────
  // Horizontal strip of live page previews; taps jump, auto-centres on page
  // changes. Replaces the old plain seek bar slider.
  Widget _buildThumbStrip() {
    return SizedBox(
      height: 62,
      child: ListView.builder(
          controller: _thumbCtrl,
          scrollDirection: Axis.horizontal,
          itemCount: _totalPages,
          itemExtent: 58,
          itemBuilder: (ctx, i) {
            final pg = i + 1;
            final isCurrent = pg == _currentPage;
            final bytes = _pageCache[pg];
            return GestureDetector(
              onTap: () => _goToPage(pg),
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 3),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: isCurrent ? Colors.white : Colors.white24,
                    width: isCurrent ? 2 : 1,
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(5),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      bytes != null
                          ? Image.memory(
                              bytes,
                              fit: BoxFit.cover,
                              filterQuality: FilterQuality.low,
                              gaplessPlayback: true,
                            )
                          : Container(
                              color: const Color(0xFF2A2A2A),
                              alignment: Alignment.center,
                              child: Text(
                                '$pg',
                                style: const TextStyle(
                                  color: Colors.white38,
                                  fontSize: 10,
                                ),
                              ),
                            ),
                      if (isCurrent)
                        Align(
                          alignment: Alignment.bottomCenter,
                          child: Container(
                            height: 14,
                            width: double.infinity,
                            color: Colors.black54,
                            alignment: Alignment.center,
                            child: Text(
                              '$pg',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 9,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      );
  }

  // ── Page pill ─────────────────────────────────────────────────────────────
  Widget _buildPagePill() {
    final bm = _bookmarks.contains(_currentPage);
    final mk = _marks.any((m) => m.page == _currentPage);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (bm) ...[
            const Icon(Icons.bookmark, color: Colors.amber, size: 12),
            const SizedBox(width: 4),
          ],
          if (mk) ...[
            const Icon(Icons.highlight, color: Colors.yellow, size: 12),
            const SizedBox(width: 4),
          ],
          Text(
            '$_currentPage / $_totalPages',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMarkHint() {
    if (_activeTool == MarkTool.none &&
        _undoStack.isEmpty &&
        _redoStack.isEmpty) {
      return const SizedBox.shrink();
    }
    final (label, color) = switch (_activeTool) {
      MarkTool.highlight => ('Highlight — drag to mark', Colors.yellow),
      MarkTool.underline => ('Underline — drag to mark', Colors.redAccent),
      MarkTool.eraser => ('Eraser — drag to erase', Colors.white70),
      MarkTool.draw => ('Draw — drag to draw', Colors.lightBlueAccent),
      MarkTool.comment => ('Comment — tap to add note', Colors.amberAccent),
      MarkTool.none => ('', Colors.white),
    };
    return Column(
      mainAxisAlignment: MainAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_activeTool == MarkTool.draw) _buildDrawOptions(),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.75),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: color.withValues(alpha: 0.6)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _undoRedoBtn(
                Icons.undo_rounded,
                enabled: _undoStack.isNotEmpty,
                onTap: _undoAnnotation,
                tip: 'Undo last annotation',
              ),
              _undoRedoBtn(
                Icons.redo_rounded,
                enabled: _redoStack.isNotEmpty,
                onTap: _redoAnnotation,
                tip: 'Redo annotation',
              ),
              if (_activeTool != MarkTool.none) ...[
                const SizedBox(width: 6),
                Icon(Icons.gesture, color: color, size: 14),
                const SizedBox(width: 6),
                Text(label, style: TextStyle(color: color, fontSize: 11)),
                const SizedBox(width: 8),
                GestureDetector(
                  onTap: () => _selectTool(MarkTool.none),
                  child: const Icon(Icons.close, color: Colors.white54, size: 14),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _undoRedoBtn(
    IconData icon, {
    required bool enabled,
    required VoidCallback onTap,
    required String tip,
  }) {
    return IconButton(
      icon: Icon(icon, size: 18),
      color: enabled
          ? Colors.white
          : Colors.white24,
      tooltip: tip,
      visualDensity: VisualDensity.compact,
      onPressed: enabled ? onTap : null,
    );
  }

  /// Color + width picker for the freehand draw tool.
  Widget _buildDrawOptions() {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 290),
      child: Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.75),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: Colors.lightBlueAccent.withValues(alpha: 0.6),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (name, color) in _drawPalette) ...[
            Tooltip(
              message: name,
              child: GestureDetector(
                onTap: () {
                  if (mounted) setState(() => _drawColor = color);
                  _persistDisplay();
                },
                child: Container(
                  width: 20,
                  height: 20,
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                    border: _drawColor == color
                        ? Border.all(color: Colors.white, width: 2)
                        : null,
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(width: 8),
          const Icon(Icons.line_weight, color: Colors.white54, size: 14),
          Expanded(
            child: Slider(
              value: _drawWidth.clamp(1.0, 8.0),
              min: 1.0,
              max: 8.0,
              divisions: 7,
              activeColor: Colors.lightBlueAccent,
              inactiveColor: Colors.white24,
              onChanged: (v) {
                if (mounted) setState(() => _drawWidth = v);
                _persistDisplay();
              },
            ),
          ),
        ],
      ),
      ),
    );
  }

  // ── Settings ──────────────────────────────────────────────────────────────
  Widget _buildSettings() {
    return GestureDetector(
      onTap: () {},
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xF0121212),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.5),
              blurRadius: 16,
              offset: const Offset(0, -4),
            ),
          ],
        ),
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const Text(
              'Display',
              style: TextStyle(
                color: Colors.white,
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                const Icon(
                  Icons.nights_stay_outlined,
                  color: Colors.white70,
                  size: 20,
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'Night mode',
                    style: TextStyle(color: Colors.white70),
                  ),
                ),
                Switch(
                  value: _nightMode,
                  onChanged: (v) {
                    if (mounted) setState(() => _nightMode = v);
                    _persistDisplay();
                  },
                  activeThumbColor: Colors.amber,
                  activeTrackColor: Colors.amber.withValues(alpha: 0.5),
                ),
              ],
            ),
            if (_nightMode) ...[
              Row(
                children: [
                  const SizedBox(width: 30),
                  const Icon(
                    Icons.brightness_3,
                    color: Colors.white38,
                    size: 16,
                  ),
                  Expanded(
                    child: Slider(
                      value: _nightOpacity,
                      min: 0.1,
                      max: 0.8,
                      divisions: 14,
                      activeColor: Colors.amber,
                      inactiveColor: Colors.white24,
                      onChanged: (v) { if (mounted) setState(() => _nightOpacity = v); },
                      onChangeEnd: (v) => _persistDisplay(),
                    ),
                  ),
                  const Icon(
                    Icons.brightness_2,
                    color: Colors.white70,
                    size: 16,
                  ),
                ],
              ),
            ],
            const SizedBox(height: 8),
            Row(
              children: [
                const Icon(
                  Icons.brightness_medium_outlined,
                  color: Colors.white70,
                  size: 20,
                ),
                const SizedBox(width: 10),
                const Text(
                  'Brightness',
                  style: TextStyle(color: Colors.white70),
                ),
                Expanded(
                  child: Slider(
                    value: _brightness,
                    min: 0.2,
                    max: 1.0,
                    divisions: 16,
                    activeColor: Colors.white,
                    inactiveColor: Colors.white24,
                    onChanged: (v) { if (mounted) setState(() => _brightness = v); },
                    onChangeEnd: (v) => _persistDisplay(),
                  ),
                ),
                const Icon(
                  Icons.wb_sunny_outlined,
                  color: Colors.white70,
                  size: 16,
                ),
              ],
            ),
            const Divider(color: Colors.white12, height: 24),
            Row(
              children: [
                Icon(
                  _horizontalMode ? Icons.swap_horiz : Icons.swap_vert,
                  color: Colors.white70,
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _horizontalMode
                        ? 'Page-flip (horizontal)'
                        : 'Continuous scroll (vertical)',
                    style: const TextStyle(color: Colors.white70),
                  ),
                ),
                TextButton(
                  onPressed: () {
                    if (mounted) setState(() => _settingsOpen = false);
                    _restartInMode(!_horizontalMode);
                  },
                  child: const Text(
                    'Switch',
                    style: TextStyle(color: Colors.lightBlueAccent),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: TextButton(
                onPressed: () { if (mounted) setState(() => _settingsOpen = false); },
                child: const Text(
                  'Close',
                  style: TextStyle(color: Colors.white60),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Dialogs ───────────────────────────────────────────────────────────────
  void _showGoToPageDialog() {
    _autoHideTimer?.cancel();
    final tec = TextEditingController(text: '$_currentPage');
    showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: const Color(0xFF1E1E1E),
        title: const Text('Go to page', style: TextStyle(color: Colors.white)),
        content: TextField(
          controller: tec,
          style: const TextStyle(color: Colors.white),
          keyboardType: TextInputType.number,
          autofocus: true,
          decoration: InputDecoration(
            hintText: '1 – $_totalPages',
            hintStyle: const TextStyle(color: Colors.white38),
            enabledBorder: const OutlineInputBorder(
              borderSide: BorderSide(color: Colors.white24),
            ),
            focusedBorder: const OutlineInputBorder(
              borderSide: BorderSide(color: Colors.lightBlueAccent),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text(
              'Cancel',
              style: TextStyle(color: Colors.white54),
            ),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Colors.lightBlueAccent,
            ),
            onPressed: () {
              final p = int.tryParse(tec.text);
              if (p != null) _goToPage(p);
              Navigator.pop(context);
            },
            child: const Text('Go'),
          ),
        ],
      ),
    ).then((_) => _scheduleAutoHide());
  }

  void _showBookmarksList() {
    _autoHideTimer?.cancel();
    final sorted = _bookmarks.toList()..sort();
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF1E1E1E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Bookmarks',
              style: TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            if (sorted.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(
                  child: Text(
                    'No bookmarks yet',
                    style: TextStyle(color: Colors.white38),
                  ),
                ),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 300),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: sorted.length,
                  itemBuilder: (ctx, i) {
                    final pg = sorted[i];
                    return ListTile(
                      leading: const Icon(
                        Icons.bookmark,
                        color: Colors.amber,
                        size: 20,
                      ),
                      title: Text(
                        'Page $pg',
                        style: const TextStyle(color: Colors.white),
                      ),
                      trailing: IconButton(
                        icon: const Icon(
                          Icons.delete_outline,
                          color: Colors.white38,
                          size: 18,
                        ),
                        onPressed: () {
                          if (mounted) setState(() => _bookmarks.remove(pg));
                          _saveBookmarks();
                          Navigator.pop(context);
                        },
                      ),
                      onTap: () {
                        _goToPage(pg);
                        Navigator.pop(context);
                      },
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    ).then((_) => _scheduleAutoHide());
  }

  // ── Error / Fallback ──────────────────────────────────────────────────────
  Widget _buildError() => Scaffold(
    backgroundColor: const Color(0xFF0F0F0F),
    appBar: AppBar(
      backgroundColor: Colors.transparent,
      foregroundColor: Colors.white,
      title: Text(
        _fileName,
        style: const TextStyle(fontSize: 14, color: Colors.white),
        overflow: TextOverflow.ellipsis,
      ),
    ),
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.picture_as_pdf, size: 72, color: Colors.red),
            const SizedBox(height: 20),
            const Text(
              'Cannot open PDF',
              style: TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              _error!,
              style: const TextStyle(color: Colors.white54, fontSize: 12),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    ),
  );

  Widget _buildTextFallback() => Scaffold(
    backgroundColor: const Color(0xFF0F0F0F),
    appBar: AppBar(
      backgroundColor: const Color(0xFF1A1A1A),
      foregroundColor: Colors.white,
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            _fileName,
            style: const TextStyle(fontSize: 14, color: Colors.white),
            overflow: TextOverflow.ellipsis,
          ),
          const Text(
            'Text view',
            style: TextStyle(fontSize: 10, color: Colors.white38),
          ),
        ],
      ),
      actions: [
        IconButton(
          icon: const Icon(Icons.share_outlined, color: Colors.white),
          onPressed: _share,
        ),
      ],
    ),
    body: Column(
      children: [
        Container(
          color: Colors.amber.withValues(alpha: 0.12),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: const Row(
            children: [
              Icon(Icons.info_outline, size: 15, color: Colors.amber),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Graphical rendering unavailable — showing extracted text.',
                  style: TextStyle(color: Colors.amber, fontSize: 11),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(18),
            child: SelectableText(
              _textFallback,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 15,
                height: 1.7,
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

// ─── Mark painters ───────────────────────────────────────────────────────────

/// Draws the in-progress drag stroke (live feedback while dragging).
class _LiveMarkPainter extends CustomPainter {
  final Offset? dragStart, dragCurrent;
  final MarkTool tool;
  const _LiveMarkPainter({
    required this.dragStart,
    required this.dragCurrent,
    required this.tool,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (dragStart == null || dragCurrent == null) return;
    if (tool == MarkTool.highlight) {
      canvas.drawRect(
        Rect.fromPoints(dragStart!, dragCurrent!),
        Paint()
          ..color = Colors.yellow.withValues(alpha: 0.4)
          ..style = PaintingStyle.fill,
      );
    } else if (tool == MarkTool.underline) {
      final y = (dragStart!.dy + dragCurrent!.dy) / 2 + 14;
      canvas.drawLine(
        Offset(dragStart!.dx, y),
        Offset(dragCurrent!.dx, y),
        Paint()
          ..color = Colors.redAccent.withValues(alpha: 0.9)
          ..strokeWidth = 2.5,
      );
    } else if (tool == MarkTool.eraser) {
      canvas.drawRect(
        Rect.fromPoints(dragStart!, dragCurrent!),
        Paint()
          ..color = Colors.white.withValues(alpha: 0.15)
          ..style = PaintingStyle.fill,
      );
    }
  }

  @override
  bool shouldRepaint(_LiveMarkPainter old) =>
      old.dragStart != dragStart ||
      old.dragCurrent != dragCurrent ||
      old.tool != tool;
}

/// Draws persisted marks for the current page (fractional → screen coords).
class _SavedMarkPainter extends CustomPainter {
  final List<PdfMark> marks;
  const _SavedMarkPainter({required this.marks});

  @override
  void paint(Canvas canvas, Size size) {
    for (final m in marks) {
      final sx = m.start.dx * size.width;
      final ex = m.end.dx * size.width;
      final sy = m.start.dy * size.height;
      final ey = m.end.dy * size.height;
      if (m.tool == MarkTool.highlight) {
        canvas.drawRect(
          Rect.fromLTRB(sx, sy - 2, ex, ey + 2),
          Paint()
            ..color = Colors.yellow.withValues(alpha: 0.35)
            ..style = PaintingStyle.fill,
        );
      } else if (m.tool == MarkTool.underline) {
        final y = (sy + ey) / 2 + 14;
        canvas.drawLine(
          Offset(sx, y),
          Offset(ex, y),
          Paint()
            ..color = Colors.redAccent.withValues(alpha: 0.9)
            ..strokeWidth = 2.5,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_SavedMarkPainter old) => old.marks != marks;
}

/// A single search result from text search across PDF pages.
class _SearchResult {
  final String snippet;
  final int charOffset;
  final int pageEstimate;
  final String matchLine;
  final String query;

  _SearchResult({
    required this.snippet,
    required this.charOffset,
    required this.pageEstimate,
    required this.matchLine,
    required this.query,
  });
}

// ─── Comment model ────────────────────────────────────────────────────────────

class _PdfComment {
  final int page;
  final Offset position; // fractional (0–1) coords
  final String text;

  const _PdfComment({
    required this.page,
    required this.position,
    required this.text,
  });

  Map<String, dynamic> toJson() => {
    'page': page,
    'px': position.dx,
    'py': position.dy,
    'text': text,
  };

  factory _PdfComment.fromJson(Map<String, dynamic> j) => _PdfComment(
    page: j['page'] as int,
    position: Offset(
      (j['px'] as num).toDouble(),
      (j['py'] as num).toDouble(),
    ),
    text: j['text'] as String,
  );
}

// ─── Draw strokes painter ─────────────────────────────────────────────────────

/// Paints committed freehand draw strokes for the current page.
class _DrawStrokesPainter extends CustomPainter {
  final List<DrawStroke> strokes; // fractional coords with per-stroke style

  const _DrawStrokesPainter({required this.strokes});

  @override
  void paint(Canvas canvas, Size size) {
    for (final stroke in strokes) {
      if (stroke.points.length < 2) continue;
      final paint = Paint()
        ..color = stroke.color
        ..strokeWidth = stroke.width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      final path = Path();
      path.moveTo(
        stroke.points[0].dx * size.width,
        stroke.points[0].dy * size.height,
      );
      for (int i = 1; i < stroke.points.length; i++) {
        path.lineTo(
          stroke.points[i].dx * size.width,
          stroke.points[i].dy * size.height,
        );
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(_DrawStrokesPainter old) => old.strokes != strokes;
}

/// Paints the live (in-progress) freehand stroke while the user is dragging.
class _LiveDrawPainter extends CustomPainter {
  final List<Offset> stroke; // screen coords (not fractional)
  final Color color;
  final double strokeWidth;

  const _LiveDrawPainter({
    required this.stroke,
    required this.color,
    required this.strokeWidth,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (stroke.length < 2) return;
    final paint = Paint()
      ..color = color
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    final path = Path();
    path.moveTo(stroke[0].dx, stroke[0].dy);
    for (int i = 1; i < stroke.length; i++) {
      path.lineTo(stroke[i].dx, stroke[i].dy);
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_LiveDrawPainter old) =>
      old.stroke != stroke || old.color != color;
}

/// Amber sticky-note pin rendered inside a page tile at its fractional
/// position; tap opens the stored comment.
class _CommentPin extends StatelessWidget {
  final _PdfComment comment;
  final VoidCallback onTap;

  const _CommentPin({required this.comment, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (ctx, constraints) {
      return Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: comment.position.dx * constraints.maxWidth - 14,
            top: comment.position.dy * constraints.maxHeight - 14,
            child: GestureDetector(
              onTap: onTap,
              behavior: HitTestBehavior.opaque,
              child: Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: Colors.amberAccent,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black38,
                      blurRadius: 4,
                      offset: const Offset(1, 2),
                    ),
                  ],
                ),
                child:
                    const Icon(Icons.comment, size: 16, color: Colors.black87),
              ),
            ),
          ),
        ],
      );
    });
  }
}
