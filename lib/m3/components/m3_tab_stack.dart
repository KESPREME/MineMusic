import 'package:flutter/material.dart';

import '../motion/m3_spring.dart';
import '../tokens/m3_motion.dart';

/// Every tab kept alive, one shown. The one chosen fades up from a touch
/// smaller; the one left is gone at once, as in a fade through.
class M3TabStack extends StatefulWidget {
  const M3TabStack({super.key, required this.index, required this.children});

  final int index;
  final List<Widget> children;

  @override
  State<M3TabStack> createState() => _M3TabStackState();
}

class _M3TabStackState extends State<M3TabStack>
    with SingleTickerProviderStateMixin {
  late final M3Spring _shown = M3Spring(vsync: this, value: 1);

  @override
  void didUpdateWidget(M3TabStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.index == oldWidget.index) return;
    final motion = M3Motion.of(context);
    if (motion.reduced) {
      _shown.jumpTo(1);
    } else {
      _shown
        ..jumpTo(0)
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
        builder: (context, t, child) {
          final shown = t.clamp(0.0, 1.0);
          return Opacity(
            opacity: shown,
            child: Transform.scale(scale: .97 + .03 * shown, child: child),
          );
        },
      );
}
