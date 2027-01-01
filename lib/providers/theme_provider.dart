import 'dart:async';

import 'package:flutter/material.dart';
import 'package:palette_generator/palette_generator.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../design/glass/chrome_glass.dart';
import '../m3/theme/m3_theme.dart';
import '../m3/tokens/m3_color.dart';
import '../services/app_platform.dart';
import '../theme/app_font.dart';

/// Theme modes available in the app
enum AppThemeMode {
  glassmorphism,
  materialYou,
}

/// Light or dark in the Material You theme. `black` is dark on a black canvas.
enum M3Appearance { system, light, dark, black }

/// Where the Material You theme takes its colour.
enum M3ColorSource { wallpaper, albumArt, accent }

/// Provider for managing theme state and switching between themes
class ThemeProvider extends ChangeNotifier {
  static const String _themePreferenceKey = 'app_theme_mode';
  static const String _dynamicColorPreferenceKey = 'dynamic_color_enabled';
  static const String _amoledPreferenceKey = 'amoled_black_enabled';
  static const String _fontFamilyKey = 'font_family';
  static const String _fontWeightDeltaKey = 'font_weight_delta';
  static const String _glassRenderingKey = 'glass_rendering';
  static const String _m3AppearanceKey = 'm3_appearance';
  static const String _m3ColorSourceKey = 'm3_color_source';

  AppThemeMode _currentTheme = AppThemeMode.glassmorphism; // Default to glassmorphism
  bool _isDynamicColorEnabled = true;
  bool _isAmoled = false;
  bool _isInitialized = false;
  GlassRendering _glassRendering = GlassRendering.auto;
  M3Appearance? _m3Appearance;
  M3ColorSource _m3ColorSource = M3ColorSource.wallpaper;
  M3SystemPalette? _systemPalette;
  AppLifecycleListener? _lifecycle;
  bool _disposed = false;

  AppThemeMode get currentTheme => _currentTheme;
  bool get isDynamicColorEnabled => _isDynamicColorEnabled;

  /// Pure-black (AMOLED) backgrounds. Off by default: the backdrop follows the
  /// album art until the listener asks for black. See `AmoledTheme`.
  bool get isAmoled => _isAmoled;
  bool get isInitialized => _isInitialized;

  /// How the bottom chrome (tab bar, pills, mini player) is drawn. Auto picks
  /// frosted glass on pure black and refraction elsewhere; see [ChromeGlassSpec].
  GlassRendering get glassRendering => _glassRendering;

  /// The chosen mode. Until one is chosen, Pure black carries over.
  M3Appearance get m3Appearance =>
      _m3Appearance ?? (_isAmoled ? M3Appearance.black : M3Appearance.system);
  bool get m3Black => m3Appearance == M3Appearance.black;

  /// The chosen colour source, and the one in force: with "Dynamic colours"
  /// off it is the accent.
  M3ColorSource get m3ColorSource => _m3ColorSource;
  M3ColorSource get m3EffectiveSource =>
      _isDynamicColorEnabled ? _m3ColorSource : M3ColorSource.accent;

  /// The phone's wallpaper colours; null below Android 12 or not read yet.
  M3SystemPalette? get systemPalette => _systemPalette;

  Brightness m3Brightness(Brightness platform) => switch (m3Appearance) {
        M3Appearance.light when kM3LightReady => Brightness.light,
        M3Appearance.system when kM3LightReady => platform,
        _ => Brightness.dark,
      };

  /// The Material You scheme. [palette] is the playing cover's, used when the
  /// source is the album art; with no cover the wallpaper stands in.
  ColorScheme m3Scheme({
    required Brightness platform,
    required Color accent,
    PaletteGenerator? palette,
  }) {
    final brightness = m3Brightness(platform);
    ColorScheme around(Color seed) => schemeFromSeed(seed, brightness,
        variant: DynamicSchemeVariant.tonalSpot);
    final source = m3EffectiveSource;
    if (source == M3ColorSource.accent) return around(accent);
    if (source == M3ColorSource.albumArt && palette != null) {
      final cover = seedFromPalette(palette.paletteColors);
      return schemeFromSeed(cover.seed, brightness,
          monochrome: cover.monochrome);
    }
    return _systemPalette?.scheme(brightness) ?? around(M3Color.fallbackSeed);
  }

