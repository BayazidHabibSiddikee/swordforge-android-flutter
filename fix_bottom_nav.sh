#!/bin/bash
sed -i 's/StorageAnalysisScreen(rootPath: AppPaths.home),/const EarnPointsScreen(),/g' lib/main.dart
sed -i 's/NavigationDestination(icon: Icon(Icons.bar_chart), label: '"'"'Storage'"'"'),/NavigationDestination(icon: Icon(Icons.stars), label: '"'"'Earn'"'"'),/g' lib/main.dart
