// lib/widgets/mix_overlays.dart
//
// What the Now Playing screen does while one song is mixing into the next.
//
// THE RULE: the interface moves on the same timeline as the sound. Every number
// here is the engine's own progress (0..1 across the overlap) - the number that
// sets the audio gains - so the picture and the sound cannot drift apart, and a
// pause freezes both.
//
// THE SHAPE: the metadata (title, queue, lyrics) flips once, at the midpoint,
// because text cannot be half of one song. The artwork and the wash behind it
// do NOT: they cross over after it, in about four seconds (Apple Music's own
// timing: the title switches in one step, the art and the colour follow). So at
// the handoff the base layer already shows the incoming song, and what these
// overlays hold is the OUTGOING song's art and wash, covering it at full
// strength at that moment and fading away over the next ~4 s. They stay mounted
// until the mix ends (progress 1), which is why the crossover always finishes
// by then: it takes min(4 s, half the overlap).
//
// With reduced motion there is no crossover: the art changes at the handoff.

import 'package:flutter/foundation.dart' show ValueListenable, visibleForTesting;
import 'package:flutter/material.dart';
import '../design/motion/ambient_loop.dart';
import '../design/tokens/motion.dart';

import '../models/track.dart';
import '../services/transition/transition_engine.dart';
import 'blurred_backdrop.dart';
import 'transition_glyph.dart';
import 'transition_visual_clock.dart';

/// How long the artwork and the colour take to cross over once the title has switched, ms.
const int mixCrossoverMs = 4000;

/// How far the art and colour crossover has got, 0..1, at [progress] of an overlap that lasts
/// [spanMs] (0 when unknown: it is then taken to run to the end of the mix). Nothing happens
/// before the [handoff]; from it the crossover takes [mixCrossoverMs], or whatever is left of the
/// overlap when that is shorter (so never past progress 1). Eased, never overshoots. A theme with
/// a quicker change of its own brings its [crossMs] and [curve].
double dissolveAt(double progress,
    [int spanMs = 0,
    double handoff = TransitionEngine.handoffAt,
    int crossMs = mixCrossoverMs,
    Curve curve = Curves.easeInOut]) {
  final left = 1.0 - handoff;
  if (left <= 0) return progress >= handoff ? 1.0 : 0.0;
  final window = spanMs > 0 ? (crossMs / spanMs).clamp(0.0, left) : left;
  return curve.transform(((progress - handoff) / window).clamp(0.0, 1.0));
}

/// The mix is running and the session has moved on to the incoming song: what these overlays
/// are for (the outgoing song's art and wash, fading away).
bool _crossing(TransitionUiState s) =>
    s.phase == TransitionPhase.fading && s.handedOff && s.outgoingId != null;

/// [child] at the outgoing song's remaining opacity (1 at the handoff, 0 when the crossover is
/// done), following [progress] frame by frame without rebuilding [child].
class _Dissolve extends StatelessWidget {
  const _Dissolve({
    required this.progress,
    required this.spanMs,
    required this.handoff,
    this.crossMs = mixCrossoverMs,
    this.curve = Curves.easeInOut,
    required this.child,
  });

  final ValueListenable<double> progress;
  final int spanMs;
  final double handoff;
  final int crossMs;
  final Curve curve;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: progress,
      child: child,
      builder: (context, p, child) =>
          Opacity(
              opacity: 1.0 - dissolveAt(p, spanMs, handoff, crossMs, curve), child: child),
    );
  }
}

/// The OUTGOING song's artwork, laid over the base layer (which already shows the incoming
/// one) from the handoff and fading away over the next ~4 s.
class MixOutgoingArt extends StatelessWidget {
  const MixOutgoingArt({
    super.key,
    required this.state,
    required this.trackFor,
    required this.buildArt,
    this.crossMs = mixCrossoverMs,
    this.curve = Curves.easeInOut,
  });

  /// See [dissolveAt].
  final int crossMs;
  final Curve curve;

  final ValueListenable<TransitionUiState> state;
  final Track? Function(String id) trackFor;
  final Widget Function(Track track) buildArt;

  @override
  Widget build(BuildContext context) {
    return MixProgressBuilder(
      state: state,
      builder: (context, s, progress) {
        // No crossover with reduced motion: the art changes at the handoff.
        if (!_crossing(s) || MediaQuery.maybeDisableAnimationsOf(context) == true) {
          return const SizedBox.shrink();
        }
        final track = trackFor(s.outgoingId!);
        if (track == null) return const SizedBox.shrink();
        return Positioned.fill(
          child: IgnorePointer(
            child: _Dissolve(
              progress: progress,
              spanMs: s.spanMs,
              handoff: s.handoffProgress,
              crossMs: crossMs,
              curve: curve,
              child: SizedBox.expand(child: buildArt(track)),
            ),
          ),
        );
      },
    );
  }
}