  /// The app typeface and weight step (see [AppFont]).
  String get fontFamily => AppFont.family;
  int get fontWeightDelta => AppFont.weightDelta;

  /// Check if current theme is glassmorphism
  bool get isGlassmorphism => _currentTheme == AppThemeMode.glassmorphism;

  /// Check if current theme is Material You
  bool get isMaterialYou => _currentTheme == AppThemeMode.materialYou;

  /// Reads the stored look again (a restore).
  Future<void> reload() {
    _currentTheme = AppThemeMode.glassmorphism;
    _isDynamicColorEnabled = true;
    _isAmoled = false;
    _glassRendering = GlassRendering.auto;
    _m3Appearance = null;
    _m3ColorSource = M3ColorSource.wallpaper;
    _isInitialized = false;
    return initialize();
  }

  /// Initialize theme from saved preferences
  Future<void> initialize() async {
    if (_isInitialized) return;

    try {
      final prefs = await SharedPreferences.getInstance();
      
      // Load theme preference
      final themeIndex = prefs.getInt(_themePreferenceKey);
      if (themeIndex != null && themeIndex < AppThemeMode.values.length) {
        _currentTheme = AppThemeMode.values[themeIndex];
      }

      // Load dynamic color preference
      _isDynamicColorEnabled = prefs.getBool(_dynamicColorPreferenceKey) ?? true;

      // Load pure-black preference
      _isAmoled = prefs.getBool(_amoledPreferenceKey) ?? false;

      _glassRendering =
          GlassRendering.parse(prefs.getString(_glassRenderingKey));

      _m3Appearance =
          M3Appearance.values.asNameMap()[prefs.getString(_m3AppearanceKey)];
      _m3ColorSource = M3ColorSource.values
              .asNameMap()[prefs.getString(_m3ColorSourceKey)] ??
          M3ColorSource.wallpaper;

      // Font: a family that is no longer offered falls back to the default.
      AppFont.apply(
        family: prefs.getString(_fontFamilyKey) ?? AppFont.defaultFamily,
        weightDelta: prefs.getInt(_fontWeightDeltaKey) ?? 0,
      );

      // Before the first frame, so Material You does not start in a stand-in
      // colour. The wallpaper can change while the app is away.
      if (isMaterialYou) await refreshSystemPalette();
      _lifecycle ??= AppLifecycleListener(onResume: () {
        if (isMaterialYou) unawaited(refreshSystemPalette());
      });

      _isInitialized = true;
      notifyListeners();
    } catch (e) {
      debugPrint('Error initializing theme: $e');
      _isInitialized = true;
    }
  }

