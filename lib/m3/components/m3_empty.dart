import 'package:flutter/material.dart';

import '../motion/m3_spring.dart';
import '../shapes/m3_shapes.dart';
import '../tokens/m3_motion.dart';
import '../tokens/m3_type.dart';
import 'm3_press.dart';

/// Nothing here, or something went wrong: one shape, a line or two, and maybe
/// one way out.
///
/// Fills its space and scrolls when that is too small.
class M3Empty extends StatefulWidget {
  const M3Empty({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.actionLabel,
    this.onAction,
    this.shape,
  }) : error = false;

  const M3Empty.error({
    super.key,
    this.icon = Icons.error_outline_rounded,
    required this.title,
    this.message,
    this.actionLabel,
    this.onAction,
    this.shape,
  }) : error = true;

  final IconData icon;
  final String title;
  final String? message;
  final String? actionLabel;
  final VoidCallback? onAction;

  /// A soft cookie for an empty page, a burst for an error.
  final M3Polygon? shape;
  final bool error;

  @override
  State<M3Empty> createState() => _M3EmptyState();
}

class _M3EmptyState extends State<M3Empty> with SingleTickerProviderStateMixin {
  /// The shape pops in from this size.
  static const double _from = .6;

  M3Spring? _pop;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final motion = M3Motion.of(context);
    if (_pop == null) {
      _pop = M3Spring(vsync: this, value: motion.reduced ? 1 : _from);
      if (!motion.reduced) _pop!.animateTo(1, motion.spatialDefault);
    } else if (motion.reduced) {
      _pop!.jumpTo(1);
    }
  }

  @override
  void dispose() {
    _pop?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final error = widget.error;
    final shape =
        widget.shape ?? (error ? M3Shapes.softBurst : M3Shapes.cookie9Sided);
    final action = widget.actionLabel;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ValueListenableBuilder<double>(
              valueListenable: _pop!,
              child: ExcludeSemantics(
                child: DecoratedBox(
                  decoration: ShapeDecoration(
                    color: error
                        ? scheme.errorContainer
                        : scheme.secondaryContainer,
                    shape: M3ShapeBorder(shape),
                  ),
                  child: SizedBox.square(
                    dimension: 120,
                    child: Icon(
                      widget.icon,
                      size: 48,
                      color: error
                          ? scheme.onErrorContainer
                          : scheme.onSecondaryContainer,
                    ),
                  ),
                ),
              ),
              builder: (context, scale, child) => Transform.rotate(
                // Turns as it grows, and stands straight at rest.
                angle: (scale - 1) * .8,
                child: Transform.scale(
                    key: const ValueKey('shape'), scale: scale, child: child),
              ),
            ),
            const SizedBox(height: 16),
            Semantics(
              header: true,
              child: Text(widget.title,
                  textAlign: TextAlign.center,
                  style: type.emphasized.titleLarge!
                      .copyWith(color: scheme.onSurface)),
            ),
            if (widget.message case final message?) ...[
              const SizedBox(height: 8),
              Text(message,
                  textAlign: TextAlign.center,
                  style: type.baseline.bodyMedium!
                      .copyWith(color: scheme.onSurfaceVariant)),
            ],
            if (action != null) ...[
              const SizedBox(height: 16),
              M3Press(
                onTap: widget.onAction,
                stateLayerColor: scheme.onPrimary,
                builder: (context, pressed, states) => Transform.scale(
                  scale: 1 - .04 * pressed,
                  child: DecoratedBox(
                    decoration: ShapeDecoration(
                      color: scheme.primary,
                      shape: const StadiumBorder(),
                    ),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 40),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 24, vertical: 10),
                        child: Text(action,
                            textAlign: TextAlign.center,
                            style: type.emphasized.labelLarge!
                                .copyWith(color: scheme.onPrimary)),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
