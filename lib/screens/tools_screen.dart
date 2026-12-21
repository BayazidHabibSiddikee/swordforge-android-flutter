import 'dart:async';

import 'package:flutter/material.dart';
import '../theme/app_colors.dart';
import '../widgets/sf_design.dart';
import '../widgets/sf_buttons.dart';
import 'document_scanner_screen.dart';
import 'ocr_tool_screen.dart';
import 'notepad_screen.dart';
import 'duplicates_screen.dart';
import 'pdf_merge_split_screen.dart';
import '../widgets/batch_convert_dialog.dart';
import '../services/media_indexer_service.dart' show CategoryType;
import 'category_view_screen.dart' show CategoryViewScreen;
import 'file_picker_screen.dart';
import '../services/ocr_service.dart';
import 'image_tools_screen.dart';
import '../utils/global_file_opener.dart';
import '../utils/image_tools_service.dart' show ImageToolMode;
import 'storage_analysis_screen.dart';
import 'cloud_browser_screen.dart';
import 'network_screen.dart';
import 'trash_screen.dart';
import 'lan_screen.dart';
import 'bluetooth_screen.dart';
import 'pdf_reader_screen.dart';

class _ToolItem {
  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;
  final String category;
  final VoidCallback onTap;

  _ToolItem({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.category,
    required this.onTap,
  });
}

class ToolsScreen extends StatefulWidget {
  final VoidCallback? onOpenDrawer;
  const ToolsScreen({super.key, this.onOpenDrawer});
  @override
  State<ToolsScreen> createState() => _ToolsScreenState();
}

