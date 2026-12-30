import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../motion/m3_spring.dart';
import '../tokens/m3_motion.dart';

extension M3SpringDrive on M3Spring {
  /// Heads for [target]. With reduced motion a spatial spring is there at
  /// once; an effects spring still fades.
  void drive(double target, SpringDescription spring, M3Motion motion) {
    if (motion.reduced && spring is M3SpatialSpring) {
      jumpTo(target);
    } else if (target != this.target) {
      animateTo(target, spring);
    }
  }
}

/// A spring towards [target] for painters to listen to. Unlike
/// M3SpringBuilder nothing is rebuilt while it moves.
class M3SpringValue extends StatefulWidget {
  const M3SpringValue({
    super.key,
    required this.target,
    required this.spring,
    required this.builder,
  });

  final double target;
  final SpringDescription Function(M3Motion) spring;
  final Widget Function(BuildContext, ValueListenable<double>) builder;

  @override
  State<M3SpringValue> createState() => _M3SpringValueState();
}

class _M3SpringValueState extends State<M3SpringValue>
    with SingleTickerProviderStateMixin {
  late final M3Spring _value = M3Spring(vsync: this, value: widget.target);

  void _drive() {
    final motion = M3Motion.of(context);
    _value.drive(widget.target, widget.spring(motion), motion);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _drive();
  }

  @override
  void didUpdateWidget(M3SpringValue oldWidget) {
    super.didUpdateWidget(oldWidget);
    _drive();
  }

  @override
  void dispose() {
    _value.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _value);
}
