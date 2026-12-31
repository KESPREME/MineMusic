import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:palette_generator/palette_generator.dart';
import 'package:provider/provider.dart';

import '../core/morph_freeze.dart';
import '../core/navigation/back_gesture.dart';
import '../core/navigation/root_navigator.dart';
import '../core/perf_trace.dart';
import '../design/tokens/motion.dart';
import '../m3/components/m3_snack.dart';
import '../m3/player/m3_album_scope.dart';
import '../m3/player/m3_flight.dart';
import '../m3/player/m3_mini_bar.dart';
import '../m3/player/m3_mini_host.dart';
import '../m3/player/m3_player_flight.dart';
import '../m3/tokens/m3_motion.dart';
import '../models/track.dart';
import '../providers/mini_player_visibility.dart';
import '../providers/music_provider.dart';
import '../design/glass/chrome_glass.dart';
import '../providers/theme_provider.dart';
import '../screens/themed_now_playing_screen.dart';
import '../theme/glass_tokens.dart';
import '../utils/app_image_cache.dart';
import '../utils/color_utils.dart';
import '../utils/image_quality_utils.dart';
import '../widgets/covered_gate.dart';
import '../widgets/dock_flight.dart';
import '../widgets/edge_scrim.dart';
import '../widgets/fallback_network_image.dart';
import '../widgets/glass_snackbar.dart';
import '../widgets/mini_player.dart';
import 'player_dock.dart';

/// One frame of the slide and the ends it was drawn from.
typedef _Dock = ({
  DockFrame frame,
  Rect pill,
  Rect mini,
  Rect open,
  WidgetBuilder sleeve,
  List<DockText> playerWords,
  List<DockText> miniWords,
  List<DockText> miniControls,
});

/// The mini-pill <-> Now Playing transition.
///
/// ## What this is
///
/// A full-screen player that slides over the page, and - when both ends are on
/// screen - becomes the pill: one sheet shrinks from the screen to the pill's
/// bounds while the artwork, the title and artist and the pill's controls fly to
/// their places on it (`player_dock.dart`, `dock_flight.dart`). Without both ends
/// (pill hidden, a player subroute, reduce motion, a canvas video, Material You)
/// it is the plain translate it always was.
///
/// ## Where the two ends come from
///
/// The pill has two hosts (the nav bar's `bottomAccessory` and the floating
/// fallback here) and the nav bar's copy moves when the bar minimizes. So no
/// rect is assumed: the pill and the player report their render boxes and they
/// are read every frame of a flight, from the previous frame's layout, through
/// every transform above them. A stale rect for one frame is a fraction of a
/// pixel at flight speeds; a guessed one was the old "doubled pill".
///
/// ## What that costs per frame
///
/// The plain slide: one matrix on one cached layer and the alpha of one flat
/// scrim (the page sits outside the animated subtree; the player is hoisted
/// into `AnimatedBuilder.child`). The dock adds a clip on that layer and the
/// repaint of two small render objects: nothing is rebuilt below them, laid out
/// or put under an opacity. The page and the player are never rebuilt for a tick.
///
/// What the dock leaves out, because nothing of it can be seen: the player is not
/// painted once the wash over it is opaque, the page is painted only above the
/// sheet's top edge in the last hair of an opening and not at all from the frame
/// the player lands (CoveredGate.visibleTop), and the deck's glass capsule is
/// drawn flat while the copies fly (LiquidGlassSegmented.flatWhileDocking).
/// `test/player_flight_cost_test.dart` counts the offscreen passes a frame asks for.
class GlobalMusicOverlay extends StatefulWidget {
  final Widget child;

  const GlobalMusicOverlay({super.key, required this.child});

  @override
  State<GlobalMusicOverlay> createState() => _GlobalMusicOverlayState();
}

