import 'dart:async';

import 'package:flutter/material.dart';

import '../design/tokens/motion.dart';

/// A list row that folds shut before it is taken out, so the rows below slide
/// up to meet it instead of jumping.
class CollapseAway extends StatefulWidget {
  const CollapseAway({super.key, required this.child});

  final Widget child;

  /// Folds the nearest row around [context], then runs [remove]. Runs it at once
  /// when there is no such row or motion is reduced.
  static void remove(BuildContext context, VoidCallback remove) {
    final row = context.findAncestorStateOfType<_CollapseAwayState>();
    if (row == null || Motion.resolve(context, Motion.normal) == Duration.zero) {
      remove();
    } else {
      row._fold(remove);
    }
  }

  @override
  State<CollapseAway> createState() => _CollapseAwayState();
}

class _CollapseAwayState extends State<CollapseAway>
    with SingleTickerProviderStateMixin {
  late final AnimationController _shown = AnimationController(
      vsync: this, duration: Motion.normal, value: 1);
  late final CurvedAnimation _size =
      CurvedAnimation(parent: _shown, curve: Motion.standard);
  VoidCallback? _pending;

  Future<void> _fold(VoidCallback remove) async {
    if (_pending != null) return;
    _pending = remove;
    await _shown.reverse().orCancel.catchError((Object _) {});
    final asked = _pending;
    _pending = null;
    asked?.call();
    // Still here: the row was not the one removed (or nothing was), so it
    // opens again.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _shown.value = 1;
    });
  }

  @override
  void dispose() {
    // Scrolled or navigated away mid-fold: the removal the tap asked for still
    // happens.
    // Not during the unmount itself: the removal notifies the list.
    final remove = _pending;
    _pending = null;
    if (remove != null) scheduleMicrotask(remove);
    _size.dispose();
    _shown.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizeTransition(
        sizeFactor: _size,
        alignment: Alignment.topCenter,
        child: FadeTransition(opacity: _size, child: widget.child),
      );
}
