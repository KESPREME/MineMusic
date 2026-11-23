import 'package:flutter/widgets.dart';

/// Reports when the search overlay has finished coming in.
///
/// The embedded search overlay is opaque once it has slid in, so the tab pages
/// under it are worth neither painting nor ticking (see `CoveredGate`). An
/// `AnimatedSwitcher` has no completion callback, so this sits in its
/// `transitionBuilder` and listens to the animation it is handed.
///
/// Only the finish is reported. The overlay starting to leave is decided by
/// whoever starts it, in the same frame: the switcher reverses its outgoing
/// child during build, where this widget could not notify a gate elsewhere in
/// the tree.
class SearchRevealProbe extends StatefulWidget {
  const SearchRevealProbe({
    super.key,
    required this.animation,
    required this.onRevealed,
    required this.child,
  });

  final Animation<double> animation;

  /// Called each time [animation] completes. Never from a build.
  final VoidCallback onRevealed;
  final Widget child;

  @override
  State<SearchRevealProbe> createState() => _SearchRevealProbeState();
}

class _SearchRevealProbeState extends State<SearchRevealProbe> {
  @override
  void initState() {
    super.initState();
    widget.animation.addStatusListener(_onStatus);
  }

  @override
  void didUpdateWidget(SearchRevealProbe oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation) {
      oldWidget.animation.removeStatusListener(_onStatus);
      widget.animation.addStatusListener(_onStatus);
    }
  }

  @override
  void dispose() {
    widget.animation.removeStatusListener(_onStatus);
    super.dispose();
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) widget.onRevealed();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
