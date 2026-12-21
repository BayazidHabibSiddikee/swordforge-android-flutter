import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:file_picker/file_picker.dart';
import '../theme/theme.dart';
import '../services/doc_converter.dart';
import '../utils/constants.dart' show AppPaths;
import '../services/points_service.dart';
import '../services/ad_manager.dart';

enum PdfToolMode { merge, split }

/// Screen for merging multiple PDFs into one, or splitting a single PDF.
/// Output folder is always shown and the user can change it by tapping.
class PdfMergeSplitScreen extends StatefulWidget {
  final PdfToolMode mode;
  const PdfMergeSplitScreen({super.key, required this.mode});

  @override
  State<PdfMergeSplitScreen> createState() => _PdfMergeSplitScreenState();
}

class _PdfMergeSplitScreenState extends State<PdfMergeSplitScreen> {
  // ── Merge state ──────────────────────────────────────────────────────────
  final List<String> _mergeFiles = [];

  // ── Split state ──────────────────────────────────────────────────────────
  String? _splitFile;
  int _splitPageCount = 0;
  final _rangeController = TextEditingController(text: 'all');

  // ── Output folder (shared) ───────────────────────────────────────────────
  late String _outDir;

  // ── Shared ───────────────────────────────────────────────────────────────
  bool _busy = false;
  String _status = '';
  String? _resultPath;

  @override
  void initState() {
    super.initState();
    _outDir = AppPaths.swordfmDownloads;
  }

  @override
  void dispose() {
    _rangeController.dispose();
    super.dispose();
  }

  // ─────────────────────────────────────────────────────────────────────────
  // File picking helpers
  // ─────────────────────────────────────────────────────────────────────────

  Future<void> _pickOutputDir() async {
    final picked = await FilePicker.getDirectoryPath(
      dialogTitle: 'Choose output folder',
    );
    if (!mounted) return;
    if (picked != null && picked.isNotEmpty) {
      setState(() => _outDir = picked);
    }
  }

  Future<void> _pickMergeFiles() async {
    final picked = await FilePicker.pickFiles(
      allowMultiple: true,
      type: FileType.custom,
      allowedExtensions: ['pdf'],
    );
    if (!mounted) return;
    final paths = picked
        .map((f) => f.path!)
        .where((p) => !_mergeFiles.contains(p))
        .toList();
    setState(() => _mergeFiles.addAll(paths));
  }

