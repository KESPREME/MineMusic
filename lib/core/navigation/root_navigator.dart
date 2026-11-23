import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../design/tokens/motion.dart';

/// Root navigator key — lets player-originated actions (options sheet,
/// equalizer, detail screens) push above the global overlay stack.
final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();

/// Main navigator key — hosts detail screens (Artist, Album, Playlist)
/// inside MainScreen so that ThemedNavBar and the mini-player pill remain
/// permanently visible and synchronized with scroll minimization.
final GlobalKey<NavigatorState> mainNavigatorKey = GlobalKey<NavigatorState>();

/// Route observer for the ROOT navigator: whether a full page sits above the
/// shell ([isAtRoot]) and, through [ModalRouteTracker], whether a sheet or
/// dialog is open.
///
/// Only PAGE routes count toward [isAtRoot]. It used to count every route, so a
/// bottom sheet or dialog opened on the root navigator from Home made the app
/// believe it had left MainScreen - and the overlay then drew its floating mini
/// pill (meant for pushed pages with no nav bar) straight on top of the sheet.
class AppRouteObserver extends ModalRouteTracker {
  static final AppRouteObserver instance = AppRouteObserver._();
  AppRouteObserver._();

  final ValueNotifier<bool> isAtRoot = ValueNotifier<bool>(true);
  final Set<Route<dynamic>> _pages = {};

  void _sync() => isAtRoot.value = _pages.isEmpty;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    // The first route is the shell itself.
    if (previousRoute != null && route is PageRoute) _pages.add(route);
    _sync();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    _pages.remove(route);
    _sync();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didRemove(route, previousRoute);
    _pages.remove(route);
    _sync();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
    if (oldRoute != null && _pages.remove(oldRoute) && newRoute is PageRoute) {
      _pages.add(newRoute);
    }
    _sync();
  }
}

/// Tracks sheets, dialogs and menus ([PopupRoute]s) open on a navigator.
///
/// The mini pill and the nav bar are painted ABOVE the navigators that show
/// sheets (the pill in `MaterialApp.builder`, the nav bar over the shell's own
/// navigator), so a modal could never cover them: the pill sat on top of the
/// sign-in sheet, the song options, every dialog. Every navigator that can show
/// a modal gets one of these, and [anyModalOpen] tells the chrome to step aside.
///
/// One instance per navigator (Flutter allows an observer on one navigator
/// only); they share the open set.
class ModalRouteTracker extends NavigatorObserver {
  ModalRouteTracker();

  /// For the shell's nested navigator ([mainNavigatorKey]).
  static final ModalRouteTracker shell = ModalRouteTracker();

  static final Set<Route<dynamic>> _open = {};
  static final ValueNotifier<bool> _anyOpen = ValueNotifier<bool>(false);

  /// True while any tracked navigator shows a sheet, dialog or menu.
  static ValueListenable<bool> get anyModalOpen => _anyOpen;

  static void _update() => _anyOpen.value = _open.isNotEmpty;

  @visibleForTesting
  static void debugReset() {
    _open.clear();
    _update();
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    if (route is PopupRoute) {
      _open.add(route);
      _update();
    }
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    if (_open.remove(route)) _update();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didRemove(route, previousRoute);
    if (_open.remove(route)) _update();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
    if (oldRoute != null && _open.remove(oldRoute)) _update();
    if (newRoute is PopupRoute) {
      _open.add(newRoute);
      _update();
    }
  }
}

/// Tracks PAGES pushed on the shell's nested navigator, so the shell's back
/// handler knows - without rebuilding on every push - whether back should close
/// a page or act on the tab itself.
class ShellPageTracker extends NavigatorObserver {
  ShellPageTracker._();

  static final ShellPageTracker instance = ShellPageTracker._();

  /// True while at least one page sits above the tab content.
  static final ValueNotifier<bool> canPop = ValueNotifier<bool>(false);

  final Set<Route<dynamic>> _pages = {};

  void _sync() => canPop.value = _pages.isNotEmpty;

  @visibleForTesting
  static void debugReset() {
    instance._pages.clear();
    canPop.value = false;
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    if (previousRoute != null && route is PageRoute) _pages.add(route);
    _sync();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    _pages.remove(route);
    _sync();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didRemove(route, previousRoute);
    _pages.remove(route);
    _sync();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
    if (oldRoute != null && _pages.remove(oldRoute) && newRoute is PageRoute) _pages.add(newRoute);
    _sync();
  }
}

