import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swordfm/widgets/file_browser/file_browser_app_bar.dart';
import 'package:swordfm/widgets/file_browser/file_browser_controller.dart';
import 'package:swordfm/widgets/file_browser/file_browser_types.dart';
import 'package:swordfm/widgets/file_browser/file_operations_service.dart';

void main() {
  Widget buildTestWidget({
    required FileBrowserController controller,
    required FileOperationsService operations,
    required double width,
    double height = 640.0,
  }) {
    return MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: width,
            height: height,
            child: Column(
              children: [
                ListenableBuilder(
                  listenable: controller,
                  builder: (context, _) => FileBrowserAppBar(
                    controller: controller,
                    operations: operations,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  group('FileBrowserAppBar Layout & Overflow Verification (Requirement R1)', () {
    const screenWidths = [320.0, 360.0, 400.0];

    for (final width in screenWidths) {
      testWidgets('Normal mode fits width ${width}px without RenderFlex overflow',
          (tester) async {
        tester.view.physicalSize = Size(width, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final controller = FileBrowserController();
        final operations = FileOperationsService(
          controller: controller,
          onItemSelected: (_) {},
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          buildTestWidget(
            controller: controller,
            operations: operations,
            width: width,
          ),
        );
        await tester.pumpAndSettle();

        // Verify normal mode icons are displayed
        expect(find.byIcon(Icons.arrow_back), findsOneWidget);
        expect(find.byIcon(Icons.arrow_upward), findsOneWidget);
        expect(find.byIcon(Icons.create_new_folder), findsOneWidget);
        expect(find.byIcon(Icons.checklist), findsOneWidget);
        expect(find.byIcon(Icons.more_vert), findsOneWidget);

        // Verify zero layout overflow exceptions
        expect(tester.takeException(), isNull);
      });

      testWidgets(
          'Selection mode (9 action icons) fits width ${width}px without RenderFlex overflow',
          (tester) async {
        tester.view.physicalSize = Size(width, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final controller = FileBrowserController();
        final operations = FileOperationsService(
          controller: controller,
          onItemSelected: (_) {},
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          buildTestWidget(
            controller: controller,
            operations: operations,
            width: width,
          ),
        );
        await tester.pumpAndSettle();

        // Switch to selection mode
        controller.enterSelectMode();
        await tester.pumpAndSettle();

        // Cancel icon in left group
        expect(find.byIcon(Icons.close), findsOneWidget);

        // SingleChildScrollView must wrap the action icons
        final scrollViewFinder = find.byType(SingleChildScrollView);
        expect(scrollViewFinder, findsOneWidget);
        final SingleChildScrollView scrollView =
            tester.widget<SingleChildScrollView>(scrollViewFinder);
        expect(scrollView.scrollDirection, Axis.horizontal);

        // Verify all 9 action icons exist in the widget tree
        expect(find.byIcon(Icons.check), findsOneWidget);
        expect(find.byIcon(Icons.select_all), findsOneWidget);
        expect(find.byIcon(Icons.delete_outline), findsOneWidget);
        expect(find.byIcon(Icons.copy), findsOneWidget);
        expect(find.byIcon(Icons.content_cut), findsOneWidget);
        expect(find.byIcon(Icons.edit_note), findsOneWidget);
        expect(find.byIcon(Icons.archive), findsOneWidget);
        expect(find.byIcon(Icons.transform), findsOneWidget);
        expect(find.byIcon(Icons.share), findsOneWidget);

        // Crucial requirement: No RenderFlex overflow
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('Interactive mode toggle (normal <-> selection mode) on 320px screen',
        (tester) async {
      tester.view.physicalSize = const Size(320.0, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final controller = FileBrowserController();
      final operations = FileOperationsService(
        controller: controller,
        onItemSelected: (_) {},
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        buildTestWidget(
          controller: controller,
          operations: operations,
          width: 320.0,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.checklist), findsOneWidget);

      // Enter selection mode
      controller.enterSelectMode();
      await tester.pumpAndSettle();

      expect(controller.selectionMode, SelectionMode.multi);
      expect(find.byIcon(Icons.check), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Exit selection mode via Done button (ensureVisible because reverse: true aligns to right)
      await tester.ensureVisible(find.byIcon(Icons.check));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.check));
      await tester.pumpAndSettle();

      expect(controller.selectionMode, SelectionMode.none);
      expect(find.byIcon(Icons.checklist), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
