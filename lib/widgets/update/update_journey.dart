// lib/widgets/update/update_journey.dart
//
// The glass parts under the hero, shared by the Software Update screen and the
// prompt sheet:
//
//   * [UpdateHeadline]     - the words. Its height is held, so a change of state
//     never moves what is below it, and while downloading only it rebuilds.
//   * [UpdateJourneySlot]  - "1.0.4 -> 1.1.0" and the rail Download, Verify,
//     Install. With no update on the way, the same room says when it last
//     looked.

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../design/tokens/motion.dart';
import '../../services/app_platform.dart';
import '../../services/update/update_models.dart';
import '../../theme/app_font.dart';
import 'update_copy.dart' show UpdateTone;
import 'update_hero.dart';
import 'update_view.dart';

class UpdateHeadline extends StatelessWidget {
  const UpdateHeadline({
    super.key,
    required this.source,
    required this.words,
    this.titleSize = 24,
    this.lines = 3,
  });

  /// The updater; [words] is read again each time it speaks.
  final Listenable source;
  final UpdateWords Function() words;
  final double titleSize;

  /// The lines under the title that room is held for.
  final int lines;

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context);
    // A title, the lines under it and a quieter one.
    final room = scale.scale(titleSize) * 1.25 +
        6 +
        scale.scale(14.5) * 1.4 * (lines - 1) +
        4 +
        scale.scale(13) * 1.4;

    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: room, minWidth: double.infinity),
      child: UpdateSelector<UpdateWords>(
        listenable: source,
        select: words,
        builder: (context, w, _) => AnimatedSwitcher(
          duration: Motion.resolve(context, Motion.emphasized),
          switchInCurve: Motion.enter,
          switchOutCurve: Motion.exit,
          layoutBuilder: (current, previous) => Stack(
            alignment: Alignment.topCenter,
            children: [...previous, if (current != null) current],
          ),
          // Keyed by the title: the numbers under it change in place.
          child: Column(
            key: ValueKey(w.title),
            children: [
              Text(w.title,
                  textAlign: TextAlign.center,
                  style: AppFont.style(
                      color: Colors.white,
                      fontSize: titleSize,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.5,
                      height: 1.25)),
              const SizedBox(height: 6),
              Text(w.subtitle,
                  textAlign: TextAlign.center,
                  style: _numbers(AppFont.style(
                      color: Colors.white.withValues(alpha: 0.72),
                      fontSize: 14.5,
                      height: 1.4))),
              if (w.detail != null && w.detail!.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(w.detail!,
                    textAlign: TextAlign.center,
                    style: _numbers(AppFont.style(
                        color: Colors.white.withValues(alpha: 0.54),
                        fontSize: 13,
                        height: 1.4))),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// Digits of one width, so a running figure does not shake.
  static TextStyle _numbers(TextStyle s) =>
      s.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
}

class UpdateJourneySlot extends StatelessWidget {
  const UpdateJourneySlot({
    super.key,
    required this.state,
    required this.installed,
    required this.now,
    required this.progress,
    required this.accent,
  });

  final UpdateState state;
  final AppInfo installed;
  final DateTime now;
  final ValueListenable<double> progress;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final rail = updateRail(state);
    final versions = updateVersions(state.release, installed);
    final standing = updateStandingLine(state, installed, now);
    final scale = MediaQuery.textScalerOf(context);
    final room = scale.scale(14) * 1.4 + 14 + 4 + 8 + scale.scale(12) * 1.4;

    final Widget child;
    if (rail != null) {
      child = Column(
        key: const ValueKey('update_journey'),
        mainAxisSize: MainAxisSize.min,
        children: [
          if (versions != null) ...[
            _Versions(from: versions.from, to: versions.to, accent: accent),
            const SizedBox(height: 14),
          ],
          _Rail(
            steps: rail,
            progress: progress,
            downloading: state.status == UpdateStatus.downloading ||
                state.failedDuring == UpdateStatus.downloading,
            // Nothing is coming in: the bar rests with the ring.
            accent: state.reconnecting
                ? updateTint(
                    UpdateLook.reconnecting, UpdateTone.neutral, accent)
                : accent,
          ),
        ],
      );
    } else if (standing != null && standing.isNotEmpty) {
      child = _Standing(key: const ValueKey('update_standing'), text: standing);
    } else {
      child = const SizedBox.shrink();
    }

    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: room, minWidth: double.infinity),
      child: Center(
        heightFactor: 1,
        child: AnimatedSwitcher(
          duration: Motion.resolve(context, Motion.emphasized),
          switchInCurve: Motion.enter,
          switchOutCurve: Motion.exit,
          child: child,
        ),
      ),
    );
  }
}

class _Versions extends StatelessWidget {
  const _Versions(
      {required this.from, required this.to, required this.accent});

  final String from;
  final String to;
  final Color accent;

  @override
  Widget build(BuildContext context) => Semantics(
        label: '$from to $to',
        excludeSemantics: true,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(from,
                  style: AppFont.style(
                      color: Colors.white.withValues(alpha: 0.54),
                      fontSize: 14,
                      fontWeight: FontWeight.w600)),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Icon(Icons.arrow_forward_rounded,
                    size: 16, color: accent),
              ),
              Text(to,
                  style: AppFont.style(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w800)),
            ],
          ),
        ),
      );
}

