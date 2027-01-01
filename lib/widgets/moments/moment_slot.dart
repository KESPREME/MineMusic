// The card's place near the top of Home, for both looks.
//
// A card never arrives, changes or leaves under the listener's eye unless they
// did it: it is decided before Home is first drawn, and later changes wait
// until the card's place is scrolled past or Home is not being looked at.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:provider/provider.dart';

import '../../core/navigation/root_navigator.dart';
import '../../providers/music_provider.dart';
import '../../services/moments/moment.dart';
import '../../services/moments/moment_copy.dart';
import '../../services/moments/moment_player.dart';
import '../../services/moments/moments_controller.dart';
import '../themed_search_screen.dart';

/// What a card is given to draw.
class MomentCardData {
  const MomentCardData({
    required this.moment,
    required this.busy,
    required this.onAct,
    required this.onDismiss,
  });

  final Moment moment;

  /// The songs are on their way.
  final bool busy;
  final VoidCallback onAct;
  final VoidCallback onDismiss;

  MomentCopy get copy => MomentCopy.of(moment);
}

class MomentSlot extends StatefulWidget {
  const MomentSlot({
    super.key,
    this.controller,
    required this.card,
    required this.fold,
  });

  /// Null: the app's own.
  final MomentsController? controller;

  final Widget Function(BuildContext, MomentCardData) card;

  /// Opens and shuts the card's place in its theme's motion.
  final Widget Function(BuildContext, bool open, Widget card) fold;

  @override
  State<MomentSlot> createState() => _MomentSlotState();
}

class _MomentSlotState extends State<MomentSlot> with WidgetsBindingObserver {
  late final MomentsController _moments =
      widget.controller ?? MomentsController.instance;
  final _place = GlobalKey();

  Moment? _shown;

  /// Put away by the listener and folding shut.
  Moment? _leaving;

  /// A new number rebuilds the fold where it should be, with nothing to watch.
  int _generation = 0;

  Moment? _busy;
  bool _visible = true;
  bool _away = false;

  @override
  void initState() {
    super.initState();
    _shown = _moments.evaluate();
    _moments.addListener(_changed);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Off while another tab, a page or the player is over Home.
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible != _visible) {
      _visible = visible;
      // Opened again, or left: either way what is due takes its place.
      _jump(visible ? _moments.evaluate() : _moments.current);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _moments.removeListener(_changed);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) _away = true;
    if (state == AppLifecycleState.resumed && _away) {
      _away = false;
      if (!_partlyScrolled) setState(() => _jump(_moments.evaluate()));
    }
  }

  _RenderSteadySliver? get _render =>
      _place.currentContext?.findRenderObject() as _RenderSteadySliver?;

  bool get _scrolledPast => _render?.scrolledPast ?? false;

  /// Some of the card is above the top edge and some below it.
  bool get _partlyScrolled => _render?.partlyScrolled ?? false;

  void _jump(Moment? next) {
    if (next == _shown) return;
    _shown = next;
    _leaving = null;
    _generation++;
  }

  void _changed() {
    if (!mounted) return;
    final next = _moments.current;
    final shown = _shown;
    if (next == shown) return;
    final putAway =
        shown != null && (!_moments.enabled || _moments.isDismissed(shown));
    if (putAway) {
      setState(() {
        _shown = null;
        _leaving = shown;
        if (!_visible || _scrolledPast) _generation++;
      });
    } else if (!_visible || _scrolledPast) {
      setState(() => _jump(next));
    }
    // Else it is being looked at: it waits.
  }

  Future<void> _act(Moment moment) async {
    if (_busy != null) return;
    final query = MomentCopy.of(moment).query;
    if (query == null) {
      _moments.year.openYear(context, moment.year);
      return;
    }
    setState(() => _busy = moment);
    final result = await playMomentSongs(
      context.read<MusicProvider>(),
      query,
      stillWanted: () => mounted && !_moments.isDismissed(moment),
    );
    if (!mounted) return;
    setState(() => _busy = null);
    // Nothing to play: the search says why, and can be tried again.
    if (result == MomentPlay.failed) {
      final navigator = mainNavigatorKey.currentState ?? Navigator.of(context);
      navigator.push(MaterialPageRoute<void>(
          builder: (_) => ThemedSearchScreen(initialQuery: query)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final moment = _shown ?? _leaving;
    return _SteadySliver(
      key: _place,
      child: SliverToBoxAdapter(
        child: moment == null
            ? const SizedBox(width: double.infinity)
            : KeyedSubtree(
                key: ValueKey(_generation),
                child: widget.fold(
                  context,
                  _shown != null,
                  widget.card(
                    context,
                    MomentCardData(
                      moment: moment,
                      busy: _busy == moment,
                      onAct: () => _act(moment),
                      onDismiss: () => _moments.dismiss(moment),
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}

/// The card at [shown] of its height, sliding up out of sight.
class MomentFolded extends StatelessWidget {
  const MomentFolded(
      {super.key, required this.shown, required this.open, required this.child});

  final double shown;
  final bool open;
  final Widget child;

  @override
  Widget build(BuildContext context) => ClipRect(
        child: Align(
          alignment: Alignment.bottomCenter,
          heightFactor: shown,
          child: IgnorePointer(ignoring: !open, child: child),
        ),
      );
}

/// A sliver that, when its height changes while it is scrolled past, moves the
/// scroll by as much: what is on screen stays where it is.
class _SteadySliver extends SingleChildRenderObjectWidget {
  const _SteadySliver({super.key, super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderSteadySliver();
}

class _RenderSteadySliver extends RenderProxySliver {
  double? _extent;
  double _scrolled = 0;

  bool get scrolledPast => _scrolled > 0 && _scrolled >= (_extent ?? 0);
  bool get partlyScrolled => _scrolled > 0 && _scrolled < (_extent ?? 0);

  @override
  void performLayout() {
    child!.layout(constraints, parentUsesSize: true);
    final laid = child!.geometry!;
    final before = _extent;
    final extent = laid.scrollExtent;
    _scrolled = constraints.scrollOffset;
    _extent = extent;
    if (before != null &&
        extent != before &&
        _scrolled > 0 &&
        _scrolled >= before) {
      geometry = SliverGeometry(scrollOffsetCorrection: extent - before);
      return;
    }
    geometry = laid;
  }
}
