import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:swordfm/utils/image_tools_service.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('swordfm_img_test');
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  File makePng(String name, {required int w, required int h}) {
    final image = img.Image(width: w, height: h);
    // Uniform white background, red square in the middle.
    img.fill(image, color: img.ColorRgb8(255, 255, 255));
    for (int y = h ~/ 3; y < (h * 2) ~/ 3; y++) {
      for (int x = w ~/ 3; x < (w * 2) ~/ 3; x++) {
        image.setPixelRgb(x, y, 200, 0, 0);
      }
    }
    final path = '${tempDir.path}/$name.png';
    File(path).writeAsBytesSync(img.encodePng(image));
    return File(path);
  }

  test('isImage detects supported extensions only', () {
    expect(ImageToolsService.isImage('${tempDir.path}/a.png'), isTrue);
    expect(ImageToolsService.isImage('${tempDir.path}/a.JPG'), isTrue);
    expect(ImageToolsService.isImage('${tempDir.path}/a.webp'), isTrue);
    expect(ImageToolsService.isImage('${tempDir.path}/a.pdf'), isFalse);
    expect(ImageToolsService.isImage('${tempDir.path}/a.docx'), isFalse);
  });

  test('convertImage png→jpg writes a valid jpeg', () async {
    final input = makePng('sample', w: 64, h: 64);
    final out = await ImageToolsService.convertImage(
      input.path,
      targetExt: '.jpg',
    );
    expect(out, isNotNull);
    expect(out, endsWith('.jpg'));
    expect(p.basename(out!), contains('sample'));
    final decoded = img.decodeImage(File(out!).readAsBytesSync());
    expect(decoded, isNotNull);
    expect(decoded!.width, 64);
  });

  test('convertImage png→png creates unique sibling file', () async {
    final input = makePng('sample', w: 32, h: 32);
    final out = await ImageToolsService.convertImage(
      input.path,
      targetExt: '.png',
    );
    expect(out, isNotNull);
    expect(File(out!).existsSync(), isTrue);
    expect(out != input.path, isTrue);
  });

  test('convertImage supports webp/gif/tiff/bmp targets', () async {
    final input = makePng('sample', w: 48, h: 48);
    for (final target in ['.webp', '.gif', '.tiff', '.bmp']) {
      final out = await ImageToolsService.convertImage(
        input.path,
        targetExt: target,
      );
      expect(out, isNotNull, reason: 'conversion to $target failed');
      expect(out, endsWith(target),
          reason: 'wrong output name for $target: $out');
      final decoded = img.decodeImage(File(out!).readAsBytesSync());
      expect(decoded, isNotNull, reason: '$target output not decodable');
      expect(decoded!.width, 48, reason: '$target output wrong width');
    }
  });

  test('convertImage returns null for garbage input', () async {
    final bad = File('${tempDir.path}/garbage.png');
    bad.writeAsBytesSync([1, 2, 3, 4, 5]);
    final out = await ImageToolsService.convertImage(bad.path, targetExt: '.jpg');
    expect(out, isNull);
  });

  test('removeBackground clears uniform border color to transparent PNG',
      () async {
    final input = makePng('subject', w: 60, h: 60);
    final out = await ImageToolsService.removeBackground(input.path);
    expect(out, isNotNull);
    expect(out, endsWith('.png'));

    final decoded = img.decodeImage(File(out!).readAsBytesSync());
    expect(decoded, isNotNull);
    // Corner pixel (background) must now be fully transparent.
    final corner = decoded!.getPixel(0, 0);
    expect(corner.a, 0);
    // Center pixel (red square) must stay opaque.
    final center = decoded.getPixel(30, 30);
    expect(center.a, 255);
    expect(center.r.toInt(), 200);
  });

  test('removeBackground keeps photos without uniform bg mostly intact',
      () async {
    final image = img.Image(width: 50, height: 50);
    for (int y = 0; y < 50; y++) {
      for (int x = 0; x < 50; x++) {
        image.setPixelRgb(x, y, x * 5, y * 5, (x * y) % 255);
      }
    }
    final path = '${tempDir.path}/gradient.png';
    File(path).writeAsBytesSync(img.encodePng(image));

    final out = await ImageToolsService.removeBackground(path, tolerance: 8);
    expect(out, isNotNull);
    final decoded = img.decodeImage(File(out!).readAsBytesSync());
    expect(decoded, isNotNull);
    final center = decoded!.getPixel(25, 25);
    expect(center.a, 255);
  });
}
