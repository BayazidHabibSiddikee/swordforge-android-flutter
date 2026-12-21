import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _kThemePref = 'swordfm_theme_mode';

/// Tries to extract dynamic colors from the system accent, falling back to
/// the One Dark palette when no dynamic palette is available.
///
/// Theme-aware: each color returns the dark (One Dark) or light (Cream)
/// variant depending on the current theme mode, so the whole app recolors
/// when the user switches themes.
class OneDarkColors {
  // Dark mode constants (SwordForge dark navy)
  static const Color _bgDark = Color(0xFF0A121F);
  static const Color _bgDarkDark = Color(0xFF111D31);
  static const Color _dimDark = Color(0xFF0D1726);
  static const Color _borderDark = Color(0xFF1C2B42);
  static const Color _fgDark = Color(0xFFE4EBF4);
  static const Color _fgDimDark = Color(0xFF8494AB); // WCAG AA contrast against #0A121F
  static const Color _cyanDark = Color(0xFF3DC2F5);
  static const Color _greenDark = Color(0xFF7DD88A);
  static const Color _amberDark = Color(0xFFF0B54B);
  static const Color _redDark = Color(0xFFFF7A80);
  static const Color _purpleDark = Color(0xFFC48DF0);
  static const Color _hoverDark = Color(0xFF16233A);
  static const Color _selectDark = Color(0xFF16233A);
  static const Color _selectFgDark = Color(0xFF3DC2F5);

  // Light mode constants (Cream mockup)
  static const Color _bgLight = Color(0xFFFAF5EC);
  static const Color _bgDarkLight = Color(0xFFFFFFFF);
  static const Color _dimLight = Color(0xFFF2EBDD);
  static const Color _borderLight = Color(0xFFEAE1CE);
  static const Color _fgLight = Color(0xFF22303F);
  static const Color _fgDimLight = Color(0xFF8A93A2); // WCAG AA contrast against #FAF5EC
  static const Color _cyanLight = Color(0xFF2E80E6);
  static const Color _greenLight = Color(0xFF2E9147);
  static const Color _amberLight = Color(0xFFC98A16);
  static const Color _redLight = Color(0xFFDF4B4B);
  static const Color _purpleLight = Color(0xFF8A4FD3);
  static const Color _hoverLight = Color(0xFFF2EBDD);
  static const Color _selectLight = Color(0xFFEAF0F8);
  static const Color _selectFgLight = Color(0xFF2E80E6);

  static bool get _isDark => _currentThemeMode == 'dark';

  static Color get bg => _isDark ? _bgDark : _bgLight;
  static Color get bgDark => _isDark ? _bgDarkDark : _bgDarkLight;
  static Color get dim => _isDark ? _dimDark : _dimLight;
  static Color get border => _isDark ? _borderDark : _borderLight;
  static Color get fg => _isDark ? _fgDark : _fgLight;
  static Color get fgDim => _isDark ? _fgDimDark : _fgDimLight;
  static Color get cyan => _isDark ? _cyanDark : _cyanLight;
  static Color get green => _isDark ? _greenDark : _greenLight;
  static Color get amber => _isDark ? _amberDark : _amberLight;
  static Color get red => _isDark ? _redDark : _redLight;
  static Color get purple => _isDark ? _purpleDark : _purpleLight;
  static Color get hover => _isDark ? _hoverDark : _hoverLight;
  static Color get select => _isDark ? _selectDark : _selectLight;
  static Color get selectFg => _isDark ? _selectFgDark : _selectFgLight;
}

/// Cream/light theme colors (SwordForge mockup palette).
class CreamColors {
  static const Color bg = Color(0xFFFAF5EC);
  static const Color bgDark = Color(0xFFFFFFFF);
  static const Color dim = Color(0xFFF2EBDD);
  static const Color border = Color(0xFFEAE1CE);
  static const Color fg = Color(0xFF22303F);
  static const Color fgDim = Color(0xFF8A93A2); // Darkened to pass WCAG AA against bg

  static const Color cyan = Color(0xFF2E80E6);
  static const Color green = Color(0xFF2E9147);
  static const Color amber = Color(0xFFC98A16);
  static const Color red = Color(0xFFDF4B4B);
  static const Color purple = Color(0xFF8A4FD3);

  static const Color hover = Color(0xFFF2EBDD);
  static const Color select = Color(0xFFEAF0F8);
  static const Color selectFg = Color(0xFF2E80E6);
}

/// Current theme mode: 'dark' or 'light'.
String _currentThemeMode = 'dark';

/// Global notifier for theme changes — callers update via [themeNotifier.value++].
final ValueNotifier<int> themeNotifier = ValueNotifier<int>(0);

