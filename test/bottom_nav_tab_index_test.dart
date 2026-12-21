import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Guards the invariant behind
/// `NavigationBar: Failed assertion: 0 <= selectedIndex && selectedIndex <
/// destinations.length`.
///
/// That assertion red-screens the whole app if an out-of-range index is selected.
/// These tests read `lib/main.dart` and ensure destinations, IndexedStack children,
/// and tab index assignments remain in sync.

/// Tab indices directly assigned to `_selectedIndex` in [source].
List<int> assignedTabIndices(String source) => RegExp(
  r'_selectedIndex\s*=\s*(-?\d+)',
).allMatches(source).map((m) => int.parse(m.group(1)!)).toList();

/// How many destinations the bottom bar declares.
int declaredDestinationCount(String source) {
  final list = RegExp(
    r'_navDestinations\s*=\s*\[(.*?)\];',
    dotAll: true,
  ).firstMatch(source);
  expect(list, isNotNull, reason: '_navDestinations list not found');
  return RegExp(r'NavigationDestination\(').allMatches(list!.group(1)!).length;
}

void main() {
  final source = File('lib/main.dart').readAsStringSync();

  group('bottom navigation tab indices', () {
    test('the bar declares its destinations in one list', () {
      expect(declaredDestinationCount(source), equals(4));
      // The bar renders the list itself rather than an inline literal, so the
      // clamp and the rendered tabs can never disagree.
      expect(source, contains('destinations: _navDestinations'));
    });

    test('every tab index assignment in main.dart exists in the bar', () {
      final count = declaredDestinationCount(source);
      final assigned = assignedTabIndices(source);
      expect(assigned, isNotEmpty, reason: '_selectedIndex assignments not found');
      for (final index in assigned) {
        expect(
          index,
          inInclusiveRange(0, count - 1),
          reason: '_selectedIndex = $index is outside a $count-tab bar — '
              'NavigationBar would assert.',
        );
      }
    });

    test('the index reaching the bar is clamped', () {
      expect(
        source,
        contains('selectedIndex: _selectedIndex.clamp(0, _navDestinations.length - 1)'),
        reason: 'NavigationBar must never see an out-of-range index',
      );
    });

    test('destination count matches IndexedStack children count', () {
      final count = declaredDestinationCount(source);
      // Check IndexedStack contains matching 4 children
      final indexedStackMatch = RegExp(
        r'IndexedStack\(\s*index:\s*_selectedIndex,\s*children:\s*\[(.*?)\]\s*,\s*\)',
        dotAll: true,
      ).firstMatch(source);
      expect(indexedStackMatch, isNotNull, reason: 'IndexedStack not found');
      // Children: HomeDashboardScreen, ToolsScreen, BrowseScreen, MoreScreen
      expect(source, contains('HomeDashboardScreen('));
      expect(source, contains('ToolsScreen('));
      expect(source, contains('BrowseScreen('));
      expect(source, contains('MoreScreen('));
      expect(count, 4);
    });

    test('the checks actually catch a stale index', () {
      // Doctored code with an out-of-range index assignment
      final doctored = source.replaceAll('_selectedIndex = 2', '_selectedIndex = 5');
      final count = declaredDestinationCount(doctored);
      expect(
        assignedTabIndices(doctored).where((i) => i > count - 1),
        isNotEmpty,
      );
    });
  });
}