/// The OUTGOING song's blurred wash, fading away over the incoming one's from the handoff.
class MixOutgoingBackdrop extends StatelessWidget {
  const MixOutgoingBackdrop({
    super.key,
    required this.state,
    required this.trackFor,
  });

  final ValueListenable<TransitionUiState> state;
  final Track? Function(String id) trackFor;

  @override
  Widget build(BuildContext context) {
    return MixProgressBuilder(
      state: state,
      builder: (context, s, progress) {
        if (!_crossing(s) || MediaQuery.maybeDisableAnimationsOf(context) == true) {
          return const SizedBox.shrink();
        }
        final track = trackFor(s.outgoingId!);
        final image =
            track == null ? null : backdropArtProvider(track.albumArtUrl);
        if (image == null) return const SizedBox.shrink();
        return Positioned.fill(
          child: IgnorePointer(
            child: _Dissolve(
              progress: progress,
              spanMs: s.spanMs,
              handoff: s.handoffProgress,
              // Its own fade is off: the dissolve IS the progress.
              child: BlurredBackdrop(
                image: image,
                sigma: 60,
                scale: 1.6,
                alignment: Alignment.topCenter,
                fade: Duration.zero,
              ),
            ),
          ),
        );
      },
    );
  }
}

/// "Mixing" between the two scrubber times, while a REAL mix (not a plain fade) is running and the
/// outgoing song can still be heard:
/// Apple Music's word, in the slot its audio-quality tag has (this player has no tag there, so the
/// slot is the space between the times), with the AutoMix glyph (two overlapping waves) before it.
///
/// No container: [style] is the scrubber times' own, so the word sits on their line, in their
/// typeface, size, weight and colour, the glyph is as tall as their digits and the same colour, and
/// the pair cannot reach the seek track any more than the times do. It takes no layout of its
/// own: put it in a [Positioned.fill] over the time row, in a [Stack] that does not clip (the
/// glow reaches [mixLabelGlowMarginY] past the line).
///
/// The glyph's waves slide into each other as the mix progresses (the engine's own progress, read
/// at paint time: nothing rebuilds for it).
///
/// Motion (Apple-calm, nothing overshoots, no [Opacity] anywhere: alpha rides a shader's gradient
/// and a [Transform] carries the rise):
///  * in: alpha 0 -> 1 and a rise of [mixLabelRisePx] -> 0, [Motion.normal], [Motion.enter];
///  * while the mix runs: a soft light band travels left to right through the glyph and then the
///    letters ([mixLabelSweepMs], then [mixLabelRestMs] of rest, ease-in-out), lifting them from
///    their resting alpha to full, and a blurred copy of the same pair, white, sits under it as a
///    halo that is brightest at the band ([mixLabelGlowAlpha]) and fades out over a third of the
///    width behind it, like an echo. Both are one [RepaintBoundary] the size of the label (the
///    halo's blur adds [mixLabelGlowMarginX] and [mixLabelGlowMarginY] around it, and nothing
///    more), so only that boundary repaints; the player is not rebuilt per frame;
///  * the sweep rides the shared [AmbientClock] (invariant 18), not a vsync ticker: about 40
///    steps a second, held only while the mix shows, [TickerMode] is on (a covered route) and
///    motion is not reduced. It starts from the left edge with every mix;
///  * out: alpha to 0, [Motion.fast], [Motion.exit], no movement, no band, no halo;
///  * reduced motion: glyph and word appear and disappear, static, with no halo and no band.
///
/// Semantics: a live region saying "Mixing" while it shows (the glyph and the halo copy are
/// excluded).
class MixLabel extends StatefulWidget {
  const MixLabel({super.key, required this.state, required this.style});

  final ValueListenable<TransitionUiState> state;

  /// The scrubber times' style. Its colour's alpha is the label's resting alpha.
  final TextStyle style;

  @override
  State<MixLabel> createState() => _MixLabelState();
}

/// How far the label rises into place, dp.
const double mixLabelRisePx = 4.0;

/// The light band's sweep through the label, and the rest before the next one, ms.
const int mixLabelSweepMs = 1600;
const int mixLabelRestMs = 1200;

