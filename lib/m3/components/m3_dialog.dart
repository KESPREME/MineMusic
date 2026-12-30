import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../motion/m3_spring.dart';
import '../tokens/m3_motion.dart';
import '../tokens/m3_type.dart';

/// Opens [builder] as a dialog: it grows in on a spring while the page dims.
/// The colours of [context] go with it.
Future<T?> showM3Dialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  bool useRootNavigator = true,
}) {
  final navigator = Navigator.of(context, rootNavigator: useRootNavigator);
  return navigator.push(_DialogRoute<T>(
    builder: builder,
    themes: InheritedTheme.capture(from: context, to: navigator.context),
    scrim: Theme.of(context).colorScheme.scrim.withValues(alpha: 0.32),
    dismissLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierDismissible: barrierDismissible,
  ));
}

class _DialogRoute<T> extends PopupRoute<T> {
  _DialogRoute({
    required this.builder,
    required this.themes,
    required this.scrim,
    required this.dismissLabel,
    required this.barrierDismissible,
  });

  final WidgetBuilder builder;
  final CapturedThemes themes;
  final Color scrim;
  final String dismissLabel;

  @override
  final bool barrierDismissible;

  @override
  Duration get transitionDuration => Duration.zero; // See createSimulation.

  @override
  Color get barrierColor => scrim;

  @override
  String get barrierLabel => dismissLabel;

  @override
  Curve get barrierCurve => Curves.linear;

  /// The fade and the dim. The growing has its own spring.
  @override
  Simulation createSimulation({required bool forward}) {
    final spring = M3Motion.of(navigator!.context).effectsDefault;
    final to = forward ? 1.0 : 0.0;
    final from = M3Motion.of(navigator!.context).reduced
        ? to
        : controller!.value;
    return SpringSimulation(spring, from, to, 0, tolerance: M3Spring.unit);
  }

  @override
  Widget buildPage(BuildContext context, Animation<double> animation,
          Animation<double> secondaryAnimation) =>
      themes.wrap(Semantics(
        scopesRoute: true,
        explicitChildNodes: true,
        child: Builder(builder: builder),
      ));

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation,
          Animation<double> secondaryAnimation, Widget child) =>
      FadeTransition(
        opacity: animation,
        child: _Grow(route: animation, child: child),
      );
}

/// Scales the dialog up on a spatial spring, which may pass full size, and back
/// down as it leaves.
class _Grow extends StatefulWidget {
  const _Grow({required this.route, required this.child});

  final Animation<double> route;
  final Widget child;

  @override
  State<_Grow> createState() => _GrowState();
}

class _GrowState extends State<_Grow> with SingleTickerProviderStateMixin {
  static const double _from = 0.85;

  late final M3Spring _size = M3Spring(vsync: this);

  @override
  void initState() {
    super.initState();
    widget.route.addStatusListener(_onStatus);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final motion = M3Motion.of(context);
    if (motion.reduced) {
      _size.jumpTo(1);
    } else if (_size.target != 1) {
      _size.animateTo(1, motion.spatialDefault);
    }
  }

  void _onStatus(AnimationStatus status) {
    if (status != AnimationStatus.reverse) return;
    final motion = M3Motion.of(context);
    if (!motion.reduced) _size.animateTo(0, motion.spatialFast);
  }

  @override
  void dispose() {
    widget.route.removeStatusListener(_onStatus);
    _size.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _size,
        child: widget.child,
        builder: (context, child) => Transform.scale(
            scale: _from + (1 - _from) * _size.value, child: child),
      );
}

/// An icon, a title, a short explanation and the actions. Scrolls when it does
/// not fit; the actions stay.
class M3Dialog extends StatelessWidget {
  const M3Dialog({
    super.key,
    this.icon,
    required this.title,
    this.content,
    this.actions = const [],
  });

  static const Key surfaceKey = ValueKey('m3-dialog-surface');

  final IconData? icon;
  final String title;
  final Widget? content;

  /// Buttons, the main one last.
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final centred = icon != null;
    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        key: surfaceKey,
        constraints: const BoxConstraints(maxWidth: 560),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: centred
                        ? CrossAxisAlignment.center
                        : CrossAxisAlignment.start,
                    children: [
                      if (icon != null) ...[
                        Icon(icon, color: colors.secondary),
                        const SizedBox(height: 16),
                      ],
                      Semantics(
                        namesRoute: true,
                        child: Text(
                          title,
                          textAlign:
                              centred ? TextAlign.center : TextAlign.start,
                          style: type.emphasized.headlineSmall!
                              .copyWith(color: colors.onSurface),
                        ),
                      ),
                      if (content != null) ...[
                        const SizedBox(height: 16),
                        DefaultTextStyle(
                          style: type.baseline.bodyMedium!
                              .copyWith(color: colors.onSurfaceVariant),
                          child: content!,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              if (actions.isNotEmpty) ...[
                const SizedBox(height: 24),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  children: actions,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
