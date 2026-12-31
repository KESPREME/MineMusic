import 'package:flutter/material.dart';

import '../motion/m3_spring_builder.dart';
import '../tokens/m3_corners.dart';
import '../tokens/m3_haptics.dart';
import '../tokens/m3_type.dart';
import 'm3_press.dart';

/// A filter chip: a soft rectangle when off, a filled pill with a tick when on.
/// Disabled when [onSelected] is null.
class M3Chip extends StatelessWidget {
  const M3Chip({
    super.key,
    required this.label,
    required this.selected,
    required this.onSelected,
    this.icon,
  });

  final String label;
  final bool selected;
  final ValueChanged<bool>? onSelected;

  /// Shown when off; the tick takes its place.
  final IconData? icon;

  static const double _height = 32;

  /// [t] is 0 off and 1 on; [pressed] tightens the corners.
  static BorderRadius radius(double t, double pressed) {
    const rest = M3Corners.small, on = M3Corners.largeIncreased;
    var r = rest + (on - rest) * t;
    r += (M3Corners.extraSmall - r) * .5 * pressed;
    return BorderRadius.circular(r < 0 ? 0 : r);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final enabled = onSelected != null;
    final ink = !enabled
        ? scheme.onSurface.withValues(alpha: .38)
        : selected
            ? scheme.onSecondaryContainer
            : scheme.onSurfaceVariant;
    final leading = selected ? Icons.check_rounded : icon;

    return M3SpringBuilder(
      target: selected ? 1 : 0,
      builder: (context, shape, _) => M3SpringBuilder(
        target: selected ? 1 : 0,
        spring: (m) => m.effectsDefault,
        builder: (context, tint, _) {
          final fill = Color.lerp(
              scheme.surfaceContainerHigh, scheme.secondaryContainer, tint)!;
          return M3Press(
            onTap: enabled ? () => onSelected!(!selected) : null,
            selected: selected,
            haptic: selected ? M3Haptic.toggleOff : M3Haptic.toggleOn,
            stateLayerColor: ink,
            stateLayerShape: (pressed) =>
                RoundedRectangleBorder(borderRadius: radius(shape, pressed)),
            builder: (context, pressed, states) => DecoratedBox(
              decoration: BoxDecoration(
                color: enabled ? fill : fill.withValues(alpha: .5),
                borderRadius: radius(shape, pressed),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: _height),
                child: Padding(
                  padding: EdgeInsetsDirectional.fromSTEB(
                      leading == null ? 16 : 8, 6, 16, 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (leading != null) ...[
                        // Scales up into place; the colour rides on [tint].
                        Transform.scale(
                          scale: selected ? shape.clamp(0.0, 1.2) : 1,
                          child: Icon(leading, size: 18, color: ink),
                        ),
                        const SizedBox(width: 8),
                      ],
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: (selected ? type.emphasized : type.baseline)
                              .labelLarge!
                              .copyWith(color: ink),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