/// Gets the current theme mode.
String get currentThemeMode => _currentThemeMode;

/// Loads the saved theme mode from preferences.
Future<void> loadThemeMode() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    _currentThemeMode = prefs.getString(_kThemePref) ?? 'dark';
  } catch (_) {
    _currentThemeMode = 'dark';
  }
}

/// Saves the theme mode to preferences.
Future<void> saveThemeMode(String mode) async {
  _currentThemeMode = mode;
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kThemePref, mode);
    // Clear manual override so auto-theme can take over again on next schedule change.
    await prefs.setBool(_kManualOverrideKey, false);
  } catch (_) {}
}

// --- Night Mode Scheduling ---

const _kAutoThemeEnabledKey = 'auto_theme_enabled';
const _kAutoThemeStartKey = 'auto_theme_start';
const _kAutoThemeEndKey = 'auto_theme_end';
// When true, auto-theme is suppressed for the current session so a manual
// toggle isn't immediately overwritten on app resume.
const _kManualOverrideKey = 'auto_theme_manual_override';

/// Loads auto-theme settings and returns (enabled, startHour, startMinute, endHour, endMinute).
Future<(bool, int, int, int, int)> loadAutoThemeSettings() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final enabled = prefs.getBool(_kAutoThemeEnabledKey) ?? false;
    final start = prefs.getString(_kAutoThemeStartKey) ?? '19:00';
    final end = prefs.getString(_kAutoThemeEndKey) ?? '07:00';
    final sp = start.split(':');
    final ep = end.split(':');
    return (
      enabled,
      int.tryParse(sp[0]) ?? 19,
      int.tryParse(sp.length > 1 ? sp[1] : '0') ?? 0,
      int.tryParse(ep[0]) ?? 7,
      int.tryParse(ep.length > 1 ? ep[1] : '0') ?? 0,
    );
  } catch (_) {
    return (false, 19, 0, 7, 0);
  }
}

/// Saves auto-theme settings.
Future<void> saveAutoThemeSettings({
  required bool enabled,
  required int startHour,
  required int startMinute,
  required int endHour,
  required int endMinute,
}) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kAutoThemeEnabledKey, enabled);
    await prefs.setString(
      _kAutoThemeStartKey,
      '${startHour.toString().padLeft(2, '0')}:${startMinute.toString().padLeft(2, '0')}',
    );
    await prefs.setString(
      _kAutoThemeEndKey,
      '${endHour.toString().padLeft(2, '0')}:${endMinute.toString().padLeft(2, '0')}',
    );
    // User explicitly updated or enabled schedule; clear previous manual override
    await prefs.setBool(_kManualOverrideKey, false);
  } catch (_) {}
}

/// Checks if auto-theme is enabled and applies the correct theme.
/// Returns true if theme was changed, false otherwise.
Future<bool> checkAutoTheme() async {
  final (enabled, startH, startM, endH, endM) = await loadAutoThemeSettings();
  if (!enabled) return false;

  // Respect a manual override set when the user toggles theme in Settings.
  try {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_kManualOverrideKey) == true) return false;
  } catch (_) {}

  final now = DateTime.now();
  final currentMinutes = now.hour * 60 + now.minute;
  final startMinutes = startH * 60 + startM;
  final endMinutes = endH * 60 + endM;

  bool shouldBeDark;
  if (startMinutes == endMinutes) {
    // Zero-length dark window: default to light
    shouldBeDark = false;
  } else if (startMinutes < endMinutes) {
    // Same-day dark window (e.g., Dark starts at 01:00, Light starts at 07:00)
    shouldBeDark = currentMinutes >= startMinutes && currentMinutes < endMinutes;
  } else {
    // Overnight range (e.g., Dark starts at 22:00, Light starts at 06:00)
    shouldBeDark = currentMinutes >= startMinutes || currentMinutes < endMinutes;
  }

  final targetMode = shouldBeDark ? 'dark' : 'light';
  if (_currentThemeMode != targetMode) {
    _currentThemeMode = targetMode;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kThemePref, targetMode);
    } catch (_) {}
    themeNotifier.value++;
    return true;
  }
  return false;
}

/// Returns whether the current theme is dark.
bool get isDarkTheme => _currentThemeMode == 'dark';

const _ONE_DARK = ColorScheme.dark(
  surface: Color(0xFF111D31),
  onSurface: Color(0xFFE4EBF4),
  // Slightly elevated band used by the bottom nav bar and app bars.
  surfaceContainerHighest: Color(0xFF0D1726),
  primary: Color(0xFF3DC2F5),
  onPrimary: Color(0xFF06202E),
  secondary: Color(0xFF7DD88A),
  onSecondary: Color(0xFF06202E),
  error: Color(0xFFFF7A80),
  onError: Color(0xFF06202E),
  outlineVariant: Color(0xFF1C2B42),
);

