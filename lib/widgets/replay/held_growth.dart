import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Gives its page a growth that only rises. The story's own one starts again
/// for the next page while this one is still fading out, and its chart would
/// fall flat on the way.
class HeldGrowth extends StatefulWidget {
  const HeldGrowth({super.key, required this.follow, required this.builder});

  final Animation<double> follow;
  final Widget Function(BuildContext context, Animation<double> grow) builder;

  @override
  State<HeldGrowth> createState() => _HeldGrowthState();
}

class _HeldGrowthState extends State<HeldGrowth> {
  late _Held _held = _Held(widget.follow);

  @override
  void didUpdateWidget(HeldGrowth old) {
    super.didUpdateWidget(old);
    if (old.follow != widget.follow) _held = _Held(widget.follow);
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _held);
}

class _Held extends Animation<double> with AnimationWithParentMixin<double> {
  _Held(this.parent);

  @override
  final Animation<double> parent;

  double _top = 0;

  @override
  double get value => _top = math.max(_top, parent.value);
}
