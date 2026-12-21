import re

with open("lib/screens/tools_screen.dart", "r") as f:
    content = f.read()

content = re.sub(
    r"Future<void> _loadOcrSettings\(\) async \{.*?\n.*?OcrService\.loadPrefs\(\)\.then\(\(p\) => p\[1\]\);\n\s+if \(mounted\) \{\n\s+setState\(\(\) \{\n\s+_ocrLanguage = lang;\n\s+_ocrPsm = psm;\n\s+\}\);\n\s+\}\n\s+\}",
    """Future<void> _loadOcrSettings() async {
    final prefs = await OcrService.loadPrefs();
    if (mounted) {
      setState(() {
        _ocrLanguage = prefs[0];
        _ocrPsm = prefs[1];
      });
    }
  }""",
    content,
    flags=re.DOTALL
)

content = re.sub(r"await OcrService\.setLanguage\(chosen\);", r"await OcrService.savePrefs(language: chosen);", content)
content = re.sub(r"await OcrService\.setPsm\(chosen\);", r"await OcrService.savePrefs(psm: chosen);", content)

content = content.replace("withOpacity(0.5)", "withValues(alpha: 0.5)")
content = content.replace("withOpacity(0.15)", "withValues(alpha: 0.15)")
content = content.replace("withOpacity(0.1)", "withValues(alpha: 0.1)")

with open("lib/screens/tools_screen.dart", "w") as f:
    f.write(content)
