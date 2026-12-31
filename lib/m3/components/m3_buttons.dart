import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../tokens/m3_corners.dart';
import '../tokens/m3_haptics.dart';
import 'm3_press.dart';
import 'm3_spring_value.dart';
import 'm3_tone.dart';

/// The five button sizes and their numbers, from the Material 3 tokens.
enum M3ButtonSize {
  extraSmall(
    height: 32,
    padding: 12,
    icon: 20,
    iconGap: 4,
    square: M3Corners.medium,
    pressed: M3Corners.small,
    iconButtonIcon: 20,
    widths: (28, 32, 40),
    outline: 1,
    splitInner: M3Corners.extraSmall,
    splitInnerPressed: M3Corners.small,
    splitLeading: (12, 10),
    splitArrow: 22,
    splitSide: 13,
  ),
  small(
    height: 40,
    padding: 16,
    icon: 20,
    iconGap: 8,
    square: M3Corners.medium,
    pressed: M3Corners.small,
    iconButtonIcon: 24,
    widths: (32, 40, 52),
    outline: 1,
    splitInner: M3Corners.extraSmall,
    splitInnerPressed: M3Corners.medium,
    splitLeading: (16, 12),
    splitArrow: 22,
    splitSide: 13,
  ),
  medium(
    height: 56,
    padding: 24,
    icon: 24,
    iconGap: 8,
    square: M3Corners.large,
    pressed: M3Corners.medium,
    iconButtonIcon: 24,
    widths: (48, 56, 72),
    outline: 1,
    splitInner: M3Corners.extraSmall,
    splitInnerPressed: M3Corners.medium,
    splitLeading: (24, 24),
    splitArrow: 26,
    splitSide: 15,
  ),
  large(
    height: 96,
    padding: 48,
    icon: 32,
    iconGap: 12,
    square: M3Corners.extraLarge,
    pressed: M3Corners.large,
    iconButtonIcon: 32,
    widths: (64, 96, 128),
    outline: 2,
    splitInner: M3Corners.small,
    splitInnerPressed: M3Corners.largeIncreased,
    splitLeading: (48, 48),
    splitArrow: 38,
    splitSide: 29,
  ),
  extraLarge(
    height: 136,
    padding: 64,
    icon: 40,
    iconGap: 16,
    square: M3Corners.extraLarge,
    pressed: M3Corners.large,
    iconButtonIcon: 40,
    widths: (104, 136, 184),
    outline: 3,
    splitInner: M3Corners.medium,
    splitInnerPressed: M3Corners.largeIncreased,
    splitLeading: (64, 64),
    splitArrow: 50,
    splitSide: 43,
  );

  const M3ButtonSize({
    required this.height,
    required this.padding,
    required this.icon,
    required this.iconGap,
    required this.square,
    required this.pressed,
    required this.iconButtonIcon,
    required this.widths,
    required this.outline,
    required this.splitInner,
    required this.splitInnerPressed,
    required this.splitLeading,
    required this.splitArrow,
    required this.splitSide,
  });

  final double height;
  final double padding;
  final double icon;
  final double iconGap;

  /// Corner of the square shape, and of either shape under a finger.
  final double square;
  final double pressed;

  final double iconButtonIcon;
  final (double, double, double) widths;
  final double outline;
  final double splitInner;
  final double splitInnerPressed;
  final (double, double) splitLeading;
  final double splitArrow;
  final double splitSide;

  TextStyle? textStyle(TextTheme text) => switch (this) {
        extraSmall || small => text.labelLarge,
        medium => text.titleMedium,
        large => text.headlineSmall,
        extraLarge => text.headlineLarge,
      };
}

enum M3ButtonShape { round, square }

enum M3ButtonVariant { filled, tonal, outlined, text }

enum M3IconButtonVariant { standard, filled, tonal, outlined }

enum M3IconWidth { narrow, regular, wide }

/// Corner radii towards the start and the end of the row, top and bottom alike.
typedef _Corners = ({double start, double end});

const double _full = double.infinity;

_Corners _both(double radius) => (start: radius, end: radius);

/// Fill, content and outline of one state of a button. Null paints nothing.
typedef _Look = ({Color? fill, Color content, Color? line});

