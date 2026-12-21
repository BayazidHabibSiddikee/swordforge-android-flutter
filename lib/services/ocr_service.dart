import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tesseract_ocr/flutter_tesseract_ocr.dart';
import 'package:path/path.dart' as p;
import 'package:pdfx/pdfx.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Thrown for OCR problems the UI should show to the user (missing language
/// data, unreadable config, engine failure).
class OcrException implements Exception {
  final String message;
  const OcrException(this.message);
  @override
  String toString() => message;
}

/// Text recognition (OCR) built on Tesseract 4 (flutter_tesseract_ocr).
///
/// HOW LANGUAGES WORK (verified against the plugin source):
///  * The plugin only copies the models listed in `assets/tessdata_config.json`
///    (a JSON file, not XML) from `assets/tessdata/` into
///    `<app documents>/tessdata`. A language that is not listed there and not
///    present as a file in `assets/tessdata/` does not exist at runtime.
///  * Tesseract takes several languages joined with `+` (e.g. `ben+eng`).
///    Recognising Bangla with only `eng` produces garbage, and Bangla-only
///    garbles Latin text, so mixed documents need `ben+eng`.
///
/// The selected languages and page-segmentation mode are persisted with
/// [SharedPreferences] (key `ocr_language` stores e.g. `ben+eng`, which stays
/// compatible with the old single-code value) and are restored by
/// [ensureReady] on every app start.
class OcrService {
  static const _kLanguageKey = 'ocr_language';
  static const _kPsmKey = 'ocr_psm';
  static const _kModelsVersionKey = 'ocr_models_version';

  /// Bump this whenever you replace a `.traineddata` file in the app bundle
  /// (same file name, new contents) so installed copies get overwritten.
  static const _modelsVersion = 2;

  static const _configAsset = 'assets/tessdata_config.json';
  static const _dataAssetDir = 'assets/tessdata';

  /// When true, English is always added to the selected languages (if its
  /// model is installed) so documents mixing English with another language
  /// are read correctly. Set to false for strictly single-language scans.
  static bool addEnglishFallback = true;

  static List<String> _languages = ['eng'];
  static String _psm = '3';
  static Future<void>? _init;

  /// Page segmentation modes exposed in the UI, mapped to their Tesseract
  /// `tessedit_pageseg_mode` value.
  static const Map<String, String> psmModes = {
    'Auto (default)': '3',
    'Single column of text': '4',
    'Single block of text': '6',
    'Single line': '7',
    'Single word': '8',
    'Sparse text': '11',
  };

  /// Human-readable labels. Keys match the `.traineddata` basename.
  static const Map<String, String> languageLabels = {
    'ara': 'العربية (Arabic)',
    'chi_sim': '简体中文 (Simplified Chinese)',
    'chi_tra': '繁體中文 (Traditional Chinese)',
    'deu': 'Deutsch (German)',
    'eng': 'English',
    'fra': 'Français (French)',
    'hin': 'हिन्दी (Hindi)',
    'jpn': '日本語 (Japanese)',
    'kor': '한국어 (Korean)',
    'por': 'Português (Portuguese)',
    'rus': 'Русский (Russian)',
    'spa': 'Español (Spanish)',
    'vie': 'Tiếng Việt (Vietnamese)',
    'ben': 'বাংলা (Bengali)',
  };

  /// Directory holding the extracted `.traineddata` files. Populated by
  /// [ensureReady].
  static String tessDataPath = '';

  // ------------------------------------------------------------------ state

  /// Languages currently selected (validated against installed models).
  static List<String> get selectedLanguages => List.unmodifiable(_languages);

  /// The `+`-joined string actually handed to Tesseract.
  static String get effectiveLanguage {
    final langs = [..._languages];
    if (addEnglishFallback && !langs.contains('eng') && _isInstalled('eng')) {
      langs.add('eng');
    }
    return langs.join('+');
  }