/// Slides [child] down and out of the way while a sheet or dialog is open, and
/// back when it closes. Untappable while hidden. Instant under reduce motion.
///
/// Slide only, never a fade: the nav bar and the pill are glass lenses, and a
/// translucent layer above a lens flattens it (CONTEXT invariant 17).
class StepAsideForModals extends StatelessWidget {
  const StepAsideForModals({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final duration = Motion.resolve(context, Motion.normal);
    return ValueListenableBuilder<bool>(
      valueListenable: ModalRouteTracker.anyModalOpen,
      child: child,
      builder: (context, open, child) => IgnorePointer(
        ignoring: open,
        child: TweenAnimationBuilder<double>(
          tween: Tween<double>(end: open ? 1.0 : 0.0),
          duration: duration,
          curve: open ? Motion.exit : Motion.enter,
          builder: (context, progress, child) =>
              SlideOffBottom(progress: progress, child: child!),
          child: child,
        ),
      ),
    );
  }
}

/// Paints [child] shifted down by [progress] of the distance that carries it off
/// the bottom edge of the screen: 0 leaves it in place, 1 puts it entirely below
/// the screen, where it is no longer painted or hit.
///
/// The distance is measured, from the child's top edge to the bottom of the
/// screen, plus [bleed] for what the child paints outside its own box (a
/// shadow, a glow). A multiple of the child's own height only clears the edge
/// for a child that sits on it, and the mini pill floats above the nav bar.
///
/// Translation only: nothing is laid out again and nothing is faded, so a glass
/// lens inside keeps sampling what is behind it all the way down.
class SlideOffBottom extends StatelessWidget {
  const SlideOffBottom({super.key, required this.progress, required this.child});

  /// Logical pixels beyond the screen edge at progress 1.
  static const double bleed = 32;

  final double progress;
  final Widget child;

  @override
  Widget build(BuildContext context) => _SlideOffBottom(
        progress: progress,
        screenHeight: MediaQuery.sizeOf(context).height,
        child: child,
      );
}

class _SlideOffBottom extends SingleChildRenderObjectWidget {
  const _SlideOffBottom({
    required this.progress,
    required this.screenHeight,
    required super.child,
  });

  final double progress;
  final double screenHeight;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderSlideOffBottom(progress: progress, screenHeight: screenHeight);

  @override
  void updateRenderObject(BuildContext context, _RenderSlideOffBottom renderObject) {
    renderObject
      ..progress = progress
      ..screenHeight = screenHeight;
  }
}

class _RenderSlideOffBottom extends RenderProxyBox {
  _RenderSlideOffBottom({required double progress, required double screenHeight})
      : _progress = progress,
        _screenHeight = screenHeight;

  double _progress;
  set progress(double value) {
    if (value == _progress) return;
    _progress = value;
    markNeedsPaint();
    markNeedsSemanticsUpdate();
  }

  double _screenHeight;
  set screenHeight(double value) {
    if (value == _screenHeight) return;
    _screenHeight = value;
    markNeedsPaint();
    markNeedsSemanticsUpdate();
  }

  bool get _hidden => _progress >= 1.0;

  /// Where the child sits now. Measured on each use, so it follows the layout
  /// (a keyboard, a rotation) without this object having to relayout.
  Offset get _shift {
    if (_progress <= 0) return Offset.zero;
    final top = localToGlobal(Offset.zero).dy;
    final distance = math.max(0.0, _screenHeight - top) + SlideOffBottom.bleed;
    return Offset(0, _progress * distance);
  }

  // Like RenderFractionalTranslation: the child has left this box, so the box
  // itself is not tested, only the child where it is drawn.
  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      hitTestChildren(result, position: position);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    if (_hidden) return false;
    return result.addWithPaintOffset(
      offset: _shift,
      position: position,
      hitTest: (result, position) => super.hitTestChildren(result, position: position),
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_hidden) return;
    super.paint(context, offset + _shift);
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    final shift = _shift;
    transform.translateByDouble(shift.dx, shift.dy, 0, 1);
  }
}

/// The root navigator's state, if the app has one up yet.
NavigatorState? get rootNavigatorState => rootNavigatorKey.currentState;

/// Push [page] ABOVE the whole shell - nav bar and mini-player included.
///
/// `Navigator.push(context, ...)` resolves to the NEAREST enclosing navigator,
/// and in this app that is [mainNavigatorKey]: the nested navigator inside
/// MainScreen that deliberately keeps ThemedNavBar and the mini-player pill
/// visible while a detail screen is open. That is exactly right for artist,
/// album and playlist pages, and exactly wrong for anything full-bleed.
///
/// Getting it wrong is invisible until a page has a body that does not paint
/// its own background. A login WebView showed the nav bar, the mini-player and
/// the FAB through the Google sign-in page, because the route was a child of
/// MainScreen rather than a sibling of it.
///
/// So: detail screens keep pushing normally. Full-screen auth, account and
/// settings surfaces go through here.
Future<T?> pushAboveShell<T>(
  BuildContext context,
  Widget page, {
  RouteSettings? settings,
}) {
  final rootContext = rootNavigatorKey.currentContext;
  // MaterialPageRoute is opaque by default and exposes no `opaque` parameter,
  // which is what we want: an opaque route is what keeps the shell out of the
  // new screen's pixels.
  if (rootContext == null) {
    // Before first frame, or after teardown. Falling back to the ambient
    // navigator is better than dropping the navigation entirely.
    return Navigator.of(context).push<T>(
      MaterialPageRoute<T>(builder: (_) => page, settings: settings),
    );
  }
  return Navigator.of(rootContext, rootNavigator: true).push<T>(
    MaterialPageRoute<T>(builder: (_) => page, settings: settings),
  );
}

