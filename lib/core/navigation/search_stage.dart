import 'package:flutter/material.dart';

/// Where the shell's search is drawn: in the overlay above the shell's
/// navigator while it fades in or out, and as a page OF that navigator once it
/// has arrived.
///
/// It used to stay in the overlay. A page opened from a result then slid in
/// UNDER it, so search had to fade out over the arriving page: Home showed in
/// the strip the page had not reached and the results ghosted through it. A
/// page opened by anything but a result (Go to album in a song's sheet) stayed
/// hidden below. As a page of the navigator it is covered, and uncovered, like
/// every other.
///
/// Observes the shell's navigator, so it knows a page covers search whoever
/// pushed it. The screen itself moves by a GlobalKey its owner holds: words,
/// scroll and filter are one State throughout.
class SearchStage extends NavigatorObserver {
  /// True while search is a page of the navigator, not the overlay's.
  final ValueNotifier<bool> settled = ValueNotifier<bool>(false);

  /// True while another page sits on the settled search. Flips when that page
  /// starts to leave, not when it has gone.
  final ValueNotifier<bool> covered = ValueNotifier<bool>(false);

  Route<void>? _page;
  final List<Route<dynamic>> _above = [];

  /// Search is a page and nothing is on it, a sheet or menu included.
  bool get isOnTop => _page?.isCurrent ?? false;

  /// Moves search from the overlay into [navigator], in one frame and without
  /// a transition. [builder] must draw nothing once [settled] is false again.
  /// [onRemoved] is called if something else pops the page (a popUntil).
  void settle(
    NavigatorState navigator,
    WidgetBuilder builder, {
    required VoidCallback onRemoved,
  }) {
    if (settled.value) return;
    final page = _SearchPageRoute(builder);
    _page = page;
    settled.value = true;
    navigator.push(page);
    page.popped.then((_) {
      if (!identical(_page, page)) return;
      _forget();
      onRemoved();
    });
  }

  /// Gives search back to the overlay. Pages above it stay where they are.
  void lift() {
    final page = _page;
    if (page == null) return;
    _forget();
    final navigator = page.navigator;
    if (navigator != null && page.isActive) navigator.removeRoute(page);
  }

  void _forget() {
    _page = null;
    _above.clear();
    covered.value = false;
    settled.value = false;
  }

  void dispose() {
    _page = null;
    settled.dispose();
    covered.dispose();
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (_page == null || identical(route, _page) || route is! PageRoute) return;
    _above.add(route);
    covered.value = true;
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _left(route);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => _left(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final at = oldRoute == null ? -1 : _above.indexOf(oldRoute);
    if (at < 0) return;
    if (newRoute is PageRoute) {
      _above[at] = newRoute;
    } else {
      _left(oldRoute!);
    }
  }

  void _left(Route<dynamic> route) {
    if (_above.remove(route)) covered.value = _above.isNotEmpty;
  }
}

/// Appears and goes at once (the overlay does the fading), but drifts under a
/// page that covers it like any other.
class _SearchPageRoute extends MaterialPageRoute<void> {
  _SearchPageRoute(WidgetBuilder builder)
      // The field in the nav bar has the focus and must keep it.
      : super(builder: builder, requestFocus: false);

  @override
  Duration get transitionDuration => Duration.zero;

  @override
  Duration get reverseTransitionDuration => Duration.zero;
}
