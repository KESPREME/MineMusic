/// Who a system back swipe belongs to.
///
/// The framework offers the swipe to every page that is the top of its own
/// navigator, and all that say yes go back. The app has several navigators:
/// a page in the shell stays "current" under a sheet of the root navigator and
/// under the open player, and would leave with them, or instead of them.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Stands around pages that something outside every navigator can cover.
class BackGestureScope extends InheritedWidget {
  const BackGestureScope(
      {super.key, required this.covered, required super.child});

  /// Something lies over the pages now, and back is for that.
  final bool Function() covered;

  @override
  bool updateShouldNotify(BackGestureScope old) => false;
}

/// Whether [route] is what one sees on top, through every navigator it is in.
bool ownsBackGesture(ModalRoute<dynamic> route) {
  if (!route.isCurrent) return false;
  var navigator = route.navigator;
  while (navigator != null) {
    final outer = navigator.context.findAncestorStateOfType<NavigatorState>();
    if (outer == null) return !_covered(navigator.context);
    Route<dynamic>? top;
    outer.popUntil((route) {
      top = route;
      return true;
    });
    if (top is ModalRoute && !_within(navigator.context, top as ModalRoute)) {
      return false;
    }
    navigator = outer;
  }
  return false;
}

/// Any of the scopes above, as each covers the pages for a reason of its own.
bool _covered(BuildContext context) {
  var covered = false;
  context.visitAncestorElements((element) {
    final scope = element.widget;
    covered = scope is BackGestureScope && scope.covered();
    return !covered;
  });
  return covered;
}

bool _within(BuildContext context, ModalRoute<dynamic> route) {
  final page = route.subtreeContext;
  var found = false;
  context.visitAncestorElements((element) {
    found = identical(element, page);
    return !found;
  });
  return found;
}

/// The framework's own page transitions, for [ownsBackGesture] pages only.
class OwnedBackTransitionsBuilder extends PageTransitionsBuilder {
  const OwnedBackTransitionsBuilder(this.inner);

  final PageTransitionsBuilder inner;

  @override
  Duration get transitionDuration => inner.transitionDuration;

  @override
  Duration get reverseTransitionDuration => inner.reverseTransitionDuration;

  @override
  DelegatedTransitionBuilder? get delegatedTransition =>
      inner.delegatedTransition;

  @override
  Widget buildTransitions<T>(
          PageRoute<T> route,
          BuildContext context,
          Animation<double> animation,
          Animation<double> secondaryAnimation,
          Widget child) =>
      _Veto(
        route: route,
        child: Builder(
            builder: (context) => inner.buildTransitions(
                route, context, animation, secondaryAnimation, child)),
      );
}

/// Asked before what is inside it, as it was there first: a page that does not
/// own the swipe says for that moment that it cannot be popped.
class _Veto extends StatefulWidget {
  const _Veto({required this.route, required this.child});

  final ModalRoute<dynamic> route;
  final Widget child;

  @override
  State<_Veto> createState() => _VetoState();
}

class _VetoState extends State<_Veto> with WidgetsBindingObserver {
  final _no = _CannotPop();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) {
    final route = widget.route;
    if (route.isCurrent && !ownsBackGesture(route)) {
      route.registerPopEntry(_no);
      scheduleMicrotask(() => route.unregisterPopEntry(_no));
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _CannotPop implements PopEntry<Object?> {
  @override
  final ValueListenable<bool> canPopNotifier = ValueNotifier(false);

  @override
  void onPopInvoked(bool didPop) {}

  @override
  void onPopInvokedWithResult(bool didPop, Object? result) {}
}
