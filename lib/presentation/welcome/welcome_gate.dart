// lib/presentation/welcome/welcome_gate.dart
//
// Stands in MaterialApp.builder, between the theme and the app. While the
// welcome is due only the welcome is built; once it is gone, only the app.
//
// The welcome has no Navigator above it (it has an Overlay, for sliders and
// tooltips): it cannot push a page or a dialog until onDone has run.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/navigation/back_gesture.dart';
import 'welcome_controller.dart';
import 'welcome_screen.dart';

export 'welcome_controller.dart' show WelcomeController, WelcomeBackHandler;

/// What draws the welcome.
///
/// [onPage] keeps the place across a closed process. [onRevealApp] builds the
/// app underneath; never call it (or [onDone]) during build. [onDone] stores the
/// answer and then removes the welcome.
typedef WelcomePageBuilder = Widget Function(
  BuildContext context, {
  required int initialPage,
  required ValueChanged<int> onPage,
  required Future<void> Function({required bool skipped}) onDone,
  required VoidCallback onRevealApp,
});

Widget _screen(
  BuildContext context, {
  required int initialPage,
  required ValueChanged<int> onPage,
  required Future<void> Function({required bool skipped}) onDone,
  required VoidCallback onRevealApp,
}) =>
    WelcomeScreen(
      initialPage: initialPage,
      onPage: onPage,
      onDone: onDone,
      onRevealApp: onRevealApp,
      fromLaunch: WelcomeGate.maybeOf(context)?.firstRun ?? false,
    );

class WelcomeGate extends StatefulWidget {
  const WelcomeGate({
    super.key,
    this.controller,
    required this.app,
    this.welcome = _screen,
  });

  /// Null: never a welcome.
  final WelcomeController? controller;

  /// [covered] while the welcome lies over the app.
  final Widget Function(BuildContext context, bool covered) app;

  final WelcomePageBuilder welcome;

  /// Null where there is no welcome to see again.
  static WelcomeController? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_WelcomeScope>()
      ?.controller;

  @override
  State<WelcomeGate> createState() => _WelcomeGateState();
}

class _WelcomeGateState extends State<WelcomeGate> {
  /// Moves the running app in and out from under the welcome without remaking it.
  final GlobalKey _app = GlobalKey(debugLabel: 'app under the welcome');

  @override
  void initState() {
    super.initState();
    widget.controller?.addListener(_changed);
    _claimBack();
  }

  @override
  void didUpdateWidget(WelcomeGate old) {
    super.didUpdateWidget(old);
    if (old.controller == widget.controller) return;
    old.controller?.removeListener(_changed);
    widget.controller?.addListener(_changed);
    _claimBack();
  }

  @override
  void dispose() {
    widget.controller?.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    setState(() {});
    _claimBack();
  }

  /// With no navigator to say so, Android would take back for itself and leave.
  void _claimBack() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (widget.controller?.showing ?? false) {
        SystemNavigator.setFrameworkHandlesBack(true);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final covered = controller?.showing ?? false;
    final app = covered && !controller!.prepared
        // A replay keeps the running app; a fresh install has none yet.
        ? (controller.replaying ? _buildApp(covered) : null)
        : _buildApp(covered);
    if (controller == null) return app!;
    return _WelcomeScope(
      controller: controller,
      child: !covered
          ? app!
          : Stack(
              fit: StackFit.expand,
              children: [
                if (app != null)
                  _Under(
                    key: const ValueKey('under_welcome'),
                    shown: controller.revealed,
                    child: app,
                  ),
                KeyedSubtree(
                  key: ValueKey('welcome_${controller.run}'),
                  child: Overlay.wrap(
                    child: Builder(
                      builder: (context) => widget.welcome(
                        context,
                        initialPage: controller.initialPage,
                        onPage: controller.onPage,
                        onDone: controller.done,
                        onRevealApp: controller.reveal,
                      ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _buildApp(bool covered) => KeyedSubtree(
        key: _app,
        child: Builder(builder: (context) => widget.app(context, covered)),
      );
}

/// The app while the welcome is over it: it cannot be touched, read out, focused
/// or swiped back. Not painted or ticked until [shown].
class _Under extends StatelessWidget {
  const _Under({super.key, required this.shown, required this.child});

  final bool shown;
  final Widget child;

  @override
  Widget build(BuildContext context) => Offstage(
        offstage: !shown,
        child: TickerMode(
          enabled: shown,
          child: IgnorePointer(
            child: ExcludeSemantics(
              child: ExcludeFocus(
                child: BackGestureScope(
                  covered: _always,
                  // Its navigator must not tell Android that back is no longer ours.
                  child: NotificationListener<NavigationNotification>(
                    onNotification: (_) => true,
                    child: child,
                  ),
                ),
              ),
            ),
          ),
        ),
      );

  static bool _always() => true;
}

class _WelcomeScope extends InheritedWidget {
  const _WelcomeScope({required this.controller, required super.child});

  final WelcomeController controller;

  @override
  bool updateShouldNotify(_WelcomeScope old) => old.controller != controller;
}

/// For the screen: how system back goes one page back. [onBack] returns false on
/// the first page, and back then leaves the app, or closes a replay.
class WelcomeBack extends StatefulWidget {
  const WelcomeBack({super.key, required this.onBack, required this.child});

  final WelcomeBackHandler onBack;
  final Widget child;

  @override
  State<WelcomeBack> createState() => _WelcomeBackState();
}

class _WelcomeBackState extends State<WelcomeBack> {
  WelcomeController? _controller;

  bool _back() => widget.onBack();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _controller = WelcomeGate.maybeOf(context);
    _controller?.backHandler = _back;
  }

  @override
  void dispose() {
    if (_controller?.backHandler == _back) _controller!.backHandler = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