class _GlobalMusicOverlayState extends State<GlobalMusicOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _panelController = AnimationController(
    vsync: this,
    lowerBound: 0.0,
    upperBound: 1.0,
    value: 0.0,
  );

  /// A release this fast (dp/s) decides the direction by itself; slower, the
  /// finger's position decides (past halfway opens).
  static const double _kFlingVelocity = 400;

  /// Black at the alpha Material's sheet scrim uses
  /// (`onSurface.copy(alpha = 0.32f)`). The reference dims the page; without
  /// this the player never reads as a layer above it.
  static const double _kScrimPeak = 0.32;

  /// Guards [_onRoutesChanged] so a burst of route changes costs one rebuild
  /// instead of one per notification.
  bool _routeSyncScheduled = false;

  /// True while the open player is sitting still on top of the page, so nothing
  /// under it is worth drawing. See [CoveredGate] and [PanelCover].
  late final PanelCover _cover;

  /// Where the opaque player's top edge is while the page is not yet wholly under
  /// it, for the page's paint gate (see [CoveredGate.visibleTop]); null while the
  /// page may show in full.
  final ValueNotifier<double?> _pageTop = ValueNotifier<double?>(null);

  /// Rows kept below the player's top edge, so the page is still there under the
  /// edge's own anti-aliased row.
  static const double _kPageSeam = 2.0;

  /// Where the current flight is headed, or null when at rest.
  ///
  /// This is what makes a mid-flight reversal safe. The previous version tracked
  /// the provider's boolean instead, and flipped it *before* the animation ran,
  /// so an interrupted flight was never re-driven and the card could be left
  /// stranded between the two ends with nothing left to move it.
  double? _desiredTarget;

  /// Discriminates concurrent flights, so a superseded flight's completion
  /// callback cannot clear [_desiredTarget] out from under its replacement.
  int _flight = 0;

  /// Latches which half the panel is in, so the controller's listener only
  /// crosses the threshold once per change.
  ///
  /// Instance state, deliberately: as a `static` this leaked across provider
  /// instances and could leave a freshly built provider permanently believing
  /// the panel was already open, never receiving the update at all.
  bool _pastHalf = false;

  /// Captured in [initState] so [dispose] can detach the intent listener without
  /// reaching for an inherited widget during teardown.
  late final MusicProvider _provider;
  late final StreamSubscription<String> _notices;

  /// Shows the notices of the open Material You player on the player itself.
  final GlobalKey _playerMessenger = GlobalKey();

  late final _PlayerNavigatorObserver _playerNavObserver =
      _PlayerNavigatorObserver(onRoutesChanged: _onRoutesChanged);

  @override
  void initState() {
    super.initState();

    // Held rather than re-resolved: `Provider.of` depends on an inherited
    // widget, and doing that during teardown is not safe. Every use below is
    // either initState or dispose, so one captured reference covers both.
    final provider = Provider.of<MusicProvider>(context, listen: false);
    _provider = provider;
    _notices = provider.notices.listen((message) {
      if (!mounted) return;
      if (context.read<ThemeProvider>().isMaterialYou) {
        // On the open player, not under it.
        final onPlayer = _playerMessenger.currentContext;
        showM3Snack(
            provider.isPlayerExpanded && onPlayer != null ? onPlayer : context,
            message: message);
        return;
      }
      showGlassSnackBar(context, message,
          duration: const Duration(seconds: 3));
    });

    _panelController.addListener(() {
      final pastHalf = _panelController.value > 0.5;
      if (_pastHalf == pastHalf) return;
      _pastHalf = pastHalf;
      // Under a finger nothing is decided yet, and a flight has already told
      // where it is going (see [_animatePanelTo]).
      if (!_dragging && _desiredTarget == null) {
        provider.setPlayerExpanded(pastHalf);
      }
      if (pastHalf) return;
      // Collapsing pops the player's own subroutes, so a queue or lyrics page
      // left open above the player is not still there when it comes back.
      final playerNav = provider.playerNavigatorKey.currentState;
      if (playerNav != null && playerNav.canPop()) {
        playerNav.popUntil((r) => r.isFirst);
      }
      if (provider.hideMiniPlayer) provider.setHideMiniPlayer(false);
    });

    // An explicit listener, because the render-time select below deliberately
    // ignores this one field.
    //
    // `isPlayerExpanded` is the *intent* signal - set by the pill's tap, the
    // deep link, the back handler - and it is what actually opens the player.
    // Deriving it from `didChangeDependencies` only worked while the overlay
    // held a broad provider listen, which fired on every notification. Narrowing
    // that listen (which is what removed the per-tick rebuild) also meant the
    // selected value rarely changed, so the dependency never became dirty and
    // the sync silently stopped running: tapping the pill removed the pill and
    // never brought the player up.
    //
    // Listening for the one field that matters costs one notification per
    // open or close, and cannot be lost to a narrowing of the render listen.
    provider.addListener(_onProviderIntentChanged);

    // Cover/uncover follows the card itself rather than the provider's intent
    // (see [PanelCover]); created here so it is listening from the first frame.
    _cover = PanelCover(_panelController, isFrozen: () => MorphFreeze.enabled);

    // The nav-bar-hosted pill reports its pulls here (see player_dock.dart).
    _dock.onPull = _onDockPull;
    _dock.onPullEnd = _onDockPullEnd;
    _dock.onPullCancel = _onDockPullCancel;

    // The harness parks the flight so a frame can be captured and compared.
    // Applied after the listener so the provider still learns the state.
    final pinned = MorphFreeze.pinned;
    if (pinned != null) {
      _panelController.value = pinned;
    } else if (MorphFreeze.autoOpenMs > 0) {
      // Driven from in here rather than by a tap, so a transition can be
      // measured on a device nobody is touching. See MorphFreeze.autoOpenMs.
      Future<void>.delayed(
        const Duration(milliseconds: MorphFreeze.autoOpenMs),
        () {
          if (mounted) _animatePanelTo(1.0);
        },
      );
    }
  }

  void _onProviderIntentChanged() {
    // A finger on the panel owns it; the provider's intent catches up on
    // release. Without this any unrelated notification mid-drag (a download's
    // progress, a palette) re-ran the sync and pulled the panel out from under
    // the finger.
    if (!mounted || MorphFreeze.enabled || _dragging) return;
    _syncFromProvider(_provider.isPlayerExpanded);
  }

  /// A finger is on the panel (or on the pill pulling it up).
  bool _dragging = false;

  /// Where the panel was going, or resting, when the finger took hold: a drag
  /// the system takes away goes back there.
  double _grabOrigin = 0.0;

  /// The finger's whole trip for this drag, so a tab bar that moves under it
  /// does not change the mapping half way.
  double? _grabTravel;

  /// The system took the finger away, which the drag reports as its end.
  bool _pointerLost = false;

  /// The stretch at the open end of the slide where the sheet covers all below
  /// its top edge, so the page there need not be painted.
  static const double _kDockTail = 0.02;

  @override
  void dispose() {
    // Removed before the controller: the provider outlives this widget, so a
    // listener left attached would keep this State reachable and fire against a
    // disposed controller.
    _provider.removeListener(_onProviderIntentChanged);
    unawaited(_notices.cancel());
    if (_dock.onPull == _onDockPull) {
      _dock.onPull = null;
      _dock.onPullEnd = null;
      _dock.onPullCancel = null;
    }
    _dock.setDocking(false);
    _dock.showDetails(1);
    _remeasure.dispose();
    _cover.dispose();
    _pageTop.dispose();
    _panelController.dispose();
    super.dispose();
  }

  /// Guards [_onRoutesChanged] so a burst of route changes costs one rebuild
  /// instead of one per notification.
  ///
  /// Navigator observers fire inside the navigator's own build/update phase, so
  /// calling `setState` straight from one is "markNeedsBuild during build".
  ///
  /// Beyond the immediate error it corrupted the framework's inactive-element
  /// bookkeeping, which surfaced on a *later*, unrelated rebuild as
  /// `_InactiveElements.remove: _elements.contains(element): is not true` - the
  /// stack pointed at `inflateWidget`, nowhere near the real cause.
  ///
  /// Deferring past the frame is the fix: a route change always animates, so the
  /// callback runs on the very next frame and the overlay is at most one frame
  /// behind, which is imperceptible for a repaint.
  void _onRoutesChanged() {
    if (!mounted || _routeSyncScheduled) return;
    _routeSyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _routeSyncScheduled = false;
      if (!mounted) return;
      setState(() {});
    });
  }

  // --- Gesture ---------------------------------------------------------------

  /// True while the player has a subroute (queue, lyrics) of its own open. The
  /// drag belongs to that subroute then, not to the panel.
  bool get _playerNavHasSubroute {
    final playerNav = Provider.of<MusicProvider>(context, listen: false)
        .playerNavigatorKey
        .currentState;
    // Material You's lyrics and queue are views of the one player page: they can
    // be popped, but a pull still brings the player down.
    if (_isMaterialYou) return _playerNavObserver.pages > 1;
    return playerNav != null && playerNav.canPop();
  }

  bool get _isMaterialYou => context.read<ThemeProvider>().isMaterialYou;

  /// How far the finger goes to open the player: the distance from the top of
  /// the page to the pill, so the sheet's top edge stays under it; the whole
  /// page for the plain slide; in Material You, from the strip that grows.
  double _travel(double pageHeight) {
    if (!_isMaterialYou) return _grabTravel ?? _dockTravel() ?? pageHeight;
    if (MediaQuery.disableAnimationsOf(context)) return pageHeight;
    final strip = M3Flight.instance.rect(M3FlightEnd.mini, M3FlightPart.strip);
    return strip == null || strip.top < pageHeight / 2 ? pageHeight : strip.top;
  }

  /// The top of the pill, when the slide from here ends on it.
  double? _dockTravel() {
    if (_isMaterialYou || MediaQuery.disableAnimationsOf(context)) return null;
    if (_playerNavHasSubroute) return null;
    // Before the player is mounted there is no artwork to ask for yet.
    if (_dock.artRect() == null &&
        (_panelController.value > 0.001 && _lastCardOffset != null ||
            _provider.animatedCanvasEnabled)) {
      return null;
    }
    final pill = _dock.pillRect();
    return pill == null || pill.top < screenHeight / 2 ? null : pill.top;
  }

  /// A finger takes hold of the panel, wherever it is on its way.
  void _grab() {
    if (_playerNavHasSubroute) return;
    _grabOrigin = _desiredTarget ?? (_panelController.value > 0.5 ? 1.0 : 0.0);
    _grabTravel = _dockTravel();
    _pointerLost = false;
    _dragging = true;
    _desiredTarget = null;
    _flight++;
    _panelController.stop();
  }

  void _handleVerticalDragUpdate(DragUpdateDetails details, double pageHeight) {
    if (_playerNavHasSubroute) return;
    if (!_dragging) _grab();
    // Clamped: an unclamped flick could drive the controller past either end,
    // putting the card at a position it has no frame for. Assigning `value`
    // stops any running simulation, so a drag always wins over a flight.
    final delta = (details.primaryDelta ?? 0.0) / _travel(pageHeight);
    //
    // Never quite closed under the finger: a closed player leaves the tree, and
    // the detector that has the finger with it.
    _panelController.value = (_panelController.value - delta).clamp(0.001, 1.0);
  }

  void _handleVerticalDragEnd(DragEndDetails details, double pageHeight) {
    final travel = _travel(pageHeight);
    final lost = _dragging && _pointerLost && !_isMaterialYou;
    _dragging = false;
    _grabTravel = null;
    _pointerLost = false;
    if (_playerNavHasSubroute) return;
    if (lost) return _animatePanelTo(_grabOrigin);
    // The drag runs 1:1, so the finger's velocity converts straight into the
    // controller's units - upward finger, increasing value - and seeds the
    // spring, which continues the gesture instead of restarting it.
    final dpPerSecond = details.primaryVelocity ?? 0.0;
    final velocity = -dpPerSecond / travel;
    final open = dpPerSecond.abs() >= _kFlingVelocity
        ? dpPerSecond < 0
        : _panelController.value > 0.5;
    _animatePanelTo(open ? 1.0 : 0.0, velocity: velocity);
  }

  /// A drag under way that ends without a release goes back where it came from.
  void _handleVerticalDragCancel() {
    if (!_dragging || _isMaterialYou) return;
    _dragging = false;
    _grabTravel = null;
    _animatePanelTo(_grabOrigin);
  }

  // --- Flight ----------------------------------------------------------------

  /// Idempotent: any disagreement between the provider's intent and where the
  /// card actually is gets corrected, whether that is a fresh request, a
  /// reversal, or the tail of an interrupted flight.
  void _syncFromProvider(bool wantExpanded) {
    final target = wantExpanded ? 1.0 : 0.0;
    final inFlight = _desiredTarget;
    if (inFlight != null) {
      // Reversing mid-flight is legitimate and common - open then immediately
      // close - so retarget from wherever the card is now rather than ignoring
      // the request until the current flight lands.
      if ((inFlight > 0.5) != wantExpanded) _animatePanelTo(target);
      return;
    }
    if (_panelController.value != target) _animatePanelTo(target);
  }

  /// [velocity] is the release's, in panel units a second. Without one a flight
  /// already under way hands its own on, so a reversal turns round rather than
  /// stopping dead first.
  void _animatePanelTo(double target, {double? velocity}) {
    if (MorphFreeze.enabled) return;
    if (!_panelController.isAnimating && _panelController.value == target) {
      _desiredTarget = null;
      _provider.setPlayerExpanded(target > 0.5);
      return;
    }
    final label = target > 0.5 ? 'pill-to-player' : 'player-to-pill';
    PerfTrace.mark(label);

    final from = _panelController.value;
    final Simulation simulation;
    if (_isMaterialYou) {
      simulation = _Landing(
          M3Motion.of(context).spatialSlow, from, target, velocity ?? 0.0);
    } else {
      // Read before anything stops the flight under way.
      var v = velocity ??
          (_panelController.isAnimating ? _panelController.velocity : 0.0);
      // A critically damped spring faster than this towards an end crosses it
      // (and, cut off there, stops dead); the same bound keeps a turn-round
      // from running into the other end.
      final rate = math.sqrt(Motion.panelSpring.stiffness / Motion.panelSpring.mass);
      v = v.clamp(-rate * from, rate * (1.0 - from));
      simulation = SpringSimulation(
        Motion.panelSpring,
        from,
        target,
        v,
        // Under half a pixel of the slide, so the last frame lands unseen.
        tolerance: const Tolerance(distance: 0.0002, velocity: 0.01),
      );
    }

    final generation = ++_flight;
    _desiredTarget = target;
    _provider.setPlayerExpanded(target > 0.5);

    _panelController.animateWith(simulation).then((_) {
      // A superseded flight lands here too, so anything below belongs only
      // to the flight that is still current.
      if (!mounted || generation != _flight) return;
      // The spring settles a hair short of its target; pin the exact rest
      // value so "at rest" is a fact and not a tolerance.
      _panelController.value = target;
      _desiredTarget = null;
      PerfTrace.summary(label);
    });
    // The flight is live from here: uncover now, not on its first tick.
    _cover.sync();
  }

  // --- Build -----------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    // Narrow, structural listen.
    //
    // This used to be `Provider.of<MusicProvider>(context)`, which subscribes
    // the overlay to *every* notification the provider makes - including each
    // playback position tick. That rebuilt the page wrapper, the mini player and
    // the whole player card several times a second, during the flight included.
    // Position ticks now cost this widget nothing; only the things that change
    // what is on screen (the track, its extracted palette, and whether a sheet
    // has claimed the pill) rebuild it. The player subtree does its own
    // listening, so nothing inside it lost an update.
    final isGlassTheme = Provider.of<ThemeProvider>(context).isGlassmorphism;
    final gate = context.select<MusicProvider,
        ({Track? track, bool hideMini, PaletteGenerator? palette})>(
      (p) => (
        track: p.currentTrack,
        hideMini: p.hideMiniPlayer,
        // Colours the sheet on its way to the pill.
        palette: isGlassTheme ? p.paletteGenerator : null,
      ),
    );
    // The player's own backdrop, and the pill's glow.
    final tone = ColorUtils.playerBackdrop(gate.palette,
        ColorUtils.getVibrantAccent(gate.palette, const Color(0xFFE89838)));
    final accent = ColorUtils.getVibrantAccent(
        gate.palette, Theme.of(context).colorScheme.primary);
    final tint = ChromeGlassSpec.of(context).lensTint;

    _precacheHeroArtwork(gate.track);
    // No player to stand over the page: nothing of it is covered.
    if (gate.track == null) {
      _pageTop.value = null;
      // Nor a finger on it: its detector has gone, and will not say so.
      _dragging = false;
      _grabTravel = null;
    }

    // Page metrics resolved once per build, outside the animation, so a tick
    // costs a matrix and a multiply rather than a layout pass.
    return PlayerAwarePopScope(
      child: LayoutBuilder(
        builder: (context, page) {
          final pageHeight = page.maxHeight;
          final pageSize = Size(page.maxWidth, pageHeight);
          final player = _buildPlayerNavigator(gate.track);

          return CoveredScope(
            covered: _cover,
            child: Stack(
            children: [
              // The page in its own repaint boundary. Not an optimisation, a
              // requirement: the scrim's alpha changes every frame, and without
              // this that change dirties everything underneath it, so the whole
              // Home feed - every image on screen - was re-rastered on every
              // frame of the flight. Measured 11.9ms of raster per frame and
              // 41 of 41 frames over budget, against 3.45ms and 4 of 35 with
              // it. The page's own raster is content-driven and almost never
              // needs redoing; this is what lets it prove that.
              //
              // Behind a [CoveredGate]: once the player is open and still, the
              // page under its opaque card is neither painted nor animated.
              // Impeller has no raster cache, so "retained" layers still cost a
              // replay per frame; skipping them is the only way they are free.
              CoveredGate(
                covered: _cover,
                visibleTop: _pageTop,
                child: BackGestureScope(
                  covered: () => _provider.isPlayerExpanded,
                  child: RepaintBoundary(child: widget.child),
                ),
              ),

              // The mini pill. Deliberately *outside* the animated subtree and
              // carrying no animation of its own.
              //
              // The old version faded it out on `1 - value*2.2`, which put two
              // failure modes on screen: it was fully gone by 45% of the flight,
              // and on the way back it returned at 45% while the card was still
              // visibly mid-air - the source of the doubled pill and the tint
              // left behind after scrolling. No fade is needed now: the card is
              // opaque and travels over the pill, so the pill is simply covered,
              // and uncovered again the instant the card is off-screen. The
              // resting state is the real widget doing its real job.
              if (gate.track != null)
                _buildMiniPlayer(isGlassTheme),

              // Scrim then card, above the pill so the pill dims with the page.
              if (gate.track != null)
                AnimatedBuilder(
                  animation: Listenable.merge([_panelController, _remeasure]),
                  child: player,
                  builder: (context, playerChild) {
                    final t = _panelController.value;
                    // Absent at rest. At `t == 0` the card's own rect is exactly
                    // the resting pill's, so leaving it mounted meant a second
                    // capsule painted over the first - a blurred wash instead of
                    // the pill's glass, plus a duplicate row.
                    if (t <= 0.0) {
                      _dock.setDocking(false);
                      _dock.showDetails(1);
                      M3Flight.instance.flying = false;
                      _lastCardOffset = null;
                      _pageTop.value = null;
                      return const SizedBox.shrink();
                    }

                    if (!isGlassTheme &&
                        !MediaQuery.disableAnimationsOf(context)) {
                      _dock.setDocking(false);
                      _pageTop.value = _pageTopFor(t, 0, null);
                      return Stack(
                        children: [
                          _buildScrim(t),
                          Positioned.fill(
                            child: M3AlbumScope(
                              child: M3PlayerFlight(t: t, page: playerChild!),
                            ),
                          ),
                        ],
                      );
                    }

                    // Material You with animations off: it fades in its place
                    // instead of sliding over the whole screen.
                    final cardOffset =
                        isGlassTheme ? (1.0 - t) * pageHeight : 0.0;
                    final dock =
                        t < 1.0 && isGlassTheme ? _dockFor(t, pageSize) : null;
                    final frame = dock?.frame;
                    // The real cover, words and controls stand aside only while
                    // the copies fly.
                    _dock.setDocking(dock != null);
                    _dock.controlsInPlace =
                        frame != null && frame.controlsInPlace(dock!.mini);
                    _dock.showDetails(frame == null
                        ? 1
                        : 1 - dockRamp(frame.c, 0, kDockDetailsTo));
                    // Opening onto a pill, the first frame only measures the
                    // player: off the screen, or the plain slide's sliver would
                    // show under the pill and jump up a frame later.
                    final measuring = isGlassTheme &&
                        t < 1.0 &&
                        dock == null &&
                        _lastCardOffset == null &&
                        !MorphFreeze.enabled &&
                        !_provider.animatedCanvasEnabled &&
                        _dockTravel() != null;
                    final drop = frame?.surface.top ??
                        (measuring ? pageHeight : cardOffset);
                    _lastCardOffset = drop;
                    _builtDock = dock;
                    _builtSize = pageSize;
                    if (isGlassTheme && t < 1.0) _watchEnds();
                    _pageTop.value = _pageTopFor(t, drop, frame);

                    return Stack(
                      children: [
                        // Flat scrim, own layer. Only its alpha moves.
                        _buildScrim(t),

                        // The card: one translate (and, docking, one clip) on a
                        // cached layer. The structure never changes between the
                        // plain slide and the dock, so the player's navigator
                        // is never remounted mid-flight. Alpha 1 is free:
                        // Opacity paints straight through at 255.
                        Positioned.fill(
                          // Catches a finger on the sheet once the player under
                          // it has stopped taking touches.
                          child: Listener(
                            onPointerCancel: (_) => _pointerLost = true,
                            child: GestureDetector(
                              excludeFromSemantics: true,
                              onVerticalDragStart: (_) => _grab(),
                              onVerticalDragUpdate: (d) =>
                                  _handleVerticalDragUpdate(d, screenHeight),
                              onVerticalDragEnd: (d) =>
                                  _handleVerticalDragEnd(d, screenHeight),
                              onVerticalDragCancel: _handleVerticalDragCancel,
                              child: Opacity(
                                opacity:
                                    isGlassTheme ? 1.0 : t.clamp(0.0, 1.0),
                                child: DockSurface(
                                  drop: drop,
                                  frame: frame,
                                  pill: dock?.pill,
                                  tone: frame == null
                                      ? tone
                                      : Color.lerp(
                                          tone,
                                          Color.alphaBlend(
                                              const Color(0x59000000), tone),
                                          dockRamp(
                                              frame.c, kDockFadeFrom, 0.85))!,
                                  accent: accent,
                                  tint: tint,
                                  child: RepaintBoundary(
                                    child: isGlassTheme
                                        ? playerChild!
                                        : M3AlbumScope(child: playerChild!),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),

                        // What travels over the sheet (see dock_flight.dart).
                        if (dock != null)
                          Positioned.fill(
                            child: DockFlight(
                              frame: dock.frame,
                              sleeve: dock.sleeve,
                              open: dock.open,
                              mini: dock.mini,
                              pill: dock.pill,
                              playerWords: dock.playerWords,
                              miniWords: dock.miniWords,
                              miniControls: dock.miniControls,
                            ),
                          ),
                      ],
                    );
                  },
                ),
            ],
            ),
          );
        },
      ),
    );
  }

  /// Where the player's opaque top edge is at progress [t], or null when the page
  /// can still show beneath the player.
  ///
  /// Below that edge the page is under an opaque sheet, in the last hair of an
  /// opening and from the frame it lands. The page is not painted there, which is
  /// the frames its glass would be redrawn for nothing; [PanelCover] switches its
  /// tickers off later, once it has been still.
  double? _pageTopFor(double t, double drop, DockFrame? frame) {
    // The harness parks a frame to compare it, page and all.
    if (MorphFreeze.enabled) return null;
    if (t >= 1.0) return 0.0;
    if (frame != null && frame.c <= _kDockTail) {
      return drop + frame.radius + _kPageSeam;
    }
    return null;
  }

  /// The dim over the page.
  ///
  /// Full-screen, not clipped to the band above the card. Clipping it was tried
  /// and is not worth the special case: the blend is one quad, and with the
  /// page repaint-isolated the cost is in the page being re-rastered, not in
  /// the area being blended.
  Widget _buildScrim(double t) => Positioned.fill(
    child: RepaintBoundary(
      child: IgnorePointer(
        child: ColoredBox(
          // Nothing at fully open: the player is opaque, and a full-screen
          // blend under it would be paid every frame for nothing.
          color: Colors.black.withValues(alpha: t >= 1.0 ? 0.0 : _kScrimPeak * t),
        ),
      ),
    ),
  );

  // --- Dock ------------------------------------------------------------------

  final PlayerDock _dock = PlayerDock.instance;

  /// The card's offset in the last built frame: the player's artwork and words
  /// were laid out (and measured) under it, so subtracting it gives the open
  /// position.
  double? _lastCardOffset;

  /// What the last build drew the slide from, for [_watchEnds].
  _Dock? _builtDock;
  Size _builtSize = Size.zero;

  /// Asks the slide to be drawn again from the same place.
  final ValueNotifier<int> _remeasure = ValueNotifier<int>(0);
  bool _watching = false;

  /// A panel held or parked part way gets no ticks, yet an end can change under
  /// it: a new song's words or cover, a rotation. After each frame that has one, the ends
  /// are read again, and the slide is drawn once more if they moved.
  void _watchEnds() {
    if (_watching || _panelController.isAnimating) return;
    _watching = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _watching = false;
      if (!mounted || _panelController.isAnimating) return;
      final t = _panelController.value;
      if (t <= 0.0 || t >= 1.0) return;
      if (_sameEnds(_builtDock, _dockFor(t, _builtSize))) {
        _watchEnds();
      } else {
        _remeasure.value++;
      }
    });
  }

  static bool _sameEnds(_Dock? a, _Dock? b) {
    if (a == null || b == null) return a == b;
    bool same(List<DockText> x, List<DockText> y) {
      if (x.length != y.length) return false;
      for (var i = 0; i < x.length; i++) {
        if (!x[i].sameAs(y[i])) return false;
      }
      return true;
    }

    return dockNear(a.pill, b.pill) &&
        dockNear(a.mini, b.mini) &&
        dockNear(a.open, b.open) &&
        identical(a.sleeve, b.sleeve) &&
        same(a.playerWords, b.playerWords) &&
        same(a.miniWords, b.miniWords) &&
        same(a.miniControls, b.miniControls);
  }

  /// This frame of the slide into the pill, or null for the plain slide: reduce
  /// motion, no pill on screen (hidden), no artwork attached in the player, a
  /// player subroute, or the first frame of an open before the player has been
  /// laid out.
  _Dock? _dockFor(double t, Size screen) {
    if (MediaQuery.disableAnimationsOf(context)) return null;
    if (_playerNavHasSubroute) return null;
    final lastOffset = _lastCardOffset;
    if (lastOffset == null) return null;
    final pill = _dock.pillRect();
    final mini = _dock.miniRect();
    final art = _dock.artRect();
    final sleeve = _dock.sleeve;
    if (pill == null || mini == null || art == null || sleeve == null) return null;
    // Two pills swapping hosts: not this frame.
    if (!pill.inflate(1).contains(mini.center)) return null;
    final back = Offset(0, -lastOffset);
    final open = art.shift(back);
    return (
      frame: dockFrame(
        t: t,
        screen: screen,
        pill: pill,
        mini: mini,
        open: open,
        miniCorner: _dock.miniCorner,
        openCorner: _dock.artCorner,
        softEdge: _dock.artSoftEdge,
      ),
      pill: pill,
      mini: mini,
      open: open,
      sleeve: sleeve,
      playerWords: [
        for (final line in _dock.texts(DockSlot.playerWords)) line.shift(back),
      ],
      miniWords: _dock.texts(DockSlot.miniWords),
      miniControls: _dock.texts(DockSlot.miniControls),
    );
  }

  /// An upward pull on the nav-bar-hosted pill: the player follows the finger
  /// from the bar, the same as a pull on the floating pill.
  void _onDockPull(double dy) {
    if (!mounted || _playerNavHasSubroute) return;
    final h = screenHeight;
    if (_panelController.value <= 0 && dy >= 0) return; // only upward starts one
    if (!_dragging) _grab();
    _panelController.value =
        (_panelController.value - dy / _travel(h)).clamp(0.0, 1.0);
    _cover.sync();
  }

  void _onDockPullEnd(double velocity) {
    if (!mounted || !_dragging) return;
    final travel = _travel(screenHeight);
    _dragging = false;
    _grabTravel = null;
    // As generous as the old fling-to-open on the pill (200 dp/s up opens);
    // otherwise the same flick-or-halfway rule as the player.
    final open = velocity <= -200
        ? true
        : velocity >= _kFlingVelocity
            ? false
            : _panelController.value > 0.5;
    _animatePanelTo(open ? 1.0 : 0.0, velocity: -velocity / travel);
  }

  void _onDockPullCancel() {
    if (!mounted) return;
    _handleVerticalDragCancel();
  }

  /// The player, built once per overlay build and hoisted into
  /// `AnimatedBuilder.child` so a tick never re-runs its build or layout.
  ///
  /// `RepaintBoundary` is deliberately *outside* this, on the transform: the
  /// boundary has to be the animated node's child for its raster to be cached
  /// and then only moved.
  Widget _buildPlayerNavigator(Track? track) {
    if (track == null) return const SizedBox.shrink();
    final musicProvider = Provider.of<MusicProvider>(context, listen: false);

    return GestureDetector(
      // Dragging anywhere on the open player brings it down; while a subroute
      // (queue, lyrics) is open the drag belongs to that subroute instead.
      onVerticalDragStart: (_) => _grab(),
      onVerticalDragUpdate: (d) => _handleVerticalDragUpdate(d, screenHeight),
      onVerticalDragEnd: (d) => _handleVerticalDragEnd(d, screenHeight),
      // The player's own pages are not the app's: this navigator stands beside the
      // app's, and its "nothing to pop" (sent when it is built) reached Android as
      // the last word. Back then left the app instead of closing the player, or
      // going back a page. The shell takes every back (see main.dart).
      child: NotificationListener<NavigationNotification>(
        onNotification: (_) => true,
        child: HeroControllerScope.none(
        child: _ownNotices(
          child: Navigator(
          key: musicProvider.playerNavigatorKey,
          observers: [_playerNavObserver],
          onGenerateRoute: (settings) => MaterialPageRoute(
            builder: (context) => Material(
              elevation: 0,
              color: Colors.transparent,
              child: ThemedNowPlayingScreen(
                track: track,
                onMinimize: () => _animatePanelTo(0.0),
              ),
            ),
          ),
        ),
      ),
      ),
      ),
    );
  }

  /// Notices of the Material You player stay on it; the glass player's go to the
  /// app's messenger.
  Widget _ownNotices({required Widget child}) =>
      context.read<ThemeProvider>().isMaterialYou
          ? ScaffoldMessenger(
              child: KeyedSubtree(key: _playerMessenger, child: child))
          : child;

  Widget _buildMiniPlayer(bool isGlassTheme) {
    final musicProvider = Provider.of<MusicProvider>(context, listen: false);
    final track = musicProvider.currentTrack;
    if (track == null) return const SizedBox.shrink();

    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: CoveredGate(
        covered: _cover,
        visibleTop: _pageTop,
        child: ListenableBuilder(
        listenable: Listenable.merge([
          AppRouteObserver.instance.isAtRoot,
          MiniPlayerVisibility.instance,
        ]),
        builder: (context, _) {
          final isAtRoot = AppRouteObserver.instance.isAtRoot.value;
          // On MainScreen the nav bar hosts the pill as its bottom accessory; a
          // second copy here would be a duplicate pill directly on top of it.
          // Everywhere else - pushed routes with no nav bar - this is the host.
          final bar = MiniPlayerVisibility.instance..follow(musicProvider);
          final showPill = bar.shows(musicProvider);
          // The Material You one comes and goes by itself.
          if (isGlassTheme ? isAtRoot : !showPill) {
            return const SizedBox.shrink();
          }
          if (!isGlassTheme) {
            return const StepAsideForModals(
              child: SafeArea(
                  top: false, child: M3MiniAtFoot(child: M3MiniBar())),
            );
          }

          // Painted above the root navigator, so a sheet or dialog could never
          // cover it: it steps aside while one is open.
          final pill = Material(
            type: MaterialType.transparency,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                GestureDetector(
                  // Horizontal gestures are left to the child by not claiming
                  // them here; only the vertical drag for expansion is claimed.
                  onVerticalDragUpdate: (d) =>
                      _handleVerticalDragUpdate(d, screenHeight),
                  onVerticalDragEnd: (d) =>
                      _handleVerticalDragEnd(d, screenHeight),
                  // The margin the nav bar gives it on the main screen.
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: MiniPlayer(onExpand: () => _animatePanelTo(1.0)),
                  ),
                ),
                // Keeps the pill floating above nav bars on routes that have one.
                const SizedBox(height: GlassTokens.playerBottomInset),
              ],
            ),
          );

          // A pushed page has no shell fade of its own: its content melts into
          // black under the pill and the system buttons here.
          final inset = MediaQuery.paddingOf(context).bottom;
          return StepAsideForModals(
            child: Stack(
              alignment: Alignment.bottomCenter,
              children: [
                BottomEdgeScrim(
                  lead: showPill
                      ? GlassTokens.playerBottomInset + GlassTokens.playerPillHeight + 24 - inset
                      : 16,
                ),
                if (showPill) pill,
              ],
            ),
          );
        },
        ),
      ),
    );
  }

  double get screenHeight => MediaQuery.sizeOf(context).height;

  /// The artwork URL already warmed at hero resolution, so the guard below is a
  /// string compare rather than a repeated download request.
  String? _precachedArtUrl;

  /// Warms the hero-resolution artwork while the player is still closed.
  ///
  /// The pill holds [AppImageCache.thumbnailMemCache] (160) and the player asks
  /// for [AppImageCache.heroMemCache] (800). Those are different cache keys, so
  /// the first frame of the transition was decoding a fresh 800px bitmap - the
  /// one hitch that was guaranteed on every single open, and the reason the
  /// reveal could read as staged rather than instant.
  ///
  /// The provider here comes from [FallbackNetworkImage.providerFor], the one
  /// the player's artwork reads through at the same URL and width, so this
  /// populates the exact [ImageCache] entry that will be read rather than a
  /// near-miss that still has to decode (and, with `maxWidth`, resize on disk).
  ///
  /// Fire and forget, once per URL. Deliberately not evicting the previous
  /// warm on a track change: it shares the [ImageCache] with images that may be
  /// on screen, and evicting by hand can pull one out from under a widget that
  /// is still using it. The LRU bound is the right mechanism for this, not a
  /// manual cache surgery.
  void _precacheHeroArtwork(Track? track) {
    final art = ImageQualityUtils.getHighResArtwork(track?.albumArtUrl);
    // Local files are already decoded from disk at full size and gain nothing.
    if (art.isEmpty || !art.contains('://')) return;
    if (art == _precachedArtUrl) return;
    _precachedArtUrl = art;

    precacheImage(
      FallbackNetworkImage.providerFor(
        art,
        memCacheWidth: AppImageCache.heroMemCache,
      ),
      context,
      // A failure here is not interesting: the player renders its own
      // placeholder, and this is only an optimisation.
    ).then<void>((_) {}, onError: (Object _, StackTrace __) {});
  }
}

