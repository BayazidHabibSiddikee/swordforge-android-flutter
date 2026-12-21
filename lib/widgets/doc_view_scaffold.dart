import 'package:flutter/material.dart';
import '../theme/theme.dart';

/// Shared scaffold for the HTML, Markdown, and DOCX viewers.
///
/// Provides a unified app bar with a consistent title style, optional
/// action buttons, and a page-paper background (light grey outer canvas,
/// white content card with shadow) that matches a Google Docs–style look.
///
/// Each viewer passes its own [body] — the scaffold only handles chrome.
class DocViewScaffold extends StatelessWidget {
  final String fileName;
  final Widget body;
  final List<Widget> actions;

  /// When true, the body fills the full scaffold area without the page-paper
  /// wrapper (used by the HTML WebView which draws its own content).
  final bool rawBody;

  const DocViewScaffold({
    super.key,
    required this.fileName,
    required this.body,
    this.actions = const [],
    this.rawBody = false,
  });

  @override
  Widget build(BuildContext context) {
    // Page-canvas colour: slightly darker than the system bg so the white
    // paper card is visually lifted off the surface.
    final canvasColor = OneDarkColors.bgDark;

    return Scaffold(
      backgroundColor: canvasColor,
      appBar: AppBar(
        backgroundColor: OneDarkColors.bgDark,
        foregroundColor: OneDarkColors.fg,
        elevation: 0,
        iconTheme: IconThemeData(color: OneDarkColors.fg),
        title: Text(
          fileName,
          style: TextStyle(
            color: OneDarkColors.fg,
            fontSize: 14,
            fontWeight: FontWeight.w500,
          ),
          overflow: TextOverflow.ellipsis,
        ),
        actions: actions,
      ),
      body: rawBody ? body : _PagePaper(child: body),
    );
  }
}

/// White "paper" card centred on a grey canvas, with a subtle shadow —
/// the same visual metaphor Google Docs uses.
///
/// On narrow screens the paper fills the available width with 8 px gutters.
/// On wide screens it is capped at 860 px so lines stay readable.
class _PagePaper extends StatelessWidget {
  final Widget child;
  const _PagePaper({required this.child});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final pageWidth = (constraints.maxWidth - 16).clamp(0.0, 860.0);
        return SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Center(
            child: Container(
              width: pageWidth,
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.all(Radius.circular(2)),
                boxShadow: [
                  BoxShadow(
                    color: Color(0x33000000),
                    blurRadius: 8,
                    offset: Offset(0, 2),
                  ),
                ],
              ),
              // Generous A4-proportioned margins: 32 px horizontal, 40 px
              // vertical — matches Word / Docs default margins at 96 dpi.
              padding: const EdgeInsets.fromLTRB(32, 40, 32, 56),
              child: child,
            ),
          ),
        );
      },
    );
  }
}
