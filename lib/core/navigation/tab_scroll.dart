// What a tap on the tab already shown needs: what that tab scrolls, and a way
// to tell the tap from a drag along the bar.

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../design/tokens/motion.dart';

/// The vertical lists of one tab, noted as they scroll, so that they can be
/// sent back to their top. A page need not know of it.
class TabScroll {
  final Set<ScrollableState> _seen = {};

  Widget watch(Widget tab) => NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          // The page's own list, not a shelf or a list inside one.
          if (notification.depth != 0 ||
              notification.metrics.axis != Axis.vertical) {
            return false;
          }
          final scrollable = notification.context
              ?.findAncestorStateOfType<ScrollableState>();
          if (scrollable != null) _seen.add(scrollable);
          return false;
        },
        child: tab,
      );

  /// At once when [context] asks for less motion.
  void toTop(BuildContext context) {
    final duration = Motion.resolve(context, Motion.emphasized);
    // A sub-page that has gone took its list with it.
    _seen.removeWhere((scrollable) => !scrollable.mounted);
    for (final scrollable in _seen) {
      final position = scrollable.position;
      if (!position.hasContentDimensions ||
          position.pixels <= position.minScrollExtent) {
        continue;
      }
      if (duration == Duration.zero) {
        position.jumpTo(position.minScrollExtent);
      } else {
        unawaited(position.animateTo(position.minScrollExtent,
            duration: duration, curve: Motion.standard));
      }
    }
  }
}

/// The glass bar says which tab as soon as a finger rests on it, which may be
/// the start of a drag along the bar. [run] waits for the finger to lift where
/// it came down.
class BarTap {
  Offset? _down;
  bool _moved = false;
  VoidCallback? _waiting;

  Widget watch(Widget bar) => Listener(
        onPointerDown: (event) {
          _down = event.position;
          _moved = false;
          _waiting = null;
        },
        onPointerMove: (event) {
          final down = _down;
          if (down != null && (event.position - down).distance > kTouchSlop) {
            _moved = true;
            _waiting = null;
          }
        },
        onPointerUp: (_) => _lift(),
        onPointerCancel: (_) {
          _waiting = null;
          _lift();
        },
        child: bar,
      );

  void _lift() {
    _down = null;
    final waiting = _waiting;
    _waiting = null;
    waiting?.call();
    // A drag says where it ended just after this.
    scheduleMicrotask(() => _moved = false);
  }

  void run(VoidCallback tap) {
    if (_moved) return;
    if (_down == null) {
      tap();
    } else {
      _waiting = tap;
    }
  }
}
