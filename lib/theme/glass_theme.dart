import 'package:flutter/material.dart';

import '../core/navigation/glass_page_transition.dart';
import '../design/glass/chrome_glass.dart';
import '../design/tokens/system_ui.dart';
import '../widgets/ambient_backdrop.dart';
import 'amoled_theme.dart';

/// Shared preset colors (re-exported for theme consumers).
export 'package:music_streaming_app/providers/accent_controller.dart'
    show AccentColors;

/// Builds the Glass-family ThemeData: pure-black AMOLED canvas, one warm
/// accent, near-white text. The accent drives `primary`, selection, and
/// every glass tint via [GlassTheme.accentOf].
///
/// Pure function — no state, fully testable.
class GlassTheme {
  GlassTheme._();

  /// The framework's per-platform transitions with Android's replaced by the
  /// glass slide. Every other platform keeps exactly what it had.
  static final PageTransitionsTheme _glassPageTransitions = PageTransitionsTheme(
    builders: <TargetPlatform, PageTransitionsBuilder>{
      ...const PageTransitionsTheme().builders,
      TargetPlatform.android: const GlassPageTransitionsBuilder(
        backdropBuilder: _ambientBackdrop,
      ),
    },
  );

  static Widget _ambientBackdrop(BuildContext context) => const AmbientBackdrop();

  /// Contrast-aware foreground for a given accent: black on light accents
  /// (peach/amber/ice/mint), white on dark ones.
  static Color onAccent(Color accent) =>
      accent.computeLuminance() > 0.5 ? Colors.black : Colors.white;

  /// Standard glass tint derived from the accent (subtle — glass must stay
  /// glass, not become a colored panel).
  static Color glassTint(Color accent) =>
      Colors.white.withValues(alpha: 0.06);

  /// Accent-tinted glass border for focus/active states.
  static Color accentBorder(Color accent) =>
      accent.withValues(alpha: 0.35);

  /// [glassPageTransitions] is false for the Material You variant, which keeps
  /// the framework's own page transition (its files are frozen): both variants
  /// share this ThemeData, so the caller says which one is active.
  ///
  /// [amoled] turns on pure-black mode (see [AmoledTheme]): raised surfaces step
  /// to `#0A0A0A` with a hairline instead of the greys below, and the flag rides
  /// in the theme so widgets can read it without a provider.
  static ThemeData build(
    Color accent, {
    TextTheme? textTheme,
    bool amoled = false,
    GlassRendering glassRendering = GlassRendering.auto,
    bool glassPageTransitions = true,
  }) {
    final onAccentColor = onAccent(accent);
    // The surfaces a theme names itself. In pure-black mode they are one step
    // off the canvas and outlined; without elevation tint a bare black panel on
    // a black page has no edge at all.
    final panel = amoled ? AmoledTheme.surface : const Color(0xFF161616);
    final panelEdge = amoled
        ? const BorderSide(color: AmoledTheme.hairline)
        : BorderSide.none;
    final scheme = ColorScheme(
      brightness: Brightness.dark,
      primary: accent,
      onPrimary: onAccentColor,
      secondary: accent,
      onSecondary: onAccentColor,
      error: const Color(0xFFCF6679),
      onError: Colors.black,
      surface: Colors.black,
      onSurface: Colors.white,
      surfaceContainerHighest:
          amoled ? AmoledTheme.surface : const Color(0xFF141414),
      onSurfaceVariant: const Color(0xFFB3B3B3),
      outline: Colors.white.withValues(alpha: 0.12),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: Colors.black,
      extensions: <ThemeExtension<dynamic>>[
      AmoledTheme(enabled: amoled),
      ChromeGlassTheme(rendering: glassRendering),
    ],
      pageTransitionsTheme:
          glassPageTransitions ? _glassPageTransitions : const PageTransitionsTheme(),
      splashFactory: InkSparkle.splashFactory,
      textTheme: textTheme,
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.transparent,
        elevation: 0,
        systemOverlayStyle: kSystemUiStyle,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return onAccentColor;
          return Colors.grey.shade600;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return accent;
          return Colors.white.withValues(alpha: 0.12);
        }),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: accent,
        inactiveTrackColor: Colors.white.withValues(alpha: 0.15),
        thumbColor: onAccentColor,
        overlayColor: accent.withValues(alpha: 0.15),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: accent),
      chipTheme: ChipThemeData(
        backgroundColor: Colors.white.withValues(alpha: 0.06),
        selectedColor: accent.withValues(alpha: 0.25),
        labelStyle: const TextStyle(color: Colors.white),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.10)),
      ),
      dividerTheme:
          DividerThemeData(color: Colors.white.withValues(alpha: 0.08)),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: amoled ? AmoledTheme.surface : const Color(0xFF1C1C1E),
        contentTextStyle: const TextStyle(color: Colors.white),
        // Without one it falls back to a colour for a light snack bar: black.
        actionTextColor: accent,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: panelEdge,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: panel,
        surfaceTintColor: amoled ? Colors.transparent : null,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: panelEdge,
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: panel,
        modalBackgroundColor: panel,
        surfaceTintColor: amoled ? Colors.transparent : null,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          side: panelEdge,
        ),
      ),
    );
  }
}
