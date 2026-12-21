import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:swordfm/services/document_parser_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('DocumentParserService cache invalidation test', () async {
    // We create a temporary text file
    final tempDir = Directory.systemTemp.createTempSync('parser_test');
    final file = File('${tempDir.path}/test_doc.txt');
    
    // 1. Initial Parse
    await file.writeAsString('Hello Version 1');
    final model1 = await DocumentParserService.instance.parseDocument(file);
    expect(model1, isNotNull);
    expect(model1!.content.blocks.first.text, 'Hello Version 1');
    
    // 2. Unchanged File Parse (should return cached)
    final model2 = await DocumentParserService.instance.parseDocument(file);
    expect(model2, isNotNull);
    expect(model2!.content.blocks.first.text, 'Hello Version 1');
    expect(identical(model1, model2), true, reason: 'Should return the exact same instance from cache');
    
    // 3. Changed File Parse (invalidate cache)
    // Wait a bit to ensure modified timestamp changes
    await Future.delayed(const Duration(milliseconds: 100));
    await file.writeAsString('Hello Version 2');
    
    final model3 = await DocumentParserService.instance.parseDocument(file);
    expect(model3, isNotNull);
    expect(model3!.content.blocks.first.text, 'Hello Version 2');
    expect(identical(model1, model3), false, reason: 'Should parse again and return new instance');
    
    tempDir.deleteSync(recursive: true);
  });
}
