import 'dart:io';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_quill/quill_delta.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../services/docx_reader.dart';
import '../services/docx_writer.dart';
import '../theme/theme.dart';

/// Full-screen DOCX rich-text editor powered by flutter_quill.
///
/// Opening flow:
///   1. Reads the .docx file and parses it with [DocxReader].
///   2. Converts the parsed [DocxDocument] into a Quill [Delta].
///   3. Presents the Quill editor with a formatting toolbar.
///
/// Saving flow:
///   1. Gets the current [Delta] from [QuillController].
///   2. [DocxWriter.writeDelta] converts it back to a .docx file.
///   3. Overwrites the original file (with a backup first).
///
/// Supported formatting: bold, italic, underline, strike, inline code,
/// colour, font-size, headings 1–6, ordered/unordered lists, blockquote,
/// code-block.
class DocxEditorScreen extends StatefulWidget {
  final String filePath;
  const DocxEditorScreen({super.key, required this.filePath});

  @override
  State<DocxEditorScreen> createState() => _DocxEditorScreenState();
}

class _DocxEditorScreenState extends State<DocxEditorScreen> {
  QuillController? _controller;
  final FocusNode _focusNode = FocusNode();
  final ScrollController _scrollCtrl = ScrollController();

  bool _loading = true;
  bool _saving = false;
  String? _error;
  bool _modified = false;

  String get _fileName => p.basename(widget.filePath);

  // ── Lifecycle ──────────────────────────────────────────────────────────────

  @override
  void initState() {
    super.initState();
    _loadDocument();
  }