_Look _look(ColorScheme scheme, M3ButtonVariant variant, bool enabled) {
  final _Look look = switch (variant) {
    M3ButtonVariant.filled => (
        fill: scheme.primary,
        content: scheme.onPrimary,
        line: null,
      ),
    M3ButtonVariant.tonal => (
        fill: scheme.secondaryContainer,
        content: scheme.onSecondaryContainer,
        line: null,
      ),
    M3ButtonVariant.outlined => (
        fill: null,
        content: scheme.onSurfaceVariant,
        line: scheme.outlineVariant,
      ),
    M3ButtonVariant.text => (fill: null, content: scheme.primary, line: null),
  };
  return enabled ? look : _disabled(scheme, look);
}

_Look _disabled(ColorScheme scheme, _Look look) => (
      fill: look.fill == null ? null : m3DisabledContainer(scheme),
      content: m3DisabledContent(scheme),
      line: look.line == null ? null : m3DisabledContainer(scheme),
    );

/// What the buttons of this file share: a surface whose corners follow the
/// finger and the selection, and whose colours follow the selection.
class _Surface extends StatelessWidget {
  const _Surface({
    required this.size,
    required this.visualWidth,
    required this.rest,
    required this.pressed,
    required this.look,
    required this.onTap,
    required this.child,
    this.selected,
    _Look? selectedLook,
    _Corners? selectedCorners,
    this.semanticLabel,
    this.haptic = M3Haptic.tap,
    this.toggles = false,
  })  : _selectedLook = selectedLook,
        _selectedCorners = selectedCorners;

  final M3ButtonSize size;

  /// Null when the content decides it.
  final double? visualWidth;

  final _Corners rest;
  final _Corners pressed;
  final _Look look;
  final VoidCallback? onTap;
  final Widget child;

  /// Null for a button that is neither on nor off.
  final bool? selected;
  final _Look? _selectedLook;
  final _Corners? _selectedCorners;
  final String? semanticLabel;
  final M3Haptic haptic;
  final bool toggles;

  @override
  Widget build(BuildContext context) {
    final chosen = selected ?? false;
    final selectedLook = _selectedLook ?? look;
    final direction = Directionality.of(context);
    // A small button still takes a 48 dp target; its surface sits inside it.
    double spare(double? side) =>
        side == null ? 0 : math.max(0, (kMinInteractiveDimension - side) / 2);
    final inset = EdgeInsets.symmetric(
      horizontal: spare(visualWidth),
      vertical: spare(size.height),
    );
    final target = chosen ? 1.0 : 0.0;

    return M3SpringValue(
      target: target,
      spring: (m) => m.spatialFast,
      builder: (context, shape) => M3SpringValue(
        target: target,
        spring: (m) => m.effectsDefault,
        builder: (context, fill) {
          final face = Padding(
            padding: inset,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: size.height,
                minWidth: visualWidth ?? 0,
              ),
              child: AnimatedBuilder(
                animation: fill,
                builder: (context, content) {
                  final color = Color.lerp(
                    look.content,
                    selectedLook.content,
                    fill.value.clamp(0.0, 1.0),
                  )!;
                  return IconTheme.merge(
                    data: IconThemeData(color: color),
                    child: DefaultTextStyle.merge(
                      style: TextStyle(color: color),
                      child: content!,
                    ),
                  );
                },
                child: Center(widthFactor: 1, heightFactor: 1, child: child),
              ),
            ),
          );
          _Painter painter(double press) => _Painter(
                surface: this,
                selectedLook: selectedLook,
                shape: shape,
                fill: fill,
                press: press,
                inset: inset,
                direction: direction,
              );
          return M3Press(
            onTap: onTap,
            semanticLabel: semanticLabel,
            toggled: toggles ? chosen : null,
            haptic: haptic,
            stateLayerColor: chosen ? selectedLook.content : look.content,
            stateLayerShape: (press) => _LayerShape(painter(press)),
            builder: (context, press, states) =>
                CustomPaint(painter: painter(press), child: face),
          );
        },
      ),
    );
  }
}

class _Painter extends CustomPainter {
  _Painter({
    required this.surface,
    required this.selectedLook,
    required this.shape,
    required this.fill,
    required this.press,
    required this.inset,
    required this.direction,
  }) : super(repaint: Listenable.merge([shape, fill]));

  final _Surface surface;
  final _Look selectedLook;
  final ValueListenable<double> shape;
  final ValueListenable<double> fill;
  final double press;
  final EdgeInsets inset;
  final TextDirection direction;