class PlayerAwarePopScope extends StatelessWidget {
  final Widget child;

  const PlayerAwarePopScope({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    // Selects one boolean. This widget wraps the entire app, so a broad listen
    // here rebuilt the whole tree on every playback tick - the single most
    // expensive thing in the overlay's old frame budget.
    final isPanelOpen = context.select<MusicProvider, bool>(
      (p) => p.isPlayerExpanded,
    );
    final musicProvider = Provider.of<MusicProvider>(context, listen: false);

    return PopScope(
      canPop: !isPanelOpen,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;

        // Priority 1: the player's own subroute (queue, lyrics) if it has one.
        final playerNav = musicProvider.playerNavigatorKey.currentState;
        if (playerNav != null && playerNav.canPop()) {
          playerNav.pop();
          return;
        }

        // Priority 2: bring the player itself down.
        if (isPanelOpen) musicProvider.setPlayerExpanded(false);
      },
      child: child,
    );
  }
}

class _PlayerNavigatorObserver extends NavigatorObserver {
  final VoidCallback onRoutesChanged;

  _PlayerNavigatorObserver({required this.onRoutesChanged});

  /// Routes in the player's navigator, its own page included.
  int pages = 0;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    // The navigator is built anew each time the player opens.
    pages = previousRoute == null ? 1 : pages + 1;
    onRoutesChanged();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    pages--;
    onRoutesChanged();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didRemove(route, previousRoute);
    pages--;
    onRoutesChanged();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
    onRoutesChanged();
  }
}

/// A spring that is over when it first gets there. The panel cannot go past its
/// ends, so what a lively spring does beyond them would only be seen as a second
/// arrival, and at the closed end as the player coming back.
class _Landing extends Simulation {
  _Landing(SpringDescription spring, this._from, this._target, double velocity)
      : _spring = SpringSimulation(spring, _from, _target, velocity);

  final SpringSimulation _spring;
  final double _from;
  final double _target;

  bool _there(double x) => (x - _target) * (_from - _target) <= 0;

  @override
  double x(double time) {
    final x = _spring.x(time);
    return _there(x) ? _target : x;
  }

  @override
  double dx(double time) => _there(_spring.x(time)) ? 0 : _spring.dx(time);

  @override
  bool isDone(double time) => _there(_spring.x(time)) || _spring.isDone(time);
}