class _Standing extends StatelessWidget {
  const _Standing({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          color: Colors.white.withValues(alpha: 0.06),
          border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.schedule_rounded,
                size: 15, color: Colors.white.withValues(alpha: 0.6)),
            const SizedBox(width: 8),
            Flexible(
              child: Text(text,
                  textAlign: TextAlign.center,
                  style: AppFont.style(
                      color: Colors.white.withValues(alpha: 0.7),
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      height: 1.35)),
            ),
          ],
        ),
      );
}

class _Rail extends StatelessWidget {
  const _Rail({
    required this.steps,
    required this.progress,
    required this.downloading,
    required this.accent,
  });

  final List<({String label, RailState state})> steps;
  final ValueListenable<double> progress;

  /// The first bar shows how much of the file is here.
  final bool downloading;
  final Color accent;

  @override
  Widget build(BuildContext context) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (i, step) in steps.indexed) ...[
            if (i > 0) const SizedBox(width: 8),
            Expanded(child: _step(context, i, step)),
          ],
        ],
      );

  Widget _step(
      BuildContext context, int i, ({String label, RailState state}) step) {
    final state = step.state;
    final color = switch (state) {
      RailState.done => kUpdateGood,
      RailState.failed => kUpdateWarn,
      _ => accent,
    };
    final live = i == 0 &&
        downloading &&
        (state == RailState.current || state == RailState.failed);
    final (double fill, double alpha) = switch (state) {
      RailState.pending => (0, 1),
      RailState.current => (1, 0.5),
      _ => (1, 1),
    };
    final quiet = state == RailState.pending;

    return Semantics(
      container: true,
      label: '${step.label}, ${state.name}',
      excludeSemantics: true,
      child: Column(
        children: [
          SizedBox(
            height: 4,
            width: double.infinity,
            child: live
                ? RepaintBoundary(
                    child: CustomPaint(
                        painter: _Bar(progress, color)),
                  )
                : TweenAnimationBuilder<double>(
                    tween: Tween(end: fill),
                    duration: Motion.resolve(context, Motion.emphasized),
                    curve: Motion.standard,
                    builder: (context, value, _) => CustomPaint(
                      painter: _Bar(AlwaysStoppedAnimation(value),
                          color.withValues(alpha: alpha)),
                    ),
                  ),
          ),
          const SizedBox(height: 8),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(step.label,
                maxLines: 1,
                style: AppFont.style(
                    color:
                        Colors.white.withValues(alpha: quiet ? 0.5 : 0.92),
                    fontSize: 12,
                    fontWeight: quiet ? FontWeight.w600 : FontWeight.w800,
                    height: 1.4)),
          ),
        ],
      ),
    );
  }
}

class _Bar extends CustomPainter {
  _Bar(this.fill, this.color) : super(repaint: fill);

  final ValueListenable<double> fill;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = Radius.circular(size.height / 2);
    canvas.drawRRect(RRect.fromRectAndRadius(Offset.zero & size, radius),
        Paint()..color = Colors.white.withValues(alpha: 0.12));
    final w = size.width * fill.value.clamp(0.0, 1.0);
    if (w <= 0) return;
    canvas.drawRRect(
        RRect.fromRectAndRadius(Offset.zero & Size(w, size.height), radius),
        Paint()..color = color);
  }

  @override
  bool shouldRepaint(_Bar old) => true;
}
