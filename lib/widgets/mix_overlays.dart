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

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import '../design/tokens/motion.dart';
import '../theme/app_font.dart';

import '../models/track.dart';
import '../services/transition/transition_engine.dart';
import 'blurred_backdrop.dart';
import 'transition_glyph.dart';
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

/// "Mixing" under the scrubber, in the middle between the two times, while a REAL mix (not a
/// plain fade) is running: Apple Music's word, in the slot its audio-quality tag has (this
/// player has no tag there, so the slot is the space between the times).
///
/// It takes no layout of its own: put it in a [Positioned.fill] over the time row. It fades with
/// [Motion.fast] and, with reduced motion, simply appears.
class MixBadge extends StatelessWidget {
  const MixBadge({super.key, required this.state});

  final ValueListenable<TransitionUiState> state;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return MixProgressBuilder(
      state: state,
      builder: (context, s, progress) {
        final show = s.phase == TransitionPhase.fading && s.isMix;
        return IgnorePointer(
          // Taller than the line it sits on, without making the line taller.
          child: OverflowBox(
            maxHeight: double.infinity,
            child: AnimatedSwitcher(
              duration: reduce ? Duration.zero : Motion.fast,
              transitionBuilder: (child, anim) =>
                  FadeTransition(opacity: anim, child: child),
              child: show
                  ? Semantics(
                      liveRegion: true,
                      label: 'Mixing',
                      child: Container(
                        key: const ValueKey<String>('mix-badge'),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 9, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                              color: accent.withValues(alpha: 0.4), width: 0.8),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            ValueListenableBuilder<double>(
                              valueListenable: progress,
                              builder: (context, p, _) => CustomPaint(
                                size: const Size.square(14),
                                painter: TransitionGlyphPainter(
                                  Colors.white,
                                  overlap: Curves.easeInOut.transform(p),
                                ),
                              ),
                            ),
                            const SizedBox(width: 5),
                            Text(
                              'Mixing',
                              style: AppFont.style(
                                color: Colors.white.withValues(alpha: 0.9),
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.3,
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  : const SizedBox.shrink(key: ValueKey<String>('no-mix-badge')),
            ),
          ),
        );
      },
    );
  }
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