  RRect rrect(Rect bounds) {
    final rect = inset.deflateRect(bounds);
    final full = rect.shortestSide / 2;
    final selected = surface._selectedCorners ?? surface.rest;
    double corner(double rest, double chosen, double down) {
      final a = math.min(rest, full);
      final at = a + (math.min(chosen, full) - a) * shape.value;
      return (at + (math.min(down, full) - at) * press).clamp(0.0, full);
    }

    final start = Radius.circular(
      corner(surface.rest.start, selected.start, surface.pressed.start),
    );
    final end = Radius.circular(
      corner(surface.rest.end, selected.end, surface.pressed.end),
    );
    final left = direction == TextDirection.ltr ? start : end;
    final right = direction == TextDirection.ltr ? end : start;
    return RRect.fromRectAndCorners(
      rect,
      topLeft: left,
      bottomLeft: left,
      topRight: right,
      bottomRight: right,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final t = fill.value.clamp(0.0, 1.0);
    final outline = rrect(Offset.zero & size);
    Color? mix(Color? from, Color? to) {
      if (from == null && to == null) return null;
      return Color.lerp(
        from ?? to!.withValues(alpha: 0),
        to ?? from!.withValues(alpha: 0),
        t,
      );
    }

    final color = mix(surface.look.fill, selectedLook.fill);
    if (color != null && color.a > 0) {
      canvas.drawRRect(outline, Paint()..color = color);
    }
    final line = mix(surface.look.line, selectedLook.line);
    if (line != null && line.a > 0) {
      final width = surface.size.outline;
      canvas.drawRRect(
        outline.deflate(width / 2),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..color = line,
      );
    }
  }

  @override
  bool shouldRepaint(_Painter old) => true;
}

class _LayerShape extends ShapeBorder {
  const _LayerShape(this.painter);

  final _Painter painter;

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) =>
      Path()..addRRect(painter.rrect(rect));

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      getOuterPath(rect);

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {}

  @override
  ShapeBorder scale(double t) => this;
}

/// Icon and label. A long label wraps: the button grows and nothing is cut.
class _Label extends StatelessWidget {
  const _Label({required this.size, required this.label, required this.icon});

  final M3ButtonSize size;
  final String label;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: size.icon),
            SizedBox(width: size.iconGap),
          ],
          Flexible(
            child: DefaultTextStyle.merge(
              style: _noColor(size.textStyle(Theme.of(context).textTheme)),
              textAlign: TextAlign.center,
              child: Text(label),
            ),
          ),
        ],
      );

  /// The surface above gives the colour.
  static TextStyle? _noColor(TextStyle? style) => style == null
      ? null
      : TextStyle(
          fontFamily: style.fontFamily,
          fontFamilyFallback: style.fontFamilyFallback,
          fontSize: style.fontSize,
          fontWeight: style.fontWeight,
          fontVariations: style.fontVariations,
          letterSpacing: style.letterSpacing,
          height: style.height,
        );
}

/// The common button: a label, maybe with an icon.
class M3Button extends StatelessWidget {
  const M3Button({
    super.key,
    required this.label,
    this.icon,
    required this.onPressed,
    this.size = M3ButtonSize.small,
    this.variant = M3ButtonVariant.filled,
    this.shape = M3ButtonShape.round,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final M3ButtonSize size;
  final M3ButtonVariant variant;
  final M3ButtonShape shape;

  @override
  Widget build(BuildContext context) => _Surface(
        size: size,
        visualWidth: null,
        rest: _both(shape == M3ButtonShape.round ? _full : size.square),
        pressed: _both(size.pressed),
        look: _look(Theme.of(context).colorScheme, variant, onPressed != null),
        onTap: onPressed,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: size.padding,
            // Only a wrapped label needs it; one line leaves more by itself.
            vertical: size == M3ButtonSize.extraSmall
                ? M3Corners.extraSmall
                : M3Corners.small,
          ),
          child: _Label(size: size, label: label, icon: icon),
        ),
      );
}

/// A button that is just an icon. Give [selected] to make it a switch: it then
/// changes shape, round to square or back.
class M3IconButton extends StatelessWidget {
  const M3IconButton({
    super.key,
    required this.icon,
    required this.semanticLabel,
    required this.onPressed,
    this.selected,
    this.selectedIcon,
    this.size = M3ButtonSize.small,
    this.width = M3IconWidth.regular,
    this.shape = M3ButtonShape.round,
    this.variant = M3IconButtonVariant.standard,
  });

  final IconData icon;
  final String semanticLabel;
  final VoidCallback? onPressed;
  final bool? selected;
  final IconData? selectedIcon;
  final M3ButtonSize size;
  final M3IconWidth width;
  final M3ButtonShape shape;
  final M3IconButtonVariant variant;

