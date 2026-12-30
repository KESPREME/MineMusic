import 'package:flutter/material.dart';

import '../motion/m3_spring_builder.dart';
import '../tokens/m3_corners.dart';
import '../tokens/m3_haptics.dart';
import 'm3_press.dart';

/// One button of an [M3Toolbar]. With [selected] set it is a toggle.
@immutable
class M3ToolbarAction {
  const M3ToolbarAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.selectedIcon,
    this.selected,
  });

  final IconData icon;
  final IconData? selectedIcon;
  final String label;
  final VoidCallback? onTap;
  final bool? selected;
}

/// The actions of a page, as a floating pill or docked to the bottom edge.
/// Takes the system inset itself. Actions that do not fit scroll.
class M3Toolbar extends StatelessWidget {
  const M3Toolbar.floating({
    super.key,
    required this.actions,
    this.fab,
    this.vibrant = false,
    this.visible = true,
  }) : docked = false;

  const M3Toolbar.docked({
    super.key,
    required this.actions,
    this.fab,
    this.vibrant = false,
    this.visible = true,
  }) : docked = true;

  static const Key surfaceKey = ValueKey('m3-toolbar-surface');

  final List<M3ToolbarAction> actions;

  /// The main action: beside the pill, or at the end of the docked bar.
  final Widget? fab;

  /// Primary container instead of a neutral surface.
  final bool vibrant;

  /// False slides it out, such as while the page scrolls down.
  final bool visible;
  final bool docked;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final color = vibrant
        ? colors.primaryContainer
        : docked
            ? colors.surfaceContainer
            : colors.surfaceContainerHigh;
    final inset = MediaQuery.paddingOf(context).bottom;
    final buttons = [
      for (final action in actions) _Button(action: action, vibrant: vibrant)
    ];

    final Widget bar;
    if (docked) {
      bar = Material(
        key: surfaceKey,
        color: color,
        child: Padding(
          padding: EdgeInsets.fromLTRB(8, 8, 8, 8 + inset),
          child: Row(
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) => SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minWidth: box.maxWidth),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: buttons,
                      ),
                    ),
                  ),
                ),
              ),
              if (fab != null) ...[const SizedBox(width: 8), fab!],
            ],
          ),
        ),
      );
    } else {
      bar = Padding(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + inset),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(
              child: Material(
                key: surfaceKey,
                color: color,
                elevation: 3,
                shape: const StadiumBorder(),
                clipBehavior: Clip.antiAlias,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.all(8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 4,
                    children: buttons,
                  ),
                ),
              ),
            ),
            if (fab != null) ...[const SizedBox(width: 8), fab!],
          ],
        ),
      );
    }

    return M3SpringBuilder(
      target: visible ? 0 : 1,
      builder: (context, away, child) => FractionalTranslation(
        // Not above its place: a docked bar would show a gap under it.
        translation: Offset(0, away < 0 ? 0 : away),
        child: child,
      ),
      child: IgnorePointer(
        ignoring: !visible,
        child: ExcludeSemantics(excluding: !visible, child: bar),
      ),
    );
  }
}

class _Button extends StatelessWidget {
  const _Button({required this.action, required this.vibrant});

  final M3ToolbarAction action;
  final bool vibrant;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final selected = action.selected ?? false;
    final fill = vibrant ? colors.primary : colors.secondaryContainer;
    final ink = selected
        ? (vibrant ? colors.onPrimary : colors.onSecondaryContainer)
        : (vibrant ? colors.onPrimaryContainer : colors.onSurfaceVariant);
    return M3Press(
      key: ValueKey('m3-tool-${action.label}'),
      onTap: action.onTap,
      semanticLabel: action.label,
      selected: action.selected,
      haptic: switch (action.selected) {
        null => M3Haptic.tap,
        true => M3Haptic.toggleOff,
        false => M3Haptic.toggleOn,
      },
      stateLayerColor: ink,
      // Round at rest; squarer when on, and more so under the finger.
      builder: (context, pressed, _) => M3SpringBuilder(
        target: selected ? 1 : 0,
        spring: (m) => m.spatialFast,
        builder: (context, shape, _) => M3SpringBuilder(
          target: selected ? 1 : 0,
          spring: (m) => m.effectsFast,
          builder: (context, tint, _) => DecoratedBox(
            decoration: BoxDecoration(
              color: fill.withValues(alpha: tint.clamp(0.0, 1.0)),
              borderRadius: BorderRadius.circular(
                  (24 - 12 * shape - 6 * pressed)
                      .clamp(M3Corners.extraSmall, 24.0)),
            ),
            child: SizedBox.square(
              dimension: 48,
              child: Icon(
                  selected ? action.selectedIcon ?? action.icon : action.icon,
                  color: action.onTap == null
                      ? colors.onSurface.withValues(alpha: 0.38)
                      : ink),
            ),
          ),
        ),
      ),
    );
  }
}
