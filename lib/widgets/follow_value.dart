// lib/widgets/follow_value.dart
//
// One row following one number out of a ticking source: it rebuilds only when
// its own number changes, not on every tick.

import 'package:flutter/widgets.dart';

class FollowValue<T> extends StatefulWidget {
  const FollowValue({
    super.key,
    required this.listenable,
    required this.value,
    required this.builder,
  });

  final Listenable listenable;
  final T Function() value;
  final Widget Function(BuildContext context, T value) builder;

  @override
  State<FollowValue<T>> createState() => _FollowValueState<T>();
}

class _FollowValueState<T> extends State<FollowValue<T>> {
  late T _shown;

  @override
  void initState() {
    super.initState();
    widget.listenable.addListener(_tick);
  }

  @override
  void didUpdateWidget(FollowValue<T> old) {
    super.didUpdateWidget(old);
    if (old.listenable == widget.listenable) return;
    old.listenable.removeListener(_tick);
    widget.listenable.addListener(_tick);
  }

  @override
  void dispose() {
    widget.listenable.removeListener(_tick);
    super.dispose();
  }

  void _tick() {
    if (widget.value() != _shown) setState(() {});
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, _shown = widget.value());
}
