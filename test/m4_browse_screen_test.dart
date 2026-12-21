import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swordfm/screens/browse_screen.dart';

void main() {
  testWidgets('BrowseScreen renders locations and UI constraints correctly', (WidgetTester tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('com.swordfm/devices'),
      (MethodCall methodCall) async {
        if (methodCall.method == 'getStorageVolumes') {
          return [];
        }
        return null;
      },
    );

    // Build our app and trigger a frame.
    await tester.pumpWidget(const MaterialApp(
      home: BrowseScreen(),
    ));
    await tester.pump(); // wait for initState and microtasks
    await tester.pump(const Duration(seconds: 1)); // wait for getStorageVolumes()

    // Verify header exists
    expect(find.text('Browse'), findsOneWidget);

    // Verify some known locations exist
    expect(find.text('Phone storage'), findsOneWidget);
    expect(find.text('Google Drive'), findsOneWidget);
    expect(find.text('Dropbox'), findsOneWidget);
    expect(find.text('Servers'), findsOneWidget);
    
    // Tap on Google Drive
    await tester.tap(find.text('Google Drive').first);
    await tester.pump();
    
    // Test passes without exceptions
    expect(tester.takeException(), isNull);
  });
}
