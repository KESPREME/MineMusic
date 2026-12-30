import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../motion/m3_spring.dart';
import '../tokens/m3_corners.dart';
import '../tokens/m3_motion.dart';
import '../tokens/m3_type.dart';
import 'm3_press.dart';
import 'm3_tone.dart';

@immutable
class M3FabMenuItem {
  const M3FabMenuItem({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
}

/// A floating button that opens a short list of actions above itself. It turns
/// from a soft square into a round close button, and the actions spring out one
/// after another.
class M3FabMenu extends StatefulWidget {
  const M3FabMenu({
    super.key,
    required this.items,
    this.icon = Icons.add_rounded,
    this.label = 'More actions',
    this.closeLabel = 'Close menu',
    this.open,
    this.onOpenChanged,
  });

  static const Key buttonKey = ValueKey('m3-fab-menu');

  /// Top to bottom.
  final List<M3FabMenuItem> items;
  final IconData icon;
  final String label;
  final String closeLabel;

  /// Set to drive it from outside; it then only asks through [onOpenChanged].
  final bool? open;
  final ValueChanged<bool>? onOpenChanged;

  @override
  State<M3FabMenu> createState() => _M3FabMenuState();
}

class _M3FabMenuState extends State<M3FabMenu> with TickerProviderStateMixin {
  /// How far apart the actions start, as a share of the spring's way.
  static const double _stagger = 0.3;

  final OverlayPortalController _portal = OverlayPortalController();
  late final M3Spring _shape = M3Spring(vsync: this);
  late final M3Spring _fade = M3Spring(vsync: this);

  /// The actions: slower than the button, so that one is seen after another.
  late final M3Spring _rise = M3Spring(vsync: this);
  bool _open = false;

  bool get _wanted => widget.open ?? _open;

  @override
  void initState() {
    super.initState();
    // Always there, and empty while closed.
    _portal.show();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _move();
  }

  @override
  void didUpdateWidget(M3FabMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    _move();
  }

  @override
  void dispose() {
    _shape.dispose();
    _fade.dispose();
    _rise.dispose();
    super.dispose();
  }

  void _move() {
    final to = _wanted ? 1.0 : 0.0;
    final motion = M3Motion.of(context);
    if (motion.reduced) {
      _shape.jumpTo(to);
      _fade.jumpTo(to);
      _rise.jumpTo(to);
    } else if (_shape.target != to) {
      _shape.animateTo(to, motion.spatialFast);
      _fade.animateTo(to, motion.effectsDefault);
      _rise.animateTo(
          to, _wanted ? motion.spatialDefault : motion.spatialFast);
    }
  }

  void _set(bool open) {
    if (open == _wanted) return;
    widget.onOpenChanged?.call(open);
    if (widget.open != null) return;
    setState(() => _open = open);
    _move();
  }

  @override
  Widget build(BuildContext context) {
    final open = _wanted;
    return PopScope(
      canPop: !open,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _set(false);
      },
      child: TapRegion(
        groupId: this,
        enabled: open,
        consumeOutsideTaps: open,
        onTapOutside: (_) => _set(false),
        child: OverlayPortal.overlayChildLayoutBuilder(
          controller: _portal,
          overlayChildBuilder: _menu,
          child: _button(context),
        ),
      ),
    );
  }

  Widget _button(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return MergeSemantics(
      child: Semantics(
        expanded: _wanted,
        child: M3Press(
          key: M3FabMenu.buttonKey,
          onTap: () => _set(!_wanted),
          semanticLabel: _wanted ? widget.closeLabel : widget.label,
          stateLayerColor:
              _wanted ? colors.onTertiary : colors.onTertiaryContainer,
          stateLayerShape: (_) => RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(
                  _wanted ? M3Corners.extraLarge : M3Corners.large)),
          builder: (context, pressed, _) => AnimatedBuilder(
            animation: Listenable.merge([_shape, _fade]),
            builder: (context, _) {
              final turned = _shape.value;
              final tint = _fade.value.clamp(0.0, 1.0);
              final radius = M3Corners.large +
                  (M3Corners.extraLarge - M3Corners.large) * turned -
                  4 * pressed;
              return DecoratedBox(
                decoration: BoxDecoration(
                  color: Color.lerp(
                      colors.tertiaryContainer, colors.tertiary, tint),
                  borderRadius: BorderRadius.circular(
                      radius.clamp(4.0, M3Corners.extraLarge)),
                ),
                child: SizedBox.square(
                  dimension: 56,
                  child: Transform.rotate(
                    angle: turned * math.pi / 2,
                    child: Icon(
                      tint > 0.5 ? Icons.close_rounded : widget.icon,
                      // Switched, not mixed: halfway it would match the button.
                      color: tint > 0.5
                          ? colors.onTertiary
                          : colors.onTertiaryContainer,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _menu(BuildContext context, OverlayChildLayoutInfo info) {
    final button = MatrixUtils.transformRect(
        info.childPaintTransform, Offset.zero & info.childSize);
    final direction = Directionality.of(context);
    final ltr = direction == TextDirection.ltr;
    final top = MediaQuery.paddingOf(context).top;
    return AnimatedBuilder(
      animation: Listenable.merge([_rise, _fade]),
      builder: (context, _) {
        final open = _wanted;
        if (!open && _fade.value <= 0) return const SizedBox.shrink();
        final count = widget.items.length;
        return Stack(
          children: [
            Positioned(
              left: ltr ? null : button.left,
              right: ltr ? info.overlaySize.width - button.right : null,
              bottom: info.overlaySize.height - button.top + 8,
              child: TapRegion(
                groupId: this,
                child: IgnorePointer(
                  ignoring: !open,
                  child: ExcludeSemantics(
                    excluding: !open,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: math.max(
                            0,
                            ltr
                                ? button.right - 16
                                : info.overlaySize.width - button.left - 16),
                        maxHeight: math.max(0, button.top - top - 16),
                      ),
                      child: SingleChildScrollView(
                        reverse: true,
                        clipBehavior: Clip.none,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            for (final (i, item) in widget.items.indexed)
                              _item(context, item, count - 1 - i, count),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  /// [rank] counts from the button, which the actions come out of.
  Widget _item(
      BuildContext context, M3FabMenuItem item, int rank, int count) {
    final colors = Theme.of(context).colorScheme;
    final spring = _rise.value;
    // Staggered on the way, together for the overshoot.
    final t = spring < 1
        ? (spring * (1 + (count - 1) * _stagger) - rank * _stagger)
            .clamp(0.0, 1.0)
        : spring;
    final corner = AlignmentDirectional.bottomEnd
        .resolve(Directionality.of(context));
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Transform.translate(
        offset: Offset(0, 24 * (1 - t)),
        child: Transform.scale(
          scale: 0.6 + 0.4 * t,
          alignment: corner,
          child: Opacity(
            opacity: (math.min(t * 2, 1) * _fade.value).clamp(0.0, 1.0),
            child: M3Press(
              key: ValueKey('m3-fab-${item.label}'),
              onTap: () {
                _set(false);
                item.onTap();
              },
              semanticLabel: item.label,
              stateLayerColor: colors.onTertiaryContainer,
              builder: (context, pressed, _) => DecoratedBox(
                decoration: ShapeDecoration(
                    color: colors.tertiaryContainer,
                    shape: StadiumBorder(side: m3FloatingEdge(colors))),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 56),
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(item.icon, color: colors.onTertiaryContainer),
                        const SizedBox(width: 12),
                        Flexible(
                          child: Text(
                            item.label,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: M3Type.of(context)
                                .emphasized
                                .titleMedium!
                                .copyWith(color: colors.onTertiaryContainer),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