  (_Look, _Look) _looks(ColorScheme s) {
    final toggle = selected != null;
    return switch (variant) {
      M3IconButtonVariant.standard => (
          (fill: null, content: s.onSurfaceVariant, line: null),
          (fill: null, content: s.primary, line: null),
        ),
      M3IconButtonVariant.filled => (
          toggle
              ? (
                  fill: s.surfaceContainer,
                  content: s.onSurfaceVariant,
                  line: null,
                )
              : (fill: s.primary, content: s.onPrimary, line: null),
          (fill: s.primary, content: s.onPrimary, line: null),
        ),
      M3IconButtonVariant.tonal => (
          (
            fill: s.secondaryContainer,
            content: s.onSecondaryContainer,
            line: null,
          ),
          (fill: s.secondary, content: s.onSecondary, line: null),
        ),
      M3IconButtonVariant.outlined => (
          (fill: null, content: s.onSurfaceVariant, line: s.outlineVariant),
          (fill: s.inverseSurface, content: s.onInverseSurface, line: null),
        ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    var (look, selectedLook) = _looks(scheme);
    if (onPressed == null) {
      look = _disabled(scheme, look);
      selectedLook = _disabled(scheme, selectedLook);
    }
    final chosen = selected ?? false;
    final round = shape == M3ButtonShape.round;
    final visualWidth = switch (width) {
      M3IconWidth.narrow => size.widths.$1,
      M3IconWidth.regular => size.widths.$2,
      M3IconWidth.wide => size.widths.$3,
    };
    return _Surface(
      size: size,
      visualWidth: visualWidth,
      rest: _both(round ? _full : size.square),
      selectedCorners: _both(round ? size.square : _full),
      pressed: _both(size.pressed),
      look: look,
      selectedLook: selectedLook,
      selected: selected,
      toggles: selected != null,
      haptic: selected == null
          ? M3Haptic.tap
          : (chosen ? M3Haptic.toggleOff : M3Haptic.toggleOn),
      semanticLabel: semanticLabel,
      onTap: onPressed,
      child: Icon(
        chosen ? selectedIcon ?? icon : icon,
        size: size.iconButtonIcon,
      ),
    );
  }
}

/// A main action and, 2 dp after it, the arrow that opens its menu. The arrow
/// half turns into a circle and its arrow turns over while the menu is open.
class M3SplitButton extends StatelessWidget {
  const M3SplitButton({
    super.key,
    required this.label,
    this.icon,
    required this.onPressed,
    required this.menuOpen,
    required this.onMenu,
    this.menuLabel = 'More options',
    this.size = M3ButtonSize.small,
    this.variant = M3ButtonVariant.filled,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool menuOpen;
  final VoidCallback? onMenu;
  final String menuLabel;
  final M3ButtonSize size;
  final M3ButtonVariant variant;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (before, after) = size.splitLeading;
    final arrow = Padding(
      padding: EdgeInsets.symmetric(horizontal: size.splitSide),
      child: M3SpringValue(
        target: menuOpen ? 1 : 0,
        spring: (m) => m.spatialFast,
        builder: (context, turn) => ValueListenableBuilder<double>(
          valueListenable: turn,
          builder: (context, value, child) =>
              Transform.rotate(angle: value * math.pi, child: child),
          child: Icon(Icons.keyboard_arrow_down, size: size.splitArrow),
        ),
      ),
    );
    return IntrinsicHeight(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: _Surface(
              size: size,
              visualWidth: null,
              rest: (start: _full, end: size.splitInner),
              pressed: (start: _full, end: size.splitInnerPressed),
              look: _look(scheme, variant, onPressed != null),
              onTap: onPressed,
              child: Padding(
                padding: EdgeInsetsDirectional.only(
                  start: before,
                  end: after,
                  top: M3Corners.extraSmall,
                  bottom: M3Corners.extraSmall,
                ),
                child: _Label(size: size, label: label, icon: icon),
              ),
            ),
          ),
          const SizedBox(width: 2),
          _Surface(
            size: size,
            visualWidth: size.splitArrow + 2 * size.splitSide,
            rest: (start: size.splitInner, end: _full),
            selectedCorners: _both(_full),
            pressed: (start: size.splitInnerPressed, end: _full),
            look: _look(scheme, variant, onMenu != null),
            selected: menuOpen,
            toggles: true,
            semanticLabel: menuLabel,
            onTap: onMenu,
            child: arrow,
          ),
        ],
      ),
    );
  }
}
