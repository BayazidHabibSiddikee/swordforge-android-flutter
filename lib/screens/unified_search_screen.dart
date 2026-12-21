import 'dart:async';
import 'package:flutter/material.dart';
import 'package:open_file/open_file.dart';
import 'package:path/path.dart' as p;
import '../theme/app_colors.dart';
import '../services/media_indexer_service.dart';
import 'tools_screen.dart'; // To open tools

class UnifiedSearchScreen extends StatefulWidget {
  const UnifiedSearchScreen({super.key});

  @override
  State<UnifiedSearchScreen> createState() => _UnifiedSearchScreenState();
}

class _SearchResult {
  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback onTap;

  _SearchResult({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.onTap,
  });
}

class _UnifiedSearchScreenState extends State<UnifiedSearchScreen> {
  final TextEditingController _searchController = TextEditingController();
  List<_SearchResult> _results = [];
  bool _isLoading = false;
  Timer? _debounce;

  final List<Map<String, dynamic>> _availableTools = [
    {'name': 'PDF Tools', 'icon': Icons.picture_as_pdf_outlined},
    {'name': 'Converter', 'icon': Icons.transform_outlined},
    {'name': 'OCR', 'icon': Icons.document_scanner_outlined},
    {'name': 'Scanner', 'icon': Icons.camera_alt_outlined},
    {'name': 'Archives', 'icon': Icons.folder_zip_outlined},
    {'name': 'Notepad', 'icon': Icons.edit_note},
  ];

  @override
  void initState() {
    super.initState();
    // Pre-build index in background if not already built
    MediaIndexerService().buildGlobalIndex();
    
    _searchController.addListener(_onSearchChanged);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _onSearchChanged() {
    if (_debounce?.isActive ?? false) _debounce!.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      _performSearch(_searchController.text);
    });
  }

  Future<void> _performSearch(String query) async {
    if (query.trim().isEmpty) {
      if (mounted) setState(() => _results = []);
      return;
    }

    if (mounted) setState(() => _isLoading = true);

    final q = query.toLowerCase();
    List<_SearchResult> newResults = [];

    // 1. Search Tools
    for (var tool in _availableTools) {
      if ((tool['name'] as String).toLowerCase().contains(q)) {
        newResults.add(_SearchResult(
          title: tool['name'] as String,
          subtitle: 'Tool',
          icon: tool['icon'] as IconData,
          onTap: () {
            Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => const ToolsScreen()));
          },
        ));
      }
    }

    // 2. Search Local Files using cached engine
    final files = await MediaIndexerService().searchLocalFiles(query);
    
    for (var file in files) {
      newResults.add(_SearchResult(
        title: p.basename(file.path),
        subtitle: file.path,
        icon: Icons.insert_drive_file_outlined,
        onTap: () => OpenFile.open(file.path),
      ));
    }

    if (mounted) {
      setState(() {
        _results = newResults;
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.appBg,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16.0),
              child: Row(
                children: [
                  IconButton(
                    icon: Icon(Icons.arrow_back, color: context.appFg),
                    onPressed: () => Navigator.pop(context),
                  ),
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      decoration: BoxDecoration(
                        color: context.appBgDark,
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(color: context.appFgDim.withValues(alpha: 0.2)),
                      ),
                      child: TextField(
                        controller: _searchController,
                        style: TextStyle(color: context.appFg),
                        decoration: InputDecoration(
                          hintText: 'Search Storage and Cloud...',
                          hintStyle: TextStyle(color: context.appFgDim),
                          border: InputBorder.none,
                          icon: Icon(Icons.search, color: context.appFgDim),
                        ),
                        autofocus: true,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (_isLoading)
              const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child: _results.isEmpty && _searchController.text.isNotEmpty && !_isLoading
                  ? Center(
                      child: Text(
                        'No results found for "\${_searchController.text}"',
                        style: TextStyle(color: context.appFgDim),
                      ),
                    )
                  : ListView.builder(
                      itemCount: _results.length,
                      itemBuilder: (context, index) {
                        final res = _results[index];
                        return ListTile(
                          leading: Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: context.appBgDark,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Icon(res.icon, color: context.appCyan),
                          ),
                          title: Text(
                            res.title,
                            style: TextStyle(color: context.appFg),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            res.subtitle,
                            style: TextStyle(color: context.appFgDim, fontSize: 12),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onTap: res.onTap,
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