/// The halo's brightest alpha (white, at the band), its blur sigma, and how far past the label its
/// layer reaches on each side, dp: horizontally 3 sigma and a bit, vertically less (the line is
/// short, and the halo must not creep toward the seek track).
const double mixLabelGlowAlpha = 0.45;
const double mixLabelGlowSigma = 3.5;
const double mixLabelGlowMarginX = 12.0;
const double mixLabelGlowMarginY = 8.0;

/// The gap between the glyph and the word, dp.
const double mixLabelGlyphGap = 4.5;

/// Half the width of the light band, as a fraction of the label; and how far the halo trails
/// behind the band and leads ahead of it.
const double _bandHalf = 0.28;
const double _glowTrail = 0.35;
const double _glowLead = 0.06;

/// Where the band's centre is, as a fraction of the label, at the start and the end of a sweep:
/// far enough out that the band, and the halo with its margin, are wholly off the label there.
const double _bandStart = -0.30;
const double _bandEnd = 1.60;

/// The glyph's box: [_glyphWide] times the text's em wide, one em tall. Its ink is then about the
/// height of the digits' cap height.
const double _glyphWide = 1.12;

class _MixLabelState extends State<MixLabel>
    with TickerProviderStateMixin, AmbientLoopStateMixin<MixLabel> {
  late final AnimationController _present =
      AnimationController(vsync: this, duration: Motion.normal, reverseDuration: Motion.fast);
  // The controller runs 1 -> 0 on the way out, so the exit's ease-in is the curve flipped: the
  // alpha lingers, then falls.
  late final CurvedAnimation _eased =
      CurvedAnimation(parent: _present, curve: Motion.enter, reverseCurve: Motion.exit.flipped);

  @override
  late final AmbientLoop ambientLoop =
      AmbientLoop(period: const Duration(milliseconds: mixLabelSweepMs + mixLabelRestMs));

  // The sweep wanted: the label is showing and has arrived (the loop's own gates, TickerMode and
  // reduced motion, are the mixin's).
  @override
  bool get ambientWanted => _show && _present.isCompleted;

  late final Listenable _repaint = Listenable.merge(<Listenable>[_present, ambientLoop]);

  /// The halo's brush: white, blurred. The text's foreground, so the blur is the letters'.
  final Paint _glowPaint = Paint()
    ..color = Colors.white
    ..maskFilter = const MaskFilter.blur(BlurStyle.normal, mixLabelGlowSigma);

  bool _show = false;
  bool _reduce = false;

  /// Where the loop's own clock stood when this mix's sweep began: each mix starts at the left.
  Duration _base = Duration.zero;

  /// The glyph's overlap: the mix's progress, held where it stopped while the label leaves.
  double _lastOverlap = 0.0;

  /// The halo gradient as last painted, for tests.
  LinearGradient? _paintedGlow;

  @override
  void initState() {
    super.initState();
    _present.addStatusListener(_onPresent);
    widget.state.addListener(_onState);
    final s = widget.state.value;
    _show = s.isMixing;
    if (_show) _lastOverlap = s.progress.clamp(0.0, 1.0);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    _apply();
  }

  @override
  void didUpdateWidget(MixLabel old) {
    super.didUpdateWidget(old);
    if (old.state != widget.state) {
      old.state.removeListener(_onState);
      widget.state.addListener(_onState);
      _onState();
    }
  }

  @override
  void dispose() {
    widget.state.removeListener(_onState);
    _present.removeStatusListener(_onPresent);
    _eased.dispose();
    _present.dispose();
    super.dispose(); // the mixin lets go of the ambient clock
  }

  /// The engine publishes a state every few milliseconds during a mix; only a change of whether
  /// the label shows is of any interest here (and the progress, for the glyph, which it reads).
  void _onState() {
    final s = widget.state.value;
    final show = s.isMixing;
    if (show) _lastOverlap = s.progress.clamp(0.0, 1.0);
    if (show == _show) return;
    setState(() => _show = show);
    _apply();
  }

  void _apply() {
    if (_show) {
      if (_reduce) {
        _present.value = 1.0;
      } else if (_present.status != AnimationStatus.completed &&
          _present.status != AnimationStatus.forward) {
        _present.forward();
      }
    } else {
      if (_reduce) {
        _present.value = 0.0;
      } else if (_present.status != AnimationStatus.dismissed &&
          _present.status != AnimationStatus.reverse) {
        _present.reverse();
      }
    }
    syncAmbientLoop();
  }

  /// The sweep starts, from the left, once the label has arrived, and only while a mix runs.
  void _onPresent(AnimationStatus status) {
    if (status == AnimationStatus.completed) _base = ambientLoop.elapsed;
    syncAmbientLoop();
    if (status == AnimationStatus.dismissed && mounted) setState(() {});
  }

  double _overlap() => _lastOverlap;

  /// Where in its sweep-and-rest cycle (0..1) the band is; 0 when the loop does not run, which
  /// puts the band off the left edge: the label shows plain.
  double get _cycle {
    if (!ambientLoop.isActive) return 0.0;
    final period = ambientLoop.period.inMicroseconds;
    return ((ambientLoop.elapsed - _base).inMicroseconds % period) / period;
  }

  double get _rest => widget.style.color?.a ?? 1.0;

  /// The light band's gradient as it is now (for tests).
  @visibleForTesting
  LinearGradient get debugSweep =>
      mixLabelSweep(rest: _rest, presence: _eased.value, cycle: _cycle);

  /// The halo's gradient as last painted, or null when no halo is painted (for tests).
  @visibleForTesting
  LinearGradient? get debugGlow => ambientLoop.isActive ? _paintedGlow : null;

  @override
  Widget build(BuildContext context) {
    if (!_show && _present.isDismissed) return const SizedBox.shrink();
    final style = widget.style;
    final base = style.color ?? Colors.white;
    final scaler = MediaQuery.textScalerOf(context);
    final em = scaler.scale(style.fontSize ?? 14.0);
    // Opaque: the sweep's gradient is the alpha, resting alpha included.
    final solid = style.copyWith(color: base.withValues(alpha: 1.0));
    final animate = !_reduce;

    Widget pair({required bool glow}) => Row(
          key: glow ? null : const ValueKey<String>('mix-label-row'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            SizedBox(
              width: em * _glyphWide,
              height: em,
              child: CustomPaint(
                key: glow ? null : const ValueKey<String>('mix-glyph'),
                size: Size(em * _glyphWide, em),
                painter: TransitionGlyphPainter(
                  glow ? Colors.white : base.withValues(alpha: 1.0),
                  overlapOf: animate ? _overlap : null,
                  repaint: animate ? widget.state : null,
                  blurSigma: glow ? mixLabelGlowSigma : 0.0,
                ),
              ),
            ),
            const SizedBox(width: mixLabelGlyphGap),
            Text(
              'Mixing',
              key: ValueKey<String>(glow ? 'mix-glow' : 'mix-label'),
              style: glow ? solid.copyWith(foreground: _glowPaint) : solid,
            ),
          ],
        );

    final sharp = pair(glow: false);
    final glow = animate ? pair(glow: true) : null;

    return IgnorePointer(
      child: Center(
        // Never wider than the room between the times, whatever the text scale.
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 60),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Semantics(
              liveRegion: _show,
              label: 'Mixing',
              excludeSemantics: true,
              child: AnimatedBuilder(
                animation: _repaint,
                builder: (context, _) => _layer(sharp, glow),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The label as it is this frame: ONE [RepaintBoundary], holding the halo (while the sweep
  /// runs) under the glyph and the word, each masked by its own gradient.
  Widget _layer(Widget sharp, Widget? glow) {
    final presence = _eased.value;
    final cycle = _cycle;
    final sweeping = glow != null && ambientLoop.isActive;
    // The rise belongs to arriving; leaving does not move.
    final dy = _present.status == AnimationStatus.reverse
        ? 0.0
        : mixLabelRisePx * (1.0 - presence);
    final sweep = mixLabelSweep(rest: _rest, presence: presence, cycle: cycle);
    return Transform.translate(
      offset: Offset(0, dy),
      child: RepaintBoundary(
        child: Stack(
          clipBehavior: Clip.none,
          children: <Widget>[
            if (sweeping)
              Positioned(
                key: const ValueKey<String>('mix-glow-layer'),
                left: -mixLabelGlowMarginX,
                right: -mixLabelGlowMarginX,
                top: -mixLabelGlowMarginY,
                bottom: -mixLabelGlowMarginY,
                child: ShaderMask(
                  blendMode: BlendMode.dstIn,
                  shaderCallback: (bounds) {
                    final g = mixLabelGlow(
                      presence: presence,
                      cycle: cycle,
                      labelWidth: bounds.width - 2 * mixLabelGlowMarginX,
                      marginX: mixLabelGlowMarginX,
                    );
                    _paintedGlow = g;
                    return g.createShader(bounds);
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: mixLabelGlowMarginX, vertical: mixLabelGlowMarginY),
                    child: glow,
                  ),
                ),
              ),
            ShaderMask(
              key: const ValueKey<String>('mix-sweep-layer'),
              blendMode: BlendMode.dstIn,
              shaderCallback: sweep.createShader,
              child: sharp,
            ),
          ],
        ),
      ),
    );
  }
}

/// Where the light band's centre is at [cycle] (0..1 across one sweep and its rest), as a
/// fraction of the label's width: off the left edge at 0, across on an ease-in-out for
/// [mixLabelSweepMs], and for the rest of the cycle off the right edge.
@visibleForTesting
double mixLabelBandCentre(double cycle) {
  const sweepShare = mixLabelSweepMs / (mixLabelSweepMs + mixLabelRestMs);
  final t = (cycle / sweepShare).clamp(0.0, 1.0);
  return _bandStart + (_bandEnd - _bandStart) * Curves.easeInOut.transform(t);
}

/// The alpha mask for the glyph and the word at [cycle]: [rest] (the times' own alpha) times
/// [presence] (the arrival or exit) everywhere but in a band, where it is [presence] itself, full
/// alpha. Applied with [BlendMode.dstIn] to the label drawn opaque. The band is off the label at
/// both ends of the cycle, so there it shows plain.
@visibleForTesting
LinearGradient mixLabelSweep({
  required double rest,
  required double presence,
  required double cycle,
}) {
  final c = mixLabelBandCentre(cycle);
  double stop(double v) => v.clamp(0.0, 1.0);
  final dim = Colors.white.withValues(alpha: (rest * presence).clamp(0.0, 1.0));
  final bright = Colors.white.withValues(alpha: presence.clamp(0.0, 1.0));
  return LinearGradient(
    colors: <Color>[dim, bright, dim],
    stops: <double>[stop(c - _bandHalf), stop(c), stop(c + _bandHalf)],
  );
}

/// The alpha mask for the halo's blurred copy at [cycle]: nothing ahead of the band (bar a
/// [_glowLead] of softness), [mixLabelGlowAlpha] times [presence] at its centre, and fading out
/// linearly over [_glowTrail] of the label behind it. The copy's box is the label plus [marginX]
/// each side, [labelWidth] being the label's own width, so the gradient is laid out in that box.
@visibleForTesting
LinearGradient mixLabelGlow({
  required double presence,
  required double cycle,
  required double labelWidth,
  required double marginX,
}) {
  final c = mixLabelBandCentre(cycle);
  double stop(double f) =>
      ((marginX + f * labelWidth) / (labelWidth + 2 * marginX)).clamp(0.0, 1.0);
  final none = Colors.white.withValues(alpha: 0.0);
  final peak = Colors.white.withValues(alpha: (mixLabelGlowAlpha * presence).clamp(0.0, 1.0));
  return LinearGradient(
    colors: <Color>[none, peak, none],
    stops: <double>[stop(c - _glowTrail), stop(c), stop(c + _glowLead)],
  );
}

/// Shows [value], but when it jumps by more than [threshold] in one update
/// (the scrubber when the session moves to the incoming song's position)
/// glides there instead of snapping. Ordinary movement - a position creeping
/// forward - passes through untouched.
class JumpSmoother extends StatefulWidget {
  const JumpSmoother({
    super.key,
    required this.value,
    required this.builder,
    this.enabled = true,
    this.threshold = 0.2,
    this.duration = const Duration(milliseconds: 380),
  });

  final double value;
  final Widget Function(BuildContext context, double smoothed) builder;

  /// False while the listener is dragging: their finger is the animation.
  final bool enabled;
  final double threshold;
  final Duration duration;

  @override
  State<JumpSmoother> createState() => _JumpSmootherState();
}

class _JumpSmootherState extends State<JumpSmoother>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller =
      AnimationController(vsync: this, duration: widget.duration);
  late double _from = widget.value;
  late double _to = widget.value;

  double get _shown => _controller.isAnimating
      ? _from + (_to - _from) * Curves.easeOutCubic.transform(_controller.value)
      : _to;

  @override
  void didUpdateWidget(covariant JumpSmoother old) {
    super.didUpdateWidget(old);
    final target = widget.value;
    if (!widget.enabled || MediaQuery.of(context).disableAnimations) {
      _controller.stop();
      _to = target;
      return;
    }
    if (_controller.isAnimating) {
      // Retarget from where the glide has got to, so a second jump (or the
      // position creeping on) bends the motion instead of restarting it.
      if ((target - _to).abs() > 1e-6) {
        _from = _shown;
        _to = target;
        _controller.forward(from: 0);
      }
      return;
    }
    if ((target - _to).abs() > widget.threshold) {
      _from = _to;
      _to = target;
      _controller.forward(from: 0);
    } else {
      _to = target;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) => widget.builder(context, _shown),
    );
  }
}
