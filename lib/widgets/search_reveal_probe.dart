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

/// Drops a search cover that the glass overlay earned, once Material You is on.
///
/// Only the glass search overlay is known to be opaque (the probe above is not
/// installed for Material You). If the variant is switched while the glass
/// overlay is up (search header, avatar, Settings, toggle, back), [cover] would
/// stay on and keep the tab pages unpainted behind a page that may be
/// translucent. Call from `build` while Material You is on. The reset is
/// deferred to after the frame: a notifier must not change during a build.
void dropSearchCoverForMaterialYou(
  BuildContext context,
  ValueNotifier<bool> cover,
) {
  if (!cover.value) return;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (context.mounted) cover.value = false;
  });
}
