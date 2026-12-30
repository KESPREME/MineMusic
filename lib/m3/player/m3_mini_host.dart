import 'package:flutter/material.dart';

import '../../core/navigation/root_navigator.dart';
import '../components/m3_nav_bar.dart';
import '../motion/m3_spring_builder.dart';

/// The mini player has two homes: over the shell's bar, and at the foot of a
/// page that covers the shell. One shows at a time, and it goes from the one
/// place to the other instead of being in both.
class M3MiniOverBar extends StatelessWidget {
  const M3MiniOverBar({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
        valueListenable: AppRouteObserver.instance.isAtRoot,
        child: child,
        builder: (context, here, child) => Visibility(
          visible: here,
          maintainState: true,
          maintainAnimation: true,
          maintainSize: true,
          child: M3SpringBuilder(
            target: here ? 0 : M3BottomStack.lift,
            child: child,
            builder: (context, y, child) =>
                Transform.translate(offset: Offset(0, y), child: child),
          ),
        ),
      );
}

/// See [M3MiniOverBar]: comes down from over the bar as the page opens.
class M3MiniAtFoot extends StatefulWidget {
  const M3MiniAtFoot({super.key, required this.child});

  final Widget child;

  @override
  State<M3MiniAtFoot> createState() => _M3MiniAtFootState();
}

class _M3MiniAtFootState extends State<M3MiniAtFoot> {
  double _y = -M3BottomStack.lift;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _y = 0);
    });
  }

  @override
  Widget build(BuildContext context) => M3SpringBuilder(
        target: _y,
        child: widget.child,
        builder: (context, y, child) =>
            Transform.translate(offset: Offset(0, y), child: child),
      );
}