class _ToolsScreenState extends State<ToolsScreen> {
  String _ocrLanguage = 'eng';
  String _ocrPsm = '3';
  String _searchQuery = '';
  final TextEditingController _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadOcrSettings();
  }

  Future<void> _loadOcrSettings() async {
    final prefs = await OcrService.loadPrefs();
    if (mounted) {
      setState(() {
        _ocrLanguage = prefs[0];
        _ocrPsm = prefs[1];
      });
    }
  }

  Future<void> _openConverter() async {
    final result = await Navigator.push<List<String>>(
      context,
      MaterialPageRoute<List<String>>(builder: (_) => const FilePickerScreen()),
    );
    if (result == null || result.isEmpty) return;
    if (mounted) {
      showDialog<void>(
        context: context,
        builder: (_) => BatchConvertDialog(filePaths: result),
      );
    }
  }

  /// Featured "Open PDF" — pick a single file, route by type:
  /// .pdf goes to the fullscreen reader, everything else to the universal
  /// opener (video player, music, image viewer, office viewers, …).
  Future<void> _openFeaturedFile() async {
    final result = await Navigator.push<List<String>>(
      context,
      MaterialPageRoute<List<String>>(
        builder: (_) => const FilePickerScreen(allowMultiple: false),
      ),
    );
    if (result == null || result.isEmpty || !mounted) return;
    final path = result.first;
    if (path.toLowerCase().endsWith('.pdf')) {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => PdfReaderScreen(filePath: path)),
      );
    } else {
      GlobalFileOpener.open(context, path);
    }
  }

  /// Featured type tile — opens a browsable list of all matching files in
  /// phone storage (via the media index). kind is one of:
  /// docs | videos | audio | images.
  /// "docs" first asks the user which document type to browse.
  void _openFeaturedType(String kind) {
    if (kind == 'docs') {
      unawaited(_showDocTypeSheet(context));
      return;
    }

    // PDF and Slides lists stay reachable through the Documents chooser.
    final CategoryViewScreen screen;
    switch (kind) {
      case 'videos':
        screen = const CategoryViewScreen(
          categoryType: CategoryType.videos,
          title: 'Videos',
        );
      case 'audio':
        screen = const CategoryViewScreen(
          categoryType: CategoryType.audio,
          title: 'Audio',
        );
      case 'images':
      default:
        screen = const CategoryViewScreen(
          categoryType: CategoryType.photos,
          title: 'Images',
        );
    }
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => screen),
    );
  }

  /// Documents-chooser: every document extension SwordForge opens
  /// in-app, listed here so the user picks which list to browse.
  Future<void> _showDocTypeSheet(BuildContext context) async {
    const types = <({String label, String subtitle, IconData icon, Color color, Set<String> exts})>[
      (
        label: 'PDF',
        subtitle: 'Full reader with annotations & notes',
        icon: Icons.picture_as_pdf_rounded,
        color: Color(0xFFDF4B4B),
        exts: {'pdf'},
      ),
      (
        label: 'Word (DOCX)',
        subtitle: 'Rich reader with images · DOCX editor',
        icon: Icons.description_rounded,
        color: Color(0xFF2E68D9),
        exts: {'doc', 'docx', 'docm', 'odt', 'ott', 'rtf'},
      ),
      (
        label: 'Excel (XLSX)',
        subtitle: 'Sheets & CSVs in the spreadsheet viewer',
        icon: Icons.table_chart_rounded,
        color: Color(0xFF34A853),
        exts: {'xls', 'xlsx', 'xlsm', 'ods', 'csv', 'tsv'},
      ),
      (
        label: 'PowerPoint (PPTX)',
        subtitle: 'Slide viewer',
        icon: Icons.slideshow_rounded,
        color: Color(0xFFE07A34),
        exts: {'ppt', 'pptx', 'pptm', 'pps', 'odp'},
      ),
      (
        label: 'EPUB & Comics',
        subtitle: 'EPUB books and CBZ comics',
        icon: Icons.menu_book_rounded,
        color: Color(0xFFB05CE6),
        exts: {'epub', 'mobi', 'cbz'},
      ),
      (
        label: 'Markdown & HTML',
        subtitle: 'Rendered reader',
        icon: Icons.code_rounded,
        color: Color(0xFF61AFEF),
        exts: {'md', 'markdown', 'html', 'htm'},
      ),
      (
        label: 'Text & Notes',
        subtitle: 'Notepad editor',
        icon: Icons.notes_rounded,
        color: Color(0xFF189A8C),
        exts: {'txt', 'text', 'log'},
      ),
    ];

    final chosen = await showModalBottomSheet<({String label, Set<String> exts})>(
      context: context,
      backgroundColor: context.appBgDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                  color: sheetContext.appFgDim.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Text(
              'Browse documents by type',
              style: TextStyle(
                color: sheetContext.appFg,
                fontSize: 17,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Files from phone storage',
              style: TextStyle(
                color: sheetContext.appFgDim,
                fontSize: 12.5,
              ),
            ),
            const SizedBox(height: 12),
            for (final t in types)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: InkWell(
                  onTap: () => Navigator.pop(sheetContext, (label: t.label, exts: t.exts)),
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: t.color.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: t.color.withValues(alpha: 0.25)),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            color: t.color.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(t.icon, color: t.color, size: 21),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                t.label,
                                style: TextStyle(
                                  color: sheetContext.appFg,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 14.5,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                t.subtitle,
                                style: TextStyle(
                                  color: sheetContext.appFgDim,
                                  fontSize: 11.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Icon(
                          Icons.chevron_right_rounded,
                          color: sheetContext.appFgDim,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );

    if (!mounted || chosen == null) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CategoryViewScreen(
          categoryType: CategoryType.documents,
          title: chosen.label,
          extensionFilter: chosen.exts,
        ),
      ),
    );
  }

  Future<void> _showOcrLanguagePicker(BuildContext context) async {
    final Map<String, String> langs = OcrService.languageLabels;
    final String? chosen = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: context.appBgDark,
        title: Text(
          'Select OCR Language',
          style: TextStyle(color: context.appFg),
        ),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: langs.length,
            itemBuilder: (context, index) {
              final code = langs.keys.elementAt(index);
              final label = langs[code]!;
              return ListTile(
                title: Text(label, style: TextStyle(color: context.appFg)),
                trailing: code == _ocrLanguage
                    ? Icon(Icons.check, color: context.appAccent)
                    : null,
                onTap: () => Navigator.pop(ctx, code),
              );
            },
          ),
        ),
      ),
    );
    if (chosen != null && chosen != _ocrLanguage) {
      await OcrService.savePrefs(language: chosen);
      if (mounted) {
        setState(() => _ocrLanguage = chosen);
      }
    }
  }

  Future<void> _showOcrPsmPicker(BuildContext context) async {
    final Map<String, String> psms = {
      '1': 'Automatic page segmentation with OSD.',
      '3': 'Fully automatic page segmentation, but no OSD. (Default)',
      '4': 'Assume a single column of text of variable sizes.',
      '6': 'Assume a single uniform block of text.',
      '7': 'Treat the image as a single text line.',
      '8': 'Treat the image as a single word.',
      '11':
          'Sparse text. Find as much text as possible in no particular order.',
    };
    final String? chosen = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: context.appBgDark,
        title: Text(
          'Page Segmentation Mode',
          style: TextStyle(color: context.appFg),
        ),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: psms.length,
            itemBuilder: (context, index) {
              final code = psms.keys.elementAt(index);
              final desc = psms[code]!;
              return ListTile(
                title: Text(
                  'PSM $code',
                  style: TextStyle(
                    color: context.appFg,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                subtitle: Text(
                  desc,
                  style: TextStyle(color: context.appFgDim, fontSize: 12),
                ),
                trailing: code == _ocrPsm
                    ? Icon(Icons.check, color: context.appAccent)
                    : null,
                onTap: () => Navigator.pop(ctx, code),
              );
            },
          ),
        ),
      ),
    );
    if (chosen != null && chosen != _ocrPsm) {
      await OcrService.savePrefs(psm: chosen);
      if (mounted) {
        setState(() => _ocrPsm = chosen);
      }
    }
  }

  List<_ToolItem> get _allTools => [
    _ToolItem(
      title: 'Document Scanner',
      subtitle: 'Scan to PDF',
      icon: Icons.document_scanner,
      color: const Color(0xFF3CC1F2),
      category: 'Documents',
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const DocumentScannerScreen()),
      ),
    ),
    _ToolItem(
      title: 'Notepad',
      subtitle: 'Quick text notes',
      icon: Icons.sticky_note_2,
      color: context.appAmber,
      category: 'Documents',
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const NotepadScreen()),
      ),
    ),
    _ToolItem(
      title: 'Merge PDFs',
      subtitle: 'Combine files',
      icon: Icons.call_merge,
      color: const Color(0xFF8A4FD3),
      category: 'PDF',
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => const PdfMergeSplitScreen(mode: PdfToolMode.merge),
        ),
      ),
    ),
    _ToolItem(
      title: 'Split PDF',
      subtitle: 'Separate pages',
      icon: Icons.call_split,
      color: const Color(0xFF7AB0F5),
      category: 'PDF',
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => const PdfMergeSplitScreen(mode: PdfToolMode.split),
        ),
      ),
    ),
    _ToolItem(
      title: 'Create PDF',
      subtitle: 'From files',
      icon: Icons.picture_as_pdf,
      color: const Color(0xFFE07A34),
      category: 'PDF',
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => const PdfMergeSplitScreen(mode: PdfToolMode.merge),
        ),
      ),
    ),
    _ToolItem(
      title: 'Convert Files',
      subtitle: 'All formats',
      icon: Icons.sync_alt,
      color: context.appTeal,
      category: 'Conversion',
      onTap: _openConverter,
    ),
    _ToolItem(
      title: 'Extract Text',
      subtitle: 'Camera, docs & images',
      icon: Icons.translate,
      color: const Color(0xFF189A8C),
      category: 'Conversion',
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute<void>(builder: (_) => const OcrToolScreen()),
      ),
    ),
    _ToolItem(
      title: 'Recognition Language',
      subtitle:
          'Currently: ${OcrService.languageLabels[_ocrLanguage] ?? _ocrLanguage}',
      icon: Icons.public,
      color: context.appCyan,
      category: 'Conversion',
      onTap: () => _showOcrLanguagePicker(context),
    ),
    _ToolItem(
      title: 'Page Segmentation',
      subtitle: 'Page layout reading (PSM $_ocrPsm)',
      icon: Icons.tune,
      color: context.appFgDim,
      category: 'Conversion',
      onTap: () => _showOcrPsmPicker(context),
    ),
    _ToolItem(
      title: 'Find Duplicates',
      subtitle: 'Save space',
      icon: Icons.find_replace,
      color: const Color(0xFFC98A16),
      category: 'Files',
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const DuplicatesScreen()),
      ),
    ),
    _ToolItem(
      title: 'Recycle Bin',
      subtitle: 'Recover trashed items',
      icon: Icons.delete_outline,
      color: context.appRed,
      category: 'Files',
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const TrashScreen()),
      ),
    ),
    _ToolItem(
      title: 'Storage Analysis',
      subtitle: 'Clean & optimize',
      icon: Icons.donut_large,
      color: const Color(0xFFB05CE6),
      category: 'Files',
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const StorageAnalysisScreen()),
      ),
    ),
    _ToolItem(
      title: 'Convert Images',
      subtitle: 'JPG ↔ PNG batch',
      icon: Icons.swap_horiz_rounded,
      color: const Color(0xFF4FB566),
      category: 'Images',
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) =>
              const ImageToolsScreen(mode: ImageToolMode.convert),
        ),
      ),
    ),
    _ToolItem(
      title: 'Remove Background',
      subtitle: 'Transparent PNG',
      icon: Icons.auto_fix_high,
      color: const Color(0xFFE55FB1),
      category: 'Images',
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) =>
              const ImageToolsScreen(mode: ImageToolMode.removeBg),
        ),
      ),
    ),
    _ToolItem(
      title: 'Cloud Drives',
      subtitle: 'Drive · Dropbox · OpenDrive',
      icon: Icons.cloud_rounded,
      color: context.appBlue,
      category: 'Network',
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const CloudBrowserScreen()),
      ),
    ),
    _ToolItem(
      title: 'Network Servers',
      subtitle: 'WebDAV · SFTP · SMB/NAS',
      icon: Icons.dns,
      color: context.appPurple,
      category: 'Network',
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const NetworkScreen()),
      ),
    ),
    _ToolItem(
      title: 'LAN Share',
      subtitle: 'Share over Wi-Fi',
      icon: Icons.wifi,
      color: context.appTeal,
      category: 'Network',
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const LANSharingScreen()),
      ),
    ),
    _ToolItem(
      title: 'Bluetooth Transfer',
      subtitle: 'Send files via Bluetooth',
      icon: Icons.bluetooth,
      color: context.appBlue,
      category: 'Network',
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const BluetoothScreen()),
      ),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final filteredTools = _searchQuery.trim().isEmpty
        ? _allTools
        : _allTools
              .where(
                (t) =>
                    t.title.toLowerCase().contains(
                      _searchQuery.toLowerCase(),
                    ) ||
                    t.subtitle.toLowerCase().contains(
                      _searchQuery.toLowerCase(),
                    ) ||
                    t.category.toLowerCase().contains(
                      _searchQuery.toLowerCase(),
                    ),
              )
              .toList();

    // Group by category
    final Map<String, List<_ToolItem>> grouped = {};
    for (var tool in filteredTools) {
      grouped.putIfAbsent(tool.category, () => []).add(tool);
    }

    final categoryOrder = [
      'PDF',
      'Documents',
      'Images',
      'Conversion',
      'Files',
      'Network',
    ];

    final sortedCategories = grouped.keys.toList()
      ..sort((a, b) {
        int indexA = categoryOrder.indexOf(a);
        int indexB = categoryOrder.indexOf(b);
        if (indexA == -1) indexA = 999;
        if (indexB == -1) indexB = 999;
        if (indexA == indexB) return a.compareTo(b);
        return indexA.compareTo(indexB);
      });

    final hasSearch = _searchQuery.trim().isNotEmpty;

    return Scaffold(
      backgroundColor: context.appBg,
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            // ── Header ──
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 20, 0),
                child: Row(
                  children: [
                    // Drawer access on mobile: opens the Places & Tools sidebar.
                    IconButton(
                      tooltip: 'Menu',
                      icon: Icon(Icons.menu, color: context.appFgDim),
                      onPressed: widget.onOpenDrawer ??
                          () => Scaffold.of(context).openDrawer(),
                    ),
                    SfIconChip(
                      icon: Icons.plumbing_rounded,
                      color: context.appAccent,
                      size: 42,
                      iconSize: 22,
                    ),
                    const SizedBox(width: 12),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Tools',
                          style: TextStyle(
                            color: context.appHeading,
                            fontSize: 23,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          'Powerful utilities for your files',
                          style: TextStyle(
                            color: context.appFgDim,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            // ── Search ──
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                child: SfSearchField(
                  hint: 'Search tools...',
                  controller: _searchController,
                  onChanged: (val) => setState(() => _searchQuery = val),
                ),
              ),
            ),

            // ── Featured banner (hidden while searching) ──
            if (!hasSearch) ...[
              const SliverToBoxAdapter(child: SfSectionLabel('Featured')),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
                  child: _FeaturedFilesStrip(
                    onOpenFile: _openFeaturedFile,
                    onOpenType: _openFeaturedType,
                  ),
                ),
              ),
            ],

            // ── Tool categories ──
            if (filteredTools.isEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 60),
                  child: Column(
                    children: [
                      Icon(
                        Icons.search_off,
                        size: 56,
                        color: context.appFgDim.withValues(alpha: 0.5),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'No tools found',
                        style: TextStyle(
                          color: context.appFgDim,
                          fontSize: 15,
                        ),
                      ),
                    ],
                  ),
                ),
              )
            else ...[
              const SliverToBoxAdapter(
                child: SfSectionLabel('Tool categories', padding: EdgeInsets.fromLTRB(20, 24, 20, 10)),
              ),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                sliver: SliverList.separated(
                  itemCount: sortedCategories.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 14),
                  itemBuilder: (context, index) {
                    return _CategoryPanel(
                      category: sortedCategories[index],
                      items: grouped[sortedCategories[index]]!,
                    );
                  },
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 24)),
            ],
          ],
        ),
      ),
    );
  }
}