  /// Switch to a specific theme
  Future<void> switchTheme(AppThemeMode theme) async {
    if (_currentTheme == theme) return;

    _currentTheme = theme;
    notifyListeners();

    // Persist theme preference
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_themePreferenceKey, theme.index);
    } catch (e) {
      debugPrint('Error saving theme preference: $e');
    }
    if (theme == AppThemeMode.materialYou) await refreshSystemPalette();
  }

  /// Reads the wallpaper colours again; tells listeners only if they changed.
  Future<void> refreshSystemPalette() async {
    final next = M3SystemPalette.fromMap(await AppPlatform.systemPalette());
    if (_disposed || next == _systemPalette) return;
    _systemPalette = next;
    notifyListeners();
  }

  Future<void> setM3Appearance(M3Appearance value) async {
    if (_m3Appearance == value) return;
    _m3Appearance = value;
    notifyListeners();
    await _saveName(_m3AppearanceKey, value.name);
  }

  Future<void> setM3ColorSource(M3ColorSource value) async {
    if (_m3ColorSource == value) return;
    _m3ColorSource = value;
    notifyListeners();
    await _saveName(_m3ColorSourceKey, value.name);
  }

  Future<void> _saveName(String key, String name) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, name);
    } catch (e) {
      debugPrint('Error saving $key: $e');
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _lifecycle?.dispose();
    super.dispose();
  }

  /// Toggle between glassmorphism and Material You
  Future<void> toggleTheme() async {
    final newTheme = _currentTheme == AppThemeMode.glassmorphism
        ? AppThemeMode.materialYou
        : AppThemeMode.glassmorphism;
    await switchTheme(newTheme);
  }

  /// Enable or disable dynamic color
  Future<void> setDynamicColorEnabled(bool enabled) async {
    if (_isDynamicColorEnabled == enabled) return;

    _isDynamicColorEnabled = enabled;
    notifyListeners();

    // Persist dynamic color preference
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_dynamicColorPreferenceKey, enabled);
    } catch (e) {
      debugPrint('Error saving dynamic color preference: $e');
    }
  }

  /// Turn pure-black (AMOLED) backgrounds on or off.
  ///
  /// The change is applied and announced first, then written: the switch the
  /// listener just flipped must not wait on a disk write to move. A failed write
  /// costs only next launch's starting value, never this session's.
  Future<void> setAmoled(bool enabled) async {
    if (_isAmoled == enabled) return;

    _isAmoled = enabled;
    notifyListeners();

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_amoledPreferenceKey, enabled);
    } catch (e) {
      debugPrint('Error saving pure black preference: $e');
    }
  }

  /// Chooses how the bottom chrome is drawn. Applied first, written after, like
  /// [setAmoled].
  Future<void> setGlassRendering(GlassRendering value) async {
    if (_glassRendering == value) return;
    _glassRendering = value;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_glassRenderingKey, value.name);
    } catch (e) {
      debugPrint('Error saving glass rendering preference: ');
    }
  }

  /// Switches the app typeface. The face is fetched first (once; the device
  /// keeps it), so nothing redraws in a fallback; returns false and changes
  /// nothing when it cannot be had.
  Future<bool> setFontFamily(String family, {Future<bool> Function(String family)? preload}) async {
    if (family == AppFont.family) return true;
    if (!AppFont.isKnown(family)) return false;
    final ok = await (preload ?? AppFont.preload)(family);
    if (!ok) return false;
    AppFont.apply(family: family);
    _afterFontChange();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_fontFamilyKey, family);
    } catch (e) {
      debugPrint('Error saving font preference: $e');
    }
    return true;
  }

  /// Lighter (-1), default (0) or bolder (+1) text.
  Future<void> setFontWeightDelta(int delta) async {
    final d = delta.clamp(AppFont.minWeightDelta, AppFont.maxWeightDelta);
    if (d == AppFont.weightDelta) return;
    AppFont.apply(weightDelta: d);
    _afterFontChange();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_fontWeightDeltaKey, d);
    } catch (e) {
      debugPrint('Error saving text weight preference: $e');
    }
  }

  void _afterFontChange() {
    notifyListeners();
    // Styles built in build methods (AppFont.style) are re-read on rebuild;
    // rebuild every element in place so no screen keeps the old face.
    WidgetsBinding.instance.addPostFrameCallback((_) => AppFont.rebuildAll());
    WidgetsBinding.instance.scheduleFrame();
  }

  /// Get theme name for display
  String getThemeName() {
    switch (_currentTheme) {
      case AppThemeMode.glassmorphism:
        return 'Glassmorphism';
      case AppThemeMode.materialYou:
        return 'Material You';
    }
  }

  /// Get theme description for display
  String getThemeDescription() {
    switch (_currentTheme) {
      case AppThemeMode.glassmorphism:
        return 'Premium glass effects (High GPU Usage)';
      case AppThemeMode.materialYou:
        return 'Clean Material Design (Battery Efficient)';
    }
  }
}