  @override
  void dispose() {
    _controller?.dispose();
    _focusNode.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  // ── Load ───────────────────────────────────────────────────────────────────

  Future<void> _loadDocument() async {
    try {
      // Parse DOCX in a background isolate so the UI stays responsive.
      final doc = await Isolate.run(() => DocxReader.parse(widget.filePath));
      final delta = _docxDocumentToDelta(doc);
      if (!mounted) return;
      setState(() {
        _controller = QuillController(
          document: Document.fromDelta(delta),
          selection: const TextSelection.collapsed(offset: 0),
        )..addListener(_onDocumentChanged);
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  void _onDocumentChanged() {
    if (!_modified) setState(() => _modified = true);
  }

  // ── Save ───────────────────────────────────────────────────────────────────

  Future<void> _save() async {
    if (_controller == null || _saving) return;
    setState(() => _saving = true);

    try {
      final delta = _controller!.document.toDelta();

      // Write to a temp file first, then atomically replace the original.
      final tmp = await getTemporaryDirectory();
      final tmpPath = p.join(tmp.path, '${p.basenameWithoutExtension(_fileName)}_edit.docx');

      await DocxWriter.writeDelta(delta, tmpPath);

      // Backup original
      final original = File(widget.filePath);
      final backup = File('${widget.filePath}.bak');
      if (original.existsSync()) await original.copy(backup.path);

      // Replace
      await File(tmpPath).copy(widget.filePath);
      await backup.delete();

      if (!mounted) return;
      setState(() {
        _saving = false;
        _modified = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Saved successfully'),
          backgroundColor: OneDarkColors.green,
          duration: const Duration(seconds: 2),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Save failed: $e'),
          backgroundColor: OneDarkColors.red,
        ),
      );
    }
  }

  // ── Unsaved-changes guard ──────────────────────────────────────────────────

  Future<bool> _onWillPop() async {
    if (!_modified) return true;
    final result = await showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: OneDarkColors.bgDark,
        title: Text('Unsaved Changes', style: TextStyle(color: OneDarkColors.fg)),
        content: Text(
          'You have unsaved changes. What would you like to do?',
          style: TextStyle(color: OneDarkColors.fgDim),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, 'discard'),
            child: Text('Discard', style: TextStyle(color: OneDarkColors.red)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, 'cancel'),
            child: Text('Cancel', style: TextStyle(color: OneDarkColors.fgDim)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, 'save'),
            child: Text('Save', style: TextStyle(color: OneDarkColors.cyan)),
          ),
        ],
      ),
    );
    if (result == 'save') {
      await _save();
      return true;
    }
    return result == 'discard';
  }

  // ── Delta conversion ───────────────────────────────────────────────────────

  /// Converts a parsed [DocxDocument] into a Quill [Delta].
  ///
  /// This is a best-effort conversion: complex layout features that
  /// [DocxReader] normalises (floating images, headers/footers) are
  /// represented as plain text or omitted.
  static Delta _docxDocumentToDelta(DocxDocument doc) {
    final delta = Delta();

    for (final block in doc.blocks) {
      if (block is DocxParagraph) {
        for (final run in block.runs) {
          // DocxRun.style is DocxTextStyle which has bold/italic/underline/strike/color
          final s = run.style;
          final attrs = <String, dynamic>{};
          if (s.bold == true) attrs['bold'] = true;
          if (s.italic == true) attrs['italic'] = true;
          if (s.underline == true) attrs['underline'] = true;
          if (s.strike == true) attrs['strike'] = true;
          // color is int? (ARGB) — convert to #RRGGBB hex string for Quill
          if (s.color != null) {
            final hex = s.color!.toRadixString(16).padLeft(6, '0').substring(0, 6);
            attrs['color'] = '#$hex';
          }
          delta.insert(run.text, attrs.isEmpty ? null : attrs);
        }
        // Block-level newline with heading/list attributes
        final blockAttrs = <String, dynamic>{};
        if (block.headingLevel > 0) {
          blockAttrs['header'] = block.headingLevel;
        }
        final marker = block.marker;
        if (marker != null) {
          blockAttrs['list'] = marker.bullet ? 'bullet' : 'ordered';
        }
        delta.insert('\n', blockAttrs.isEmpty ? null : blockAttrs);
      } else if (block is DocxTable) {
        // Tables: flatten to plain text rows separated by newlines.
        for (final row in block.rows) {
          final cells = row.cells.map((c) {
            return c.blocks
                .whereType<DocxParagraph>()
                .expand((p) => p.runs)
                .map((r) => r.text)
                .join('');
          }).join('\t');
          delta.insert('$cells\n');
        }
      }
    }

    // Ensure the delta ends with a newline (required by Quill)
    final ops = delta.toList();
    if (ops.isEmpty ||
        !(ops.last.data is String &&
            (ops.last.data as String).endsWith('\n'))) {
      delta.insert('\n');
    }

    return delta;
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_modified,
      onPopInvokedWithResult: (didPop, _) async {
        if (!didPop) {
          final canPop = await _onWillPop();
          if (canPop && mounted) Navigator.pop(context);
        }
      },
      child: Scaffold(
        backgroundColor: Colors.white,
        appBar: AppBar(
          backgroundColor: OneDarkColors.bgDark,
          foregroundColor: OneDarkColors.fg,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _fileName,
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              if (_modified)
                Text(
                  'Unsaved changes',
                  style: TextStyle(fontSize: 11, color: OneDarkColors.amber),
                ),
            ],
          ),
          actions: [
            if (_saving)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: OneDarkColors.cyan,
                  ),
                ),
              )
            else
              IconButton(
                icon: Icon(
                  Icons.save_rounded,
                  color: _modified ? OneDarkColors.cyan : OneDarkColors.fgDim,
                ),
                tooltip: 'Save',
                onPressed: _modified ? _save : null,
              ),
          ],
        ),
        body: _buildBody(),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: OneDarkColors.cyan),
            const SizedBox(height: 16),
            Text(
              'Opening document…',
              style: TextStyle(color: OneDarkColors.fgDim),
            ),
          ],
        ),
      );
    }

    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline, color: OneDarkColors.red, size: 48),
              const SizedBox(height: 16),
              Text(
                'Could not open document',
                style: TextStyle(
                  color: OneDarkColors.fg,
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                _error!,
                style: TextStyle(color: OneDarkColors.fgDim, fontSize: 13),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      children: [
        // Formatting toolbar
        _buildToolbar(),
        const Divider(height: 1),
        // Editor
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
            child: QuillEditor(
              controller: _controller!,
              focusNode: _focusNode,
              scrollController: _scrollCtrl,
              config: const QuillEditorConfig(
                placeholder: 'Start typing…',
                scrollable: true,
                autoFocus: true,
                expands: false,
                padding: EdgeInsets.only(bottom: 80),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildToolbar() {
    return Container(
      color: OneDarkColors.bgDark,
      child: QuillSimpleToolbar(
        controller: _controller!,
        config: QuillSimpleToolbarConfig(
          toolbarIconAlignment: WrapAlignment.start,
          showAlignmentButtons: true,
          showBackgroundColorButton: true,
          showColorButton: true,
          showCodeBlock: true,
          showInlineCode: true,
          showQuote: true,
          showListCheck: false,
          showSearchButton: false,
          showHeaderStyle: true,
          showUndo: true,
          showRedo: true,
          buttonOptions: QuillSimpleToolbarButtonOptions(
            base: QuillToolbarBaseButtonOptions(
              iconTheme: QuillIconTheme(
                iconButtonUnselectedData: IconButtonData(
                  color: OneDarkColors.fg,
                ),
                iconButtonSelectedData: IconButtonData(
                  color: OneDarkColors.cyan,
                  style: ButtonStyle(
                    backgroundColor: WidgetStatePropertyAll(
                      OneDarkColors.cyan.withValues(alpha: 0.15),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