// ──────────────────────────────────────────────────────────────────────────
// Featured "Open Files" banner + quick file-type tiles. SwordForge is not a
// PDF-only toolbox: one wide "Open any file" card plus chips for the types
// users open most (Documents, Videos, Audio, Images). The Documents chip
// opens a full type-chooser (PDF, Word, Excel, Slides, EPUB, MD/HTML, Text),
// so PDF/Slides don't need their own tiles. Other chips open the picker and
// route through the universal opener.
// ──────────────────────────────────────────────────────────────────────────
class _FeaturedFilesStrip extends StatelessWidget {
  final VoidCallback onOpenFile;
  final void Function(String kind) onOpenType;
  const _FeaturedFilesStrip({
    required this.onOpenFile,
    required this.onOpenType,
  });

  static const List<
      ({
        String label,
        IconData icon,
        Color color,
        String types,
        String kind,
      })> _types = [
    (
      label: 'Documents',
      icon: Icons.description_rounded,
      color: Color(0xFF2E68D9),
      types: 'pdf',
      kind: 'docs',
    ),
    (
      label: 'Videos',
      icon: Icons.movie_rounded,
      color: Color(0xFFE04848),
      types: 'mp4',
      kind: 'videos',
    ),
    (
      label: 'Audio',
      icon: Icons.music_note_rounded,
      color: Color(0xFFB05CE6),
      types: 'mp3',
      kind: 'audio',
    ),
    (
      label: 'Images',
      icon: Icons.image_rounded,
      color: Color(0xFF34A853),
      types: 'jpg',
      kind: 'images',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // Wide "Open any file" banner — glow-lift accent card.
        SfGlowCard(
          onTap: onOpenFile,
          radius: 18,
          child: Row(
                children: [
                  SfIconChip(
                    icon: Icons.file_open_rounded,
                    color: context.appAccent,
                    size: 48,
                    iconSize: 24,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Open any file',
                          style: TextStyle(
                            color: context.appFg,
                            fontSize: 16.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          'PDF · Office · Media — opens in the right viewer',
                          style: TextStyle(
                            color: context.appFgDim,
                            fontSize: 12.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right_rounded, color: context.appAccent),
                ],
              ),
        ),
        const SizedBox(height: 12),
        // Quick type tiles — horizontally scrollable on narrow screens.
        SizedBox(
          height: 86,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _types.length,
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (context, index) {
              final t = _types[index];
              return SfGlowCard(
                onTap: () => onOpenType(t.kind),
                radius: 16,
                tint: t.color,
                child: SizedBox(
                  width: 92,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SfIconChip(
                        icon: t.icon,
                        color: t.color,
                        size: 38,
                        iconSize: 20,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        t.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: context.appFg,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

// ──────────────────────────────────────────────────────────────────────────
// Category panel — bordered card with a colored header row and a 2-column
// grid of tool mini-cards inside, as in the dark mockup.
// ──────────────────────────────────────────────────────────────────────────
class _CategoryPanel extends StatelessWidget {
  final String category;
  final List<_ToolItem> items;

  const _CategoryPanel({required this.category, required this.items});

  @override
  Widget build(BuildContext context) {
    final color = sfCategoryChipColor(category, context);

    return Container(
      decoration: BoxDecoration(
        color: context.appBgDark,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: context.appBorder),
      ),
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header row: colored chip + NAME + "N tools"
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 4, 6, 10),
            child: Row(
              children: [
                Icon(sfCategoryIcon(category), color: color, size: 20),
                const SizedBox(width: 8),
                Text(
                  category.toUpperCase(),
                  style: TextStyle(
                    color: color,
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.0,
                  ),
                ),
                const Spacer(),
                Text(
                  '${items.length} tools',
                  style: TextStyle(
                    color: context.appFgDim,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                Icon(Icons.chevron_right_rounded,
                    color: context.appFgDim.withValues(alpha: 0.6), size: 18),
              ],
            ),
          ),
          // Inner mini-cards, 2 per row
          LayoutBuilder(builder: (context, constraints) {
            const gap = 10.0;
            final cardW = (constraints.maxWidth - gap) / 2;
            return Wrap(
              runSpacing: gap,
              spacing: gap,
              children: [
                for (final tool in items)
                  _ToolMiniCard(
                    width: cardW,
                    title: tool.title,
                    subtitle: tool.subtitle,
                    icon: tool.icon,
                    color: tool.color,
                    onTap: tool.onTap,
                  ),
              ],
            );
          }),
        ],
      ),
    );
  }
}

class _ToolMiniCard extends StatelessWidget {
  final double width;
  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  const _ToolMiniCard({
    required this.width,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: SfGlowCard(
        onTap: onTap,
        radius: 14,
        tint: color,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: color, size: 20),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: context.appFg,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: context.appFgDim,
                        fontSize: 10.5,
                        height: 1.25,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