  Future<void> _pickSplitFile() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf'],
    );
    if (picked.isEmpty || picked.first.path == null) return;
    final path = picked.first.path!;
    final count = await DocConverter.getPdfPageCount(path);
    if (!mounted) return;
    setState(() {
      _splitFile = path;
      _splitPageCount = count ?? 0;
      _rangeController.text = count != null ? '1-$count' : 'all';
      // Default output folder = same folder as the input file
      _outDir = p.dirname(path);
    });
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Actions
  // ─────────────────────────────────────────────────────────────────────────

  Future<void> _doMerge() async {
    if (_mergeFiles.length < 2) {
      _showSnack('Add at least 2 PDF files to merge', isError: true);
      return;
    }
    // ── Points gate: 7 pts ──────────────────────────────────────────────
    final ps = PointsService.instance;
    bool proceeded = false;
    await AdManager.gateFeature(
      context: context,
      cost: 7,
      actionName: 'Merge PDF',
      spendAction: () => ps.spendMergeSplit(),
      onSuccess: () => proceeded = true,
    );
    if (!proceeded || !mounted) return;
    setState(() {
      _busy = true;
      _status = 'Merging ${_mergeFiles.length} PDFs…';
      _resultPath = null;
    });
    try {
      final out = await DocConverter.mergePdfs(_mergeFiles, outputDir: _outDir);
      if (!mounted) return;
      if (out != null) {
        setState(() {
          _status = 'Done! Saved to:\n$out';
          _resultPath = out;
        });
      } else {
        setState(
          () => _status = 'Merge failed. Check that all files are valid PDFs.',
        );
      }
    } catch (e) {
      if (mounted) setState(() => _status = 'Error: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _doSplit() async {
    if (_splitFile == null) {
      _showSnack('Pick a PDF file first', isError: true);
      return;
    }
    // ── Points gate: 7 pts ──────────────────────────────────────────────
    final ps = PointsService.instance;
    bool proceeded = false;
    await AdManager.gateFeature(
      context: context,
      cost: 7,
      actionName: 'Split PDF',
      spendAction: () => ps.spendMergeSplit(),
      onSuccess: () => proceeded = true,
    );
    if (!proceeded || !mounted) return;
    setState(() {
      _busy = true;
      _status = 'Splitting PDF…';
      _resultPath = null;
    });
    try {
      final range = _rangeController.text.trim();
      final outDir = await DocConverter.splitPdf(
        _splitFile!,
        range: range,
        outputDir: _outDir,
      );
      if (!mounted) return;
      if (outDir != null) {
        setState(() {
          _status = 'Done! Pages saved to:\n$outDir';
          _resultPath = outDir;
        });
      } else {
        setState(
          () => _status = 'Split failed. Check the page range and try again.',
        );
      }
    } catch (e) {
      if (mounted) setState(() => _status = 'Error: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showSnack(String msg, {bool isError = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? OneDarkColors.red : OneDarkColors.green,
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // UI
  // ─────────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final isMerge = widget.mode == PdfToolMode.merge;
    return Scaffold(
      backgroundColor: OneDarkColors.bg,
      appBar: AppBar(
        title: Text(isMerge ? 'Merge PDFs' : 'Split PDF'),
        backgroundColor: OneDarkColors.bg,
        foregroundColor: OneDarkColors.fg,
        elevation: 0,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            isMerge ? _buildMergeUI() : _buildSplitUI(),
            const SizedBox(height: 16),
            _buildOutputFolderSelector(),
          ],
        ),
      ),
    );
  }

  // ── Output folder selector ────────────────────────────────────────────────
  Widget _buildOutputFolderSelector() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
            'OUTPUT FOLDER',
            style: TextStyle(
              color: OneDarkColors.purple,
              fontSize: 11,
              fontWeight: FontWeight.bold,
              letterSpacing: 1.2,
            ),
          ),
        ),
        Card(
          color: OneDarkColors.bgDark,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: OneDarkColors.cyan.withValues(alpha: 0.4)),
          ),
          child: ListTile(
            leading: Icon(Icons.folder, color: OneDarkColors.amber),
            title: Text(
              p.basename(_outDir),
              style: TextStyle(
                color: OneDarkColors.fg,
                fontWeight: FontWeight.w600,
              ),
            ),
            subtitle: Text(
              _outDir,
              style: TextStyle(color: OneDarkColors.fgDim, fontSize: 11),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: TextButton(
              onPressed: _busy ? null : _pickOutputDir,
              child: Text(
                'Change',
                style: TextStyle(color: OneDarkColors.cyan),
              ),
            ),
          ),
        ),
      ],
    );
  }

  // ── Merge UI ─────────────────────────────────────────────────────────────

  Widget _buildMergeUI() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionCard(
          icon: Icons.info_outline,
          color: OneDarkColors.cyan,
          title: 'How it works',
          body:
              'Select multiple PDF files in the order you want them merged. '
              'Drag to reorder. Tap "Change" below to choose where to save.',
        ),
        const SizedBox(height: 16),

        // File list
        ...List.generate(_mergeFiles.length, (i) {
          final path = _mergeFiles[i];
          return Card(
            color: OneDarkColors.bgDark,
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              leading: Text(
                '${i + 1}',
                style: TextStyle(
                  color: OneDarkColors.cyan,
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                ),
              ),
              title: Text(
                p.basename(path),
                style: TextStyle(color: OneDarkColors.fg, fontSize: 13),
              ),
              subtitle: Text(
                path,
                style: TextStyle(color: OneDarkColors.fgDim, fontSize: 11),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (i > 0)
                    IconButton(
                      icon: Icon(
                        Icons.arrow_upward,
                        color: OneDarkColors.fgDim,
                        size: 18,
                      ),
                      onPressed: () => setState(() {
                        _mergeFiles.removeAt(i);
                        _mergeFiles.insert(i - 1, path);
                      }),
                    ),
                  if (i < _mergeFiles.length - 1)
                    IconButton(
                      icon: Icon(
                        Icons.arrow_downward,
                        color: OneDarkColors.fgDim,
                        size: 18,
                      ),
                      onPressed: () => setState(() {
                        _mergeFiles.removeAt(i);
                        _mergeFiles.insert(i + 1, path);
                      }),
                    ),
                  IconButton(
                    icon: Icon(Icons.close, color: OneDarkColors.red, size: 18),
                    onPressed: () => setState(() => _mergeFiles.removeAt(i)),
                  ),
                ],
              ),
            ),
          );
        }),

        // Add files button
        OutlinedButton.icon(
          onPressed: _busy ? null : _pickMergeFiles,
          icon: Icon(Icons.add, color: OneDarkColors.cyan),
          label: Text(
            'Add PDF files',
            style: TextStyle(color: OneDarkColors.cyan),
          ),
          style: OutlinedButton.styleFrom(
            side: BorderSide(color: OneDarkColors.cyan),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          ),
        ),
        const SizedBox(height: 24),

        _buildStatusAndAction(
          label: 'Merge ${_mergeFiles.length} PDFs',
          icon: Icons.call_merge,
          color: OneDarkColors.green,
          onPressed: _doMerge,
        ),
      ],
    );
  }

  // ── Split UI ─────────────────────────────────────────────────────────────

  Widget _buildSplitUI() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionCard(
          icon: Icons.info_outline,
          color: OneDarkColors.cyan,
          title: 'Page range format',
          body:
              '• "all" — extract every page as a separate PDF\n'
              '• "1-5" — pages 1 to 5 only\n'
              '• "2,4,7" — specific pages\n'
              '• "1-3,6,8-10" — mixed ranges\n'
              'Each page or range becomes its own PDF file.',
        ),
        const SizedBox(height: 16),

        // File picker
        Card(
          color: OneDarkColors.bgDark,
          child: ListTile(
            leading: Icon(Icons.picture_as_pdf, color: OneDarkColors.red),
            title: Text(
              _splitFile != null ? p.basename(_splitFile!) : 'No file selected',
              style: TextStyle(color: OneDarkColors.fg),
            ),
            subtitle: _splitPageCount > 0
                ? Text(
                    '$_splitPageCount pages  •  tap to change',
                    style: TextStyle(color: OneDarkColors.fgDim, fontSize: 12),
                  )
                : Text(
                    'Tap to pick a PDF',
                    style: TextStyle(color: OneDarkColors.fgDim, fontSize: 12),
                  ),
            trailing: Icon(Icons.folder_open, color: OneDarkColors.cyan),
            onTap: _busy ? null : _pickSplitFile,
          ),
        ),
        const SizedBox(height: 12),

        // Range input
        TextField(
          controller: _rangeController,
          style: TextStyle(color: OneDarkColors.fg),
          decoration: InputDecoration(
            labelText: 'Page range',
            labelStyle: TextStyle(color: OneDarkColors.fgDim),
            hintText: 'e.g. 1-5 or all',
            hintStyle: TextStyle(color: OneDarkColors.fgDim),
            enabledBorder: OutlineInputBorder(
              borderSide: BorderSide(color: OneDarkColors.fgDim),
            ),
            focusedBorder: OutlineInputBorder(
              borderSide: BorderSide(color: OneDarkColors.cyan),
            ),
          ),
        ),
        const SizedBox(height: 24),

        _buildStatusAndAction(
          label: 'Split PDF',
          icon: Icons.call_split,
          color: OneDarkColors.red,
          onPressed: _doSplit,
        ),
      ],
    );
  }

  // ── Shared widgets ────────────────────────────────────────────────────────

  Widget _sectionCard({
    required IconData icon,
    required Color color,
    required String title,
    required String body,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: color,
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  body,
                  style: TextStyle(
                    color: OneDarkColors.fgDim,
                    fontSize: 12,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusAndAction({
    required String label,
    required IconData icon,
    required Color color,
    required VoidCallback onPressed,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_status.isNotEmpty) ...[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: OneDarkColors.bgDark,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              _status,
              style: TextStyle(
                color: _resultPath != null
                    ? OneDarkColors.green
                    : OneDarkColors.fgDim,
                fontSize: 12,
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (_busy)
          const Center(child: CircularProgressIndicator())
        else
          ElevatedButton.icon(
            onPressed: onPressed,
            icon: Icon(icon, size: 18),
            label: Text(label),
            style: ElevatedButton.styleFrom(
              backgroundColor: color,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              textStyle: const TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 15,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
          ),
      ],
    );
  }
}
