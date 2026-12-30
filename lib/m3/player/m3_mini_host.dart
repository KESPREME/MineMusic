import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/navigation/root_navigator.dart';
import '../components/m3_nav_bar.dart';
import '../motion/m3_spring.dart';
import '../tokens/m3_motion.dart';

/// The mini player has two homes: over the shell's bar, and at the foot of a
/// page that covers the shell. [M3MiniAtFoot] carries it from the one to the
/// other, over both pages, and this one shows it for as long as it is at home.
class M3MiniOverBar extends StatelessWidget {
  const M3MiniOverBar({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge(
            [AppRouteObserver.instance.isAtRoot, M3MiniAtFoot.shown]),
        child: child,
        builder: (context, child) => Visibility(
          visible: AppRouteObserver.instance.isAtRoot.value &&
              !M3MiniAtFoot.shown.value,
          maintainState: true,
          maintainAnimation: true,
          maintainSize: true,
          child: child!,
        ),
      );
}

/// See [M3MiniOverBar]: comes down from over the bar as a page opens and goes
/// back up to it as the page closes.
class M3MiniAtFoot extends StatefulWidget {
  const M3MiniAtFoot({super.key, required this.child});

  final Widget child;

  /// Whether the mini player is here, on its way included.
  static final ValueNotifier<bool> shown = ValueNotifier(false);

  @override
  State<M3MiniAtFoot> createState() => _M3MiniAtFootState();
}

class _M3MiniAtFootState extends State<M3MiniAtFoot>
    with SingleTickerProviderStateMixin {
  final ValueNotifier<bool> _atRoot = AppRouteObserver.instance.isAtRoot;
  late final M3Spring _y = M3Spring(vsync: this, value: 0)
    ..addListener(_onMove);
  late bool _here = !_atRoot.value;

  @override
  void initState() {
    super.initState();
    _atRoot.addListener(_onRoute);
    _tell(_here);
  }

  /// Not at once: the shell may be building, or on its way out with this.
  static void _tell(bool here) =>
      scheduleMicrotask(() => M3MiniAtFoot.shown.value = here);

  void _onRoute() {
    final leaving = _atRoot.value;
    if (!leaving && !_here) {
      _y.jumpTo(-M3BottomStack.lift);
      M3MiniAtFoot.shown.value = true;
      setState(() => _here = true);
    }
    final target = leaving ? -M3BottomStack.lift : 0.0;
    final motion = M3Motion.of(context);
    if (motion.reduced) {
      _y.jumpTo(target);
    } else {
      _y.animateTo(target, motion.spatialDefault);
    }
    _onMove();
  }

  void _onMove() {
    if (!_here || !_atRoot.value || _y.isAnimating) return;
    M3MiniAtFoot.shown.value = false;
    setState(() => _here = false);
  }

  @override
  void dispose() {
    _atRoot.removeListener(_onRoute);
    _y.dispose();
    _tell(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => !_here
      ? const SizedBox.shrink()
      : ValueListenableBuilder<double>(
          valueListenable: _y,
          child: widget.child,
          builder: (context, y, child) =>
              Transform.translate(offset: Offset(0, y), child: child),
        );
}