  static bool _isInstalled(String code) =>
      tessDataPath.isNotEmpty &&
      File(p.join(tessDataPath, '$code.traineddata')).existsSync();

  /// Language codes whose model file really exists on the device.
  static List<String> get availableLanguages =>
      availableLanguagesWithLabels.map((e) => e.key).toList();

  /// (code, label) pairs of installed languages, for UI dropdowns. Call
  /// [ensureReady] first (otherwise this list is empty).
  static List<MapEntry<String, String>> get availableLanguagesWithLabels {
    final langs = <String>{};
    if (tessDataPath.isNotEmpty) {
      final dir = Directory(tessDataPath);
      if (dir.existsSync()) {
        for (final f in dir.listSync()) {
          if (f is File && f.path.endsWith('.traineddata')) {
            langs.add(p.basenameWithoutExtension(f.path));
          }
        }
      }
    }
    return langs
        .map((code) => MapEntry(code, languageLabels[code] ?? code))
        .toList()
      ..sort((a, b) => a.value.compareTo(b.value));
  }

  static List<String> _parse(String? s) {
    if (s == null) return ['eng'];
    final out = <String>[];
    for (final part in s.split('+')) {
      final c = part.trim();
      if (c.isNotEmpty && !out.contains(c)) out.add(c);
    }
    return out.isEmpty ? ['eng'] : out;
  }

  // ------------------------------------------------------------ persistence

