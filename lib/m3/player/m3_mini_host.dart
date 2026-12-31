import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/navigation/root_navigator.dart';
import '../components/m3_mini_player.dart';
import '../components/m3_nav_bar.dart';
import '../motion/m3_spring.dart';
import '../tokens/m3_motion.dart';

/// The mini player has two homes: over the shell's bar, and at the foot of a
/// page that covers the shell. [M3MiniAtFoot] carries it from the one to the
/// other, over both pages, and this one shows it for as long as it is at home.
class M3MiniOverBar extends StatelessWidget {
  const M3MiniOverBar({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge(
            [AppRouteObserver.instance.isAtRoot, M3MiniAtFoot.shown]),
        child: child,
        builder: (context, child) => Visibility(
          visible: AppRouteObserver.instance.isAtRoot.value &&
              !M3MiniAtFoot.shown.value,
          maintainState: true,
          maintainAnimation: true,
          maintainSize: true,
          child: child!,
        ),
      );
}

/// See [M3MiniOverBar]: comes down from over the bar as a page opens and goes
/// back up to it as the page closes.
class M3MiniAtFoot extends StatefulWidget {
  const M3MiniAtFoot({super.key, required this.child});

  final Widget child;

  /// Whether the mini player is here, on its way included.
  static final ValueNotifier<bool> shown = ValueNotifier(false);

  /// Whether there is a mini player at all: it then stands on the foot of
  /// every page over the shell, wherever it is just now.
  static final ValueNotifier<bool> present = ValueNotifier(false);
  static int _mounted = 0;

  @override
  State<M3MiniAtFoot> createState() => _M3MiniAtFootState();
}

class _M3MiniAtFootState extends State<M3MiniAtFoot>
    with SingleTickerProviderStateMixin {
  final ValueNotifier<bool> _atRoot = AppRouteObserver.instance.isAtRoot;
  late final M3Spring _y = M3Spring(vsync: this, value: 0)
    ..addListener(_onMove);
  late bool _here = !_atRoot.value;

  @override
  void initState() {
    super.initState();
    _atRoot.addListener(_onRoute);
    _tell(_here);
    _count(1);
  }

  static void _count(int by) {
    M3MiniAtFoot._mounted += by;
    scheduleMicrotask(
        () => M3MiniAtFoot.present.value = M3MiniAtFoot._mounted > 0);
  }

  /// Not at once: the shell may be building, or on its way out with this.
  static void _tell(bool here) =>
      scheduleMicrotask(() => M3MiniAtFoot.shown.value = here);

  void _onRoute() {
    final leaving = _atRoot.value;
    if (!leaving && !_here) {
      _y.jumpTo(-M3BottomStack.lift);
      M3MiniAtFoot.shown.value = true;
      setState(() => _here = true);
    }
    final target = leaving ? -M3BottomStack.lift : 0.0;
    final motion = M3Motion.of(context);
    if (motion.reduced) {
      _y.jumpTo(target);
    } else {
      _y.animateTo(target, motion.spatialDefault);
    }
    _onMove();
  }

  void _onMove() {
    if (!_here || !_atRoot.value || _y.isAnimating) return;
    M3MiniAtFoot.shown.value = false;
    setState(() => _here = false);
  }

  @override
  void dispose() {
    _atRoot.removeListener(_onRoute);
    _y.dispose();
    _tell(false);
    _count(-1);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => !_here
      ? const SizedBox.shrink()
      : ValueListenableBuilder<double>(
          valueListenable: _y,
          child: widget.child,
          builder: (context, y, child) =>
              Transform.translate(offset: Offset(0, y), child: child),
        );
}

/// For a page on the root navigator, which the mini player floats over: adds
/// its height to what the page sees as covered at the foot, so that its end and
/// its floating buttons clear it. Nothing while the keyboard is up, and nothing
/// for a page inside the shell, which the shell pads itself.
///
/// It goes by whether there is a mini player, not by where it is, so the space
/// does not change while a page slides in or out.
class M3ClearOfMini extends StatelessWidget {
  const M3ClearOfMini({super.key, required this.child});

  final Widget child;

  static bool _overShell(BuildContext context) {
    final route = ModalRoute.of(context);
    return route is PageRoute &&
        !route.isFirst &&
        route.navigator == rootNavigatorKey.currentState;
  }

  @override
  Widget build(BuildContext context) {
    // A frame inside a frame: it is counted already.
    if (context.getInheritedWidgetOfExactType<_Cleared>() != null) {
      return child;
    }
    final over = _overShell(context);
    return ValueListenableBuilder<bool>(
      valueListenable: M3MiniAtFoot.present,
      child: _Cleared(child: child),
      builder: (context, present, child) {
        final media = MediaQuery.of(context);
        final extra = over && present && media.viewInsets.bottom == 0
            ? M3MiniPlayer.heightFor(context)
            : 0.0;
        return MediaQuery(
          data: extra == 0
              ? media
              : media.copyWith(
                  padding: media.padding
                      .copyWith(bottom: media.padding.bottom + extra),
                  viewPadding: media.viewPadding
                      .copyWith(bottom: media.viewPadding.bottom + extra)),
          child: child!,
        );
      },
    );
  }
}

class _Cleared extends InheritedWidget {
  const _Cleared({required super.child});

  @override
  bool updateShouldNotify(_Cleared old) => false;
}
