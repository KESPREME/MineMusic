// lib/widgets/settings/setting_anchor.dart
//
// A setting's place on its page. When a search result leads here, the page
// scrolls the row into view and marks it once in the accent colour.

import 'package:flutter/material.dart';

import '../../design/tokens/motion.dart';

class SettingAnchor extends StatefulWidget {
  SettingAnchor({required this.id, this.marked = false, required this.child})
      : super(key: ValueKey<String>('setting_$id'));

  final String id;

  /// Bring this row into view and mark it, once.
  final bool marked;
  final Widget child;

  @override
  State<SettingAnchor> createState() => SettingAnchorState();
}

class SettingAnchorState extends State<SettingAnchor>
    with SingleTickerProviderStateMixin {
  /// Null for every row that nobody searched for.
  AnimationController? _mark;
  Animation<double>? _route;
  bool _still = false;

  /// How strongly the row is marked right now (0 for an unmarked one).
  double get markStrength => _mark == null ? 0 : _strength(_mark!.value);

  double _strength(double t) {
    if (t <= 0 || t >= 1) return 0;
    if (_still) return 1; // Reduced motion: there, then gone.
    if (t < 0.14) return Motion.enter.transform(t / 0.14);
    if (t < 0.55) return 1;
    return 1 - Motion.standard.transform((t - 0.55) / 0.45);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (!widget.marked || _mark != null) return;
    _mark = AnimationController(vsync: this, duration: Motion.highlight);
    final route = ModalRoute.of(context)?.animation;
    if (route == null || route.isCompleted) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _show());
    } else {
      _route = route..addStatusListener(_routeSettled);
    }
  }

  void _routeSettled(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    _route?.removeStatusListener(_routeSettled);
    _route = null;
    _show();
  }

  void _show() {
    if (!mounted) return;
    Scrollable.ensureVisible(
      context,
      alignment: 0.5,
      duration: _still ? Duration.zero : Motion.page,
      curve: Motion.standard,
    );
    _mark!.forward(from: 0);
  }

  @override
  void dispose() {
    _route?.removeStatusListener(_routeSettled);
    _mark?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mark = _mark;
    if (mark == null) return widget.child;
    return CustomPaint(
      painter: _MarkPainter(
          mark, _strength, Theme.of(context).colorScheme.primary),
      child: widget.child,
    );
  }
}

class _MarkPainter extends CustomPainter {
  _MarkPainter(this.mark, this.strength, this.colour) : super(repaint: mark);

  final Animation<double> mark;
  final double Function(double) strength;
  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    final s = strength(mark.value);
    if (s <= 0) return;
    canvas.drawRect(
        Offset.zero & size, Paint()..color = colour.withValues(alpha: 0.2 * s));
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.colour != colour;
}
