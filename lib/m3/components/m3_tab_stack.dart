import 'package:flutter/material.dart';

import '../motion/m3_spring.dart';
import '../tokens/m3_motion.dart';

/// Every tab kept alive, one shown. The one chosen comes up from a touch
/// smaller, and is faintly there from the first frame: from nothing the page
/// would blink.
class M3TabStack extends StatefulWidget {
  const M3TabStack({
    super.key,
    required this.index,
    this.covered = false,
    required this.children,
  });

  final int index;

  /// Under an [M3OverTabs]. Uncovered, the tab comes up as if chosen.
  final bool covered;
  final List<Widget> children;

  static const double _first = .35;

  static Widget _rising(double shown, Widget child) => Opacity(
        opacity: shown,
        child: Transform.scale(scale: .97 + .03 * shown, child: child),
      );

  @override
  State<M3TabStack> createState() => _M3TabStackState();
}

class _M3TabStackState extends State<M3TabStack>
    with SingleTickerProviderStateMixin {
  late final M3Spring _shown = M3Spring(vsync: this, value: 1);

  @override
  void didUpdateWidget(M3TabStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.index == oldWidget.index &&
        (widget.covered || !oldWidget.covered)) {
      return;
    }
    final motion = M3Motion.of(context);
    if (motion.reduced) {
      _shown.jumpTo(1);
    } else {
      _shown
        ..jumpTo(M3TabStack._first)
        ..animateTo(1, motion.effectsDefault);
    }
  }

  @override
  void dispose() {
    _shown.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<double>(
        valueListenable: _shown,
        child: IndexedStack(index: widget.index, children: widget.children),
        builder: (context, t, child) =>
            M3TabStack._rising(t.clamp(0.0, 1.0), child!),
      );
}

/// A page shown in place of the tabs, coming up as one of them does: on its own
/// ground, so that the two are never read through each other.
class M3OverTabs extends StatelessWidget {
  const M3OverTabs({
    super.key,
    required this.animation,
    required this.leavesForTabs,
    required this.child,
  });

  final Animation<double> animation;

  /// Whether, going away, it gives way to the tabs, which then come up
  /// themselves, rather than to a page that slides in.
  final ValueGetter<bool> leavesForTabs;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ground = Theme.of(context).colorScheme.surface;
    final reduced = M3Motion.of(context).reduced;
    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, child) {
        final t = animation.value;
        if (animation.status == AnimationStatus.reverse ||
            animation.status == AnimationStatus.dismissed) {
          return IgnorePointer(
            child: Opacity(
                opacity: reduced || leavesForTabs() ? 0 : t, child: child),
          );
        }
        return ColoredBox(
          color: ground,
          child: M3TabStack._rising(
              reduced ? 1 : M3TabStack._first + (1 - M3TabStack._first) * t,
              child!),
        );
      },
    );
  }
}