const _CREAM = ColorScheme.light(
  surface: Color(0xFFFFFFFF),
  onSurface: Color(0xFF22303F),
  // Elevated band for the bottom nav bar / app bars on the cream page.
  surfaceContainerHighest: Color(0xFFFDFBF6),
  primary: Color(0xFF2E80E6),
  onPrimary: Color(0xFFFFFFFF),
  secondary: Color(0xFF2E9147),
  onSecondary: Color(0xFFFFFFFF),
  error: Color(0xFFDF4B4B),
  onError: Color(0xFFFFFFFF),
  outlineVariant: Color(0xFFEAE1CE),
);

ThemeData buildOneDarkTheme({bool useDynamicColor = false}) {
  ColorScheme base = _ONE_DARK;
  return ThemeData(
    brightness: Brightness.dark,
    scaffoldBackgroundColor: const Color(0xFF0A121F),
    colorScheme: base,
    splashFactory: InkRipple.splashFactory,
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: const Color(0xFF0D1726),
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      height: 64,
      indicatorColor: Colors.transparent,
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected)
              ? const Color(0xFF3DC2F5)
              : const Color(0xFF8494AB),
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontSize: 12,
          fontWeight:
              states.contains(WidgetState.selected) ? FontWeight.w700 : FontWeight.w500,
          color: states.contains(WidgetState.selected)
              ? const Color(0xFF3DC2F5)
              : const Color(0xFF8494AB),
        ),
      ),
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: Color(0xFF0A121F),
      foregroundColor: Color(0xFFE4EBF4),
      elevation: 0,
    ),
    dividerTheme: DividerThemeData(
      color: const Color(0xFF1C2B42).withValues(alpha: 0.6),
      thickness: 1,
      space: 1,
    ),
    listTileTheme: ListTileThemeData(
      textColor: base.onSurface,
      iconColor: base.onSurface,
      selectedTileColor: base.primary.withValues(alpha: 0.12),
      selectedColor: base.primary,
    ),
    textTheme: TextTheme(
      bodyLarge: TextStyle(color: base.onSurface, fontSize: 15),
      bodyMedium: TextStyle(color: base.onSurface, fontSize: 13),
      titleMedium: TextStyle(
        color: base.primary,
        fontSize: 16,
        fontWeight: FontWeight.w600,
      ),
      titleSmall: TextStyle(
        color: base.onSurface.withValues(alpha: 0.6),
        fontSize: 12,
      ),
    ),
    cardColor: base.surface,
    dialogTheme: DialogThemeData(
      backgroundColor: const Color(0xFF11203A),
      titleTextStyle: const TextStyle(
        color: Color(0xFFE4EBF4),
        fontSize: 17,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
}

ThemeData buildCreamTheme() {
  const base = _CREAM;
  return ThemeData(
    brightness: Brightness.light,
    scaffoldBackgroundColor: CreamColors.bg,
    colorScheme: base,
    splashFactory: InkRipple.splashFactory,
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: const Color(0xFFFDFBF6),
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      height: 64,
      indicatorColor: Colors.transparent,
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected)
              ? const Color(0xFF2E80E6)
              : const Color(0xFF98A2AF),
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontSize: 12,
          fontWeight:
              states.contains(WidgetState.selected) ? FontWeight.w700 : FontWeight.w500,
          color: states.contains(WidgetState.selected)
              ? const Color(0xFF2E80E6)
              : const Color(0xFF98A2AF),
        ),
      ),
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: CreamColors.bg,
      foregroundColor: CreamColors.fg,
      elevation: 0,
    ),
    dividerTheme: const DividerThemeData(
      color: CreamColors.border,
      thickness: 1,
      space: 1,
    ),
    listTileTheme: const ListTileThemeData(
      textColor: CreamColors.fg,
      iconColor: CreamColors.fg,
      selectedTileColor: CreamColors.select,
      selectedColor: CreamColors.cyan,
    ),
    textTheme: const TextTheme(
      bodyLarge: TextStyle(color: CreamColors.fg, fontSize: 15),
      bodyMedium: TextStyle(color: CreamColors.fg, fontSize: 13),
      titleMedium: TextStyle(
        color: CreamColors.cyan,
        fontSize: 16,
        fontWeight: FontWeight.w600,
      ),
      titleSmall: TextStyle(color: CreamColors.fgDim, fontSize: 12),
    ),
    cardColor: CreamColors.bgDark,
    dialogTheme: const DialogThemeData(
      backgroundColor: Color(0xFFFDFBF6),
      titleTextStyle: TextStyle(
        color: Color(0xFF22303F),
        fontSize: 17,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
}
