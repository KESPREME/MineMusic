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
import '../design/tokens/motion.dart';

import '../models/track.dart';
import '../services/transition/transition_engine.dart';
import 'blurred_backdrop.dart';
import 'transition_visual_clock.dart';

/// How long the artwork and the colour take to cross over once the title has switched, ms.
const int mixCrossoverMs = 4000;

/// How far the art and colour crossover has got, 0..1, at [progress] of an overlap that lasts
/// [spanMs] (0 when unknown: it is then taken to run to the end of the mix). Nothing happens
/// before the handoff; from it the crossover takes [mixCrossoverMs], or whatever is left of the
/// overlap when that is shorter (half of it, so never past progress 1). Eased, never overshoots.
double dissolveAt(double progress, [int spanMs = 0]) {
  const handoff = TransitionEngine.handoffAt;
  final window = spanMs > 0 ? (mixCrossoverMs / spanMs).clamp(0.0, 1 - handoff) : 1 - handoff;
  return Curves.easeInOut.transform(((progress - handoff) / window).clamp(0.0, 1.0));
}

/// The mix is running and the session has moved on to the incoming song: what these overlays
/// are for (the outgoing song's art and wash, fading away).
bool _crossing(TransitionUiState s) =>
    s.phase == TransitionPhase.fading && s.handedOff && s.outgoingId != null;

/// [child] at the outgoing song's remaining opacity (1 at the handoff, 0 when the crossover is
/// done), following [progress] frame by frame without rebuilding [child].
class _Dissolve extends StatelessWidget {
  const _Dissolve({required this.progress, required this.spanMs, required this.child});

  final ValueListenable<double> progress;
  final int spanMs;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: progress,
      child: child,
      builder: (context, p, child) =>
          Opacity(opacity: 1.0 - dissolveAt(p, spanMs), child: child),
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
  });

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

/// "Mixing" between the two scrubber times, while a REAL mix (not a plain fade) is running:
/// Apple Music's word, in the slot its audio-quality tag has (this player has no tag there, so the
/// slot is the space between the times).
///
/// Plain text, no container: [style] is the scrubber times' own, so it sits on their line, in
/// their typeface, size, weight and colour, and cannot reach the seek track any more than they do.
/// It takes no layout of its own: put it in a [Positioned.fill] over the time row.
///
/// Motion (Apple-calm, nothing overshoots, no [Opacity] anywhere: the text colour's alpha and a
/// [Transform] carry it):
///  * in: alpha 0 -> 1 and a rise of [mixLabelRisePx] -> 0, [Motion.normal], [Motion.enter];
///  * while the mix runs: a soft highlight sweeps through the letters ([mixLabelSweepMs], then
///    [mixLabelRestMs] of rest), the band at [mixLabelBandBoost] times the text alpha, so it reads
///    as live without blinking. Only this label repaints (a [RepaintBoundary]); the player is not
///    rebuilt per frame. The sweep's ticker is muted with its [TickerMode] (a covered route, a
///    backgrounded app), stopped when the mix ends, and never started under reduced motion;
///  * out: alpha to 0, [Motion.fast], [Motion.exit], no movement;
///  * reduced motion: it appears and disappears.
///
/// Semantics: a live region saying "Mixing" while it shows.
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

/// The highlight's sweep through the letters, and the rest before the next one, ms.
const int mixLabelSweepMs = 1600;
const int mixLabelRestMs = 1400;

/// The highlight band's alpha against the text's own.
const double mixLabelBandBoost = 1.15;

/// Half the width of the highlight band, as a fraction of the label.
const double _bandHalf = 0.28;

class _MixLabelState extends State<MixLabel> with TickerProviderStateMixin {
  late final AnimationController _present =
      AnimationController(vsync: this, duration: Motion.normal, reverseDuration: Motion.fast);
  // The controller runs 1 -> 0 on the way out, so the exit's ease-in is the curve flipped: the
  // alpha lingers, then falls.
  late final CurvedAnimation _eased =
      CurvedAnimation(parent: _present, curve: Motion.enter, reverseCurve: Motion.exit.flipped);
  late final AnimationController _sweep = AnimationController(
      vsync: this, duration: const Duration(milliseconds: mixLabelSweepMs + mixLabelRestMs));

