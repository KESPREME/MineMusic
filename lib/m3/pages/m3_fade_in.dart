import 'package:flutter/material.dart';

import '../motion/m3_spring.dart';
import '../tokens/m3_motion.dart';

/// Fades in once as it arrives, by opacity alone.
class M3FadeIn extends StatefulWidget {
  const M3FadeIn({super.key, required this.child}) : sliver = false;

  const M3FadeIn.sliver({super.key, required this.child}) : sliver = true;

  final Widget child;
  final bool sliver;

  @override
  State<M3FadeIn> createState() => _M3FadeInState();
}

class _M3FadeInState extends State<M3FadeIn>
    with SingleTickerProviderStateMixin {
  M3Spring? _in;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final motion = M3Motion.of(context);
    if (_in == null) {
      _in = M3Spring(vsync: this, value: motion.reduced ? 1 : 0);
      if (!motion.reduced) _in!.animateTo(1, motion.effectsDefault);
    } else if (motion.reduced) {
      _in!.jumpTo(1);
    }
  }

  @override
  void dispose() {
    _in?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<double>(
        valueListenable: _in!,
        child: widget.child,
        builder: (context, v, child) => widget.sliver
            ? SliverOpacity(opacity: v.clamp(0.0, 1.0), sliver: child)
            : Opacity(opacity: v.clamp(0.0, 1.0), child: child),
      );
}
