import 'dart:math';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../design/motion/ambient_loop.dart';
import 'explore_tokens.dart';

/// Spinning vinyl disc: circular artwork with center-hole cutout.
/// Spins on a slow linear loop only while [spinning]; otherwise static
/// (no RotationTransition in the tree — cheaper + testable).
///
/// The loop is on the shared ~40 Hz [AmbientLoop], not a repeating
/// AnimationController (on Impeller a running Ticker submits a whole-scene frame
/// on every vsync). 40 Hz is enough here because the rim, the fastest point,
/// moves 2*pi*38 dp / 8 s = 29.8 dp/s at the 76 dp pill size: 0.75 dp per 25 ms
/// step, under the ~2 dp at which stepping becomes visible. A disc much larger
/// or faster than that must go back to the display rate.
class VinylDisc extends StatefulWidget {
  const VinylDisc({
    super.key,
    required this.imageUrl,
    required this.size,
    required this.spinning,
    this.accent,
  });

  final String imageUrl;
  final double size;
  final bool spinning;
  final Color? accent;

  @override
  State<VinylDisc> createState() => _VinylDiscState();
}

class _VinylDiscState extends State<VinylDisc>
    with AmbientLoopStateMixin<VinylDisc> {
  final AmbientLoop _spin = AmbientLoop(period: ExploreTokens.spinDuration);

  @override
  AmbientLoop get ambientLoop => _spin;

  @override
  bool get ambientWanted => widget.spinning;

  @override
  Widget build(BuildContext context) {
    final disc = Container(
      width: widget.size,
      height: widget.size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: Colors.white,
          width: 1.5,
        ),
        boxShadow: [
          if (widget.accent != null)
            BoxShadow(
              color: widget.accent!.withValues(alpha: 0.22),
              blurRadius: 18,
              spreadRadius: 1,
            ),
          const BoxShadow(
            color: Color.fromRGBO(0, 0, 0, 0.12),
            blurRadius: 14,
            offset: Offset(0, 5),
          ),
          const BoxShadow(
            color: Color.fromRGBO(0, 0, 0, 0.04),
            blurRadius: 4,
            offset: Offset(0, 1),
          ),
        ],
      ),
      child: ClipOval(
        child: widget.imageUrl.isNotEmpty
            ? CachedNetworkImage(
                imageUrl: widget.imageUrl,
                fit: BoxFit.cover,
                memCacheWidth: (widget.size * 2).round(),
                fadeInDuration: const Duration(milliseconds: 200),
                errorWidget: (_, __, ___) => const _DiscFallback(),
              )
            : const _DiscFallback(),
      ),
    );
    if (!widget.spinning) return disc;
    return RotationTransition(
        key: const ValueKey('vinyl_spin'), turns: _spin, child: disc);
  }
}

class _DiscFallback extends StatelessWidget {
  const _DiscFallback();

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFFECEEF3),
            Color(0xFFDDE0E8),
          ],
        ),
      ),
      child: const Icon(
        Icons.music_note_rounded,
        size: 26,
        color: Color(0xFF9E9EA7),
      ),
    );
  }
}

/// Active micro-equalizer: 4 bouncing liquid bars. Mounted only while the
/// active row is playing, so the loop never runs idle.
///
/// On the shared ~40 Hz [AmbientLoop]. A bar tip moves at most
/// 10 dp * pi / 0.7 s = 44.9 dp/s (at the kink of |sin|), which is 1.12 dp per
/// 25 ms step, under the ~2 dp at which stepping becomes visible.
class MicroEqualizer extends StatefulWidget {
  const MicroEqualizer({super.key, required this.color, this.barCount = 4});

  final Color color;
  final int barCount;

  @override
  State<MicroEqualizer> createState() => _MicroEqualizerState();
}

class _MicroEqualizerState extends State<MicroEqualizer>
    with AmbientLoopStateMixin<MicroEqualizer> {
  final AmbientLoop _loop = AmbientLoop(period: ExploreTokens.eqLoop);

  @override
  AmbientLoop get ambientLoop => _loop;

  // Mounted only while the row plays, so it always wants to move.
  @override
  bool get ambientWanted => true;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Now playing equalizer',
      child: AnimatedBuilder(
        animation: _loop,
        builder: (context, _) {
          return Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var i = 0; i < widget.barCount; i++)
                Container(
                  key: ValueKey('eq_bar_$i'),
                  width: 3,
                  height: 6 +
                      10 *
                          (sin(pi * (_loop.value + i / widget.barCount)))
                              .abs(),
                  margin: EdgeInsets.only(left: i == 0 ? 0 : 2.5),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(1.5),
                    color: widget.color,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
