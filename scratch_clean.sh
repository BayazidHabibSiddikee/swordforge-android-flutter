sed -i '/bool _previewVisible/d' lib/main.dart
sed -i '/FileSystemEntity? _selectedItem/d' lib/main.dart
sed -i '/void _collapseLeftPanel()/,/^  }/d' lib/main.dart
sed -i '/List<Widget> _buildBreadcrumbs()/,/^  }/d' lib/main.dart
sed -i '/Widget _buildSidebarToolView()/,/^  }/d' lib/main.dart