  late final Listenable _repaint = Listenable.merge(<Listenable>[_present, _sweep]);

  bool _show = false;
  bool _reduce = false;

  static bool _shows(TransitionUiState s) => s.phase == TransitionPhase.fading && s.isMix;

  @override
  void initState() {
    super.initState();
    _present.addStatusListener(_onPresent);
    widget.state.addListener(_onState);
    _show = _shows(widget.state.value);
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
    _sweep.dispose();
    super.dispose();
  }

  /// The engine publishes a state every few milliseconds during a mix; only a change of whether
  /// the label shows is of any interest here.
  void _onState() {
    final show = _shows(widget.state.value);
    if (show == _show) return;
    setState(() => _show = show);
    _apply();
  }

  void _apply() {
    if (_show) {
      if (_reduce) {
        _sweep.stop();
        _present.value = 1.0;
      } else if (_present.status != AnimationStatus.completed &&
          _present.status != AnimationStatus.forward) {
        _present.forward();
      }
    } else {
      _sweep.stop();
      if (_reduce) {
        _present.value = 0.0;
      } else if (_present.status != AnimationStatus.dismissed &&
          _present.status != AnimationStatus.reverse) {
        _present.reverse();
      }
    }
  }

  /// The sweep starts once the label has arrived, and only while a mix runs.
  void _onPresent(AnimationStatus status) {
    if (status == AnimationStatus.completed && _show && !_reduce && !_sweep.isAnimating) {
      _sweep.repeat();
    }
    if (status == AnimationStatus.dismissed) _sweep.stop();
    if (status == AnimationStatus.dismissed && mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    if (!_show && _present.isDismissed) return const SizedBox.shrink();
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
                builder: (context, _) => _label(),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _label() {
    final base = widget.style.color ?? Colors.white;
    final rest = base.a;
    final alpha = rest * _eased.value;
    // The rise belongs to arriving; leaving does not move.
    final dy = _present.status == AnimationStatus.reverse
        ? 0.0
        : mixLabelRisePx * (1.0 - _eased.value);
    final Widget text = _sweep.isAnimating
        ? ShaderMask(
            blendMode: BlendMode.srcIn,
            shaderCallback: (bounds) => _band(bounds, base, alpha, _sweep.value),
            child: Text('Mixing',
                key: const ValueKey<String>('mix-label'),
                style: widget.style.copyWith(color: Colors.white)),
          )
        : Text('Mixing',
            key: const ValueKey<String>('mix-label'),
            style: widget.style.copyWith(color: base.withValues(alpha: alpha)));
    return Transform.translate(
      offset: Offset(0, dy),
      child: RepaintBoundary(child: text),
    );
  }

  /// The text's alpha, brightest in a band that travels left to right for [mixLabelSweepMs] and
  /// then waits out the rest of the cycle off the right edge.
  static Shader _band(Rect bounds, Color base, double alpha, double cycle) =>
      mixLabelSweep(base: base, alpha: alpha, cycle: cycle).createShader(bounds);
}

/// The highlight sweep at [cycle] (0..1 across one sweep and its rest) for a label whose own alpha
/// is [alpha]: [base] at [alpha] everywhere but a band at [mixLabelBandBoost] times it. The band
/// enters off the left edge, crosses on an ease-in-out, and for the rest of the cycle is off the
/// right edge, so the label then shows plain.
@visibleForTesting
LinearGradient mixLabelSweep({required Color base, required double alpha, required double cycle}) {
  const sweepShare = mixLabelSweepMs / (mixLabelSweepMs + mixLabelRestMs);
  final t = (cycle / sweepShare).clamp(0.0, 1.0);
  final centre = -_bandHalf + (1.0 + 2 * _bandHalf) * Curves.easeInOut.transform(t);
  double stop(double v) => v.clamp(0.0, 1.0);
  final dim = base.withValues(alpha: alpha);
  final bright = base.withValues(alpha: (alpha * mixLabelBandBoost).clamp(0.0, 1.0));
  return LinearGradient(
    colors: <Color>[dim, bright, dim],
    stops: <double>[stop(centre - _bandHalf), stop(centre), stop(centre + _bandHalf)],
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
