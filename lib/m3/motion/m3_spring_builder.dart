import 'package:flutter/widgets.dart';

import '../tokens/m3_motion.dart';
import 'm3_spring.dart';

/// Springs to [target] whenever it changes, rebuilding only [builder].
///
/// The first build sits on the target. With reduced motion it always does.
class M3SpringBuilder extends StatefulWidget {
  const M3SpringBuilder({
    super.key,
    required this.target,
    this.spring = _spatial,
    required this.builder,
    this.child,
  });

  final double target;

  /// Which spring of the scheme to move on.
  final SpringDescription Function(M3Motion) spring;

  final Widget Function(BuildContext, double, Widget?) builder;

  /// Passed through to [builder], not rebuilt per frame.
  final Widget? child;

  static SpringDescription _spatial(M3Motion motion) => motion.spatialDefault;

  @override
  State<M3SpringBuilder> createState() => _M3SpringBuilderState();
}

class _M3SpringBuilderState extends State<M3SpringBuilder>
    with SingleTickerProviderStateMixin {
  late final M3Spring _spring = M3Spring(vsync: this, value: widget.target);
  late M3Motion _motion;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motion = M3Motion.of(context);
    if (_motion.reduced) _spring.jumpTo(widget.target);
  }

  @override
  void didUpdateWidget(M3SpringBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.target == _spring.target) return;
    if (_motion.reduced) {
      _spring.jumpTo(widget.target);
    } else {
      _spring.animateTo(widget.target, widget.spring(_motion));
    }
  }

  @override
  void dispose() {
    _spring.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<double>(
        valueListenable: _spring,
        builder: widget.builder,
        child: widget.child,
      );
}
