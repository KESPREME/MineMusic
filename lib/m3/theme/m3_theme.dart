import 'package:flutter/material.dart';

import '../../core/navigation/back_gesture.dart';
import '../motion/m3_spring.dart';
import '../tokens/m3_color.dart';
import '../tokens/m3_corners.dart';
import '../tokens/m3_motion.dart';
import '../tokens/m3_type.dart';

/// Every Material You screen reads its colours from the scheme, so light and
/// system are offered beside dark and black.
const bool kM3LightReady = true;

/// The app theme.
///
/// Component themes carry shapes only. Their colours stay the framework's,
/// which reads them from the scheme, so [M3AlbumTheme] can swap the scheme
/// without rebuilding them.
abstract final class M3Theme {
  static ThemeData build({required ColorScheme scheme, required bool black}) {
    final colors = black ? blackScheme(scheme) : scheme;
    final type = M3Type.build(color: colors.onSurface);

    OutlinedBorder rounded(double radius) =>
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius));
    const sheet = RoundedRectangleBorder(
      borderRadius:
          BorderRadius.vertical(top: Radius.circular(M3Corners.extraLarge)),
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: colors,
      scaffoldBackgroundColor: colors.surface,
      textTheme: type.baseline,
      extensions: [M3Emphasized(type.emphasized)],
      pageTransitionsTheme: PageTransitionsTheme(builders: {
        ...const PageTransitionsTheme().builders,
        TargetPlatform.android: const OwnedBackTransitionsBuilder(
            PredictiveBackPageTransitionsBuilder()),
      }),
      cardTheme: CardThemeData(
        shape: rounded(M3Corners.medium),
        clipBehavior: Clip.antiAlias,
      ),
      chipTheme: ChipThemeData(shape: rounded(M3Corners.small)),
      bottomSheetTheme: const BottomSheetThemeData(
        shape: sheet,
        clipBehavior: Clip.antiAlias,
      ),
      dialogTheme: DialogThemeData(shape: rounded(M3Corners.extraLarge)),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: rounded(M3Corners.large),
      ),
      switchTheme: SwitchThemeData(
        thumbIcon: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected)
                ? const Icon(Icons.check_rounded)
                : null),
      ),
      navigationBarTheme: const NavigationBarThemeData(
        height: 64,
        indicatorShape: StadiumBorder(),
      ),
      inputDecorationTheme: InputDecorationThemeData(
        filled: true,
        // A filled field: an outline would lift the label out of it.
        border: UnderlineInputBorder(
          borderRadius: BorderRadius.circular(M3Corners.large),
          borderSide: BorderSide.none,
        ),
      ),
      // Round at rest, squarer under the finger.
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          shape: WidgetStateProperty.resolveWith((states) =>
              states.contains(WidgetState.pressed)
                  ? rounded(M3Corners.medium)
                  : const StadiumBorder()),
        ),
      ),
    );
  }
}

/// The colours of the playing cover over one part of the app (player, lyrics,
/// queue). A new [scheme] crossfades on one effects spring; [child] is kept, so
/// only what reads the theme rebuilds, and only its paint changes.
class M3AlbumTheme extends StatefulWidget {
  const M3AlbumTheme({super.key, required this.scheme, required this.child});

  final ColorScheme scheme;
  final Widget child;

  @override
  State<M3AlbumTheme> createState() => _M3AlbumThemeState();
}

class _M3AlbumThemeState extends State<M3AlbumTheme>
    with SingleTickerProviderStateMixin {
  late final M3Spring _t = M3Spring(vsync: this, value: 1);
  late ColorScheme _from = widget.scheme;
  late ColorScheme _to = widget.scheme;

  @override
  void didUpdateWidget(M3AlbumTheme oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.scheme == _to) return;
    _from = lerpScheme(_from, _to, _t.value);
    _to = widget.scheme;
    _t.jumpTo(0);
    _t.animateTo(1, M3Motion.of(context).effectsSlow);
  }

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  static ThemeData _themed(ThemeData base, ColorScheme s) {
    TextTheme ink(TextTheme t) =>
        t.apply(bodyColor: s.onSurface, displayColor: s.onSurface);
    final emphasized = base.extension<M3Emphasized>();
    return base.copyWith(
      colorScheme: s,
      scaffoldBackgroundColor: s.surface,
      canvasColor: s.surface,
      cardColor: s.surfaceContainerLow,
      dividerColor: s.outlineVariant,
      iconTheme: base.iconTheme.copyWith(color: s.onSurface),
      primaryIconTheme: base.primaryIconTheme.copyWith(color: s.onPrimary),
      textTheme: ink(base.textTheme),
      extensions: [
        ...base.extensions.values.where((e) => e is! M3Emphasized),
        if (emphasized != null) M3Emphasized(ink(emphasized.styles)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context);
    // An app in pure black stays black here too.
    final black = base.brightness == Brightness.dark &&
        base.colorScheme.surface.computeLuminance() == 0;
    return ValueListenableBuilder<double>(
      valueListenable: _t,
      child: widget.child,
      builder: (context, t, child) {
        var scheme = lerpScheme(_from, _to, t);
        if (black) scheme = blackScheme(scheme);
        return Theme(
          data: _themed(base, scheme),
          child: DefaultTextStyle.merge(
            style: TextStyle(color: scheme.onSurface),
            child: child!,
          ),
        );
      },
    );
  }
}