  /// Returns the persisted [language, psm] pair (`language` may be `ben+eng`).
  static Future<List<String>> loadPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    return [
      prefs.getString(_kLanguageKey) ?? 'eng',
      prefs.getString(_kPsmKey) ?? '3',
    ];
  }

  /// Persists the selection. Pass either [language] (`'ben'` or `'ben+eng'`)
  /// or [languages] (`['ben', 'eng']`). Throws [OcrException] if none of the
  /// requested models are installed.
  static Future<void> savePrefs({
    String? language,
    List<String>? languages,
    String? psm,
  }) async {
    await ensureReady();
    final prefs = await SharedPreferences.getInstance();
    final requested = languages ?? (language != null ? _parse(language) : null);
    if (requested != null) {
      final valid = requested.where(_isInstalled).toList();
      if (valid.isEmpty) {
        throw OcrException(
          'Language data not installed: ${requested.join('+')}. '
          'Add the .traineddata file to assets/tessdata and '
          'assets/tessdata_config.json.',
        );
      }
      _languages = valid;
      await prefs.setString(_kLanguageKey, valid.join('+'));
    }
    if (psm != null) {
      _psm = psm;
      await prefs.setString(_kPsmKey, psm);
    }
  }

  // ------------------------------------------------------------ initialise

  /// Restores persisted settings and copies bundled trained data to app
  /// storage. Safe to call many times; call it at app start and before
  /// building the language picker.
  static Future<void> ensureReady() async {
    final future = _init ??= _initialize();
    try {
      await future;
    } catch (_) {
      _init = null; // allow a retry after a failure
      rethrow;
    }
  }

  static Future<void> _initialize() async {
    final prefs = await SharedPreferences.getInstance();

    // Same folder the plugin itself uses: <documents>/tessdata
    final dir = Directory(await FlutterTesseractOcr.getTessdataPath());
    if (!dir.existsSync()) dir.createSync(recursive: true);

    final force = prefs.getInt(_kModelsVersionKey) != _modelsVersion;
    await _provision(dir, overwrite: force);
    await prefs.setInt(_kModelsVersionKey, _modelsVersion);
    tessDataPath = dir.path;

    _psm = prefs.getString(_kPsmKey) ?? '3';
    final saved = _parse(prefs.getString(_kLanguageKey));
    var valid = saved.where(_isInstalled).toList();
    if (valid.isEmpty) {
      // Saved language no longer installed: fall back, but keep the stored
      // preference untouched.
      valid = _isInstalled('eng')
          ? ['eng']
          : availableLanguages.take(1).toList();
    }
    _languages = valid.isEmpty ? ['eng'] : valid;
    debugPrint(
      'OcrService: ready, installed=$availableLanguages, '
      'selected=${_languages.join('+')}',
    );
  }

  /// Copies every model listed in assets/tessdata_config.json.
  static Future<void> _provision(
    Directory dir, {
    required bool overwrite,
  }) async {
    final List<String> names;
    try {
      final json = jsonDecode(await rootBundle.loadString(_configAsset));
      names = [for (final f in (json['files'] as List)) f.toString()];
    } catch (e) {
      throw OcrException(
        'Cannot read $_configAsset — declare it (and assets/tessdata/) in '
        'pubspec.yaml. Details: $e',
      );
    }
    for (final name in names) {
      final target = File(p.join(dir.path, name));
      if (target.existsSync() && !overwrite) continue;
      try {
        final data = await rootBundle.load('$_dataAssetDir/$name');
        await target.writeAsBytes(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          flush: true,
        );
      } catch (e) {
        // Listed in the config but not bundled: that language stays unavailable.
        debugPrint('OcrService: asset $_dataAssetDir/$name missing: $e');
      }
    }
  }

  // ------------------------------------------------------------------- OCR

  /// Runs OCR on [imagePath], returning the recognised text.
  ///
  /// Uses the persisted language selection (plus English when
  /// [addEnglishFallback] is on) and page-segmentation mode.
  static Future<String> extractText(String imagePath) async {
    await ensureReady();

    if (!await File(imagePath).exists()) {
      throw OcrException('Image file not found: $imagePath');
    }
    final lang = effectiveLanguage;
    final missing = lang.split('+').where((c) => !_isInstalled(c)).toList();
    if (missing.isNotEmpty) {
      throw OcrException(
        'OCR language data missing: ${missing.join(', ')}. '
        'Bundle the .traineddata file(s) in assets/tessdata and list them in '
        'assets/tessdata_config.json.',
      );
    }

    try {
      final result = await FlutterTesseractOcr.extractText(
        imagePath,
        language: lang,
        args: {'preserve_interword_spaces': '1', if (_psm != '3') 'psm': _psm},
      );
      return result;
    } catch (e) {
      debugPrint('OcrService.extractText failed ($lang): $e');
      rethrow;
    }
  }

  /// OCR for any document the user picks. Images go straight to the engine;
  /// multi-page PDFs are rasterised page-by-page with pdfx first.
  static Future<String> extractFromDocument(
    String path, {
    void Function(int page, int total)? onProgress,
  }) async {
    if (path.toLowerCase().endsWith('.pdf')) {
      return _extractFromPdf(path, onProgress);
    }
    return extractText(path);
  }

  static Future<String> _extractFromPdf(
    String path,
    void Function(int page, int total)? onProgress,
  ) async {
    final doc = await PdfDocument.openFile(path);
    final tmp = await Directory.systemTemp.createTemp('swordfm_ocr_pdf_');
    try {
      final buffer = StringBuffer();
      for (var i = 1; i <= doc.pagesCount; i++) {
        onProgress?.call(i, doc.pagesCount);
        final page = await doc.getPage(i);
        final png = await page.render(
          width: page.width * 3, // 3× scale for better OCR accuracy
          height: page.height * 3,
          format: PdfPageImageFormat.png,
          backgroundColor: '#FFFFFF',
        );
        await page.close();
        if (png == null || png.bytes.isEmpty) continue;
        final img = File('${tmp.path}/page$i.png');
        await img.writeAsBytes(png.bytes);
        final text = await extractText(img.path);
        if (buffer.isNotEmpty && text.trim().isNotEmpty) buffer.write('\n\n');
        buffer.write(text.trim());
        await img.delete();
      }
      return buffer.toString().trim();
    } finally {
      await doc.close();
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    }
  }
}
