// The parts of Software update under its picture, shared by the page and the
// prompt sheet: the words, whose room is held so that nothing below moves, and
// the versions with the rail Download, Verify, Install. With no update on the
// way, the same room says when it last looked.

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../design/tokens/motion.dart';
import '../../../services/app_platform.dart';
import '../../../services/update/update_models.dart';
import '../../../widgets/update/update_view.dart';
import '../../motion/m3_spring_builder.dart';
import '../../tokens/m3_corners.dart';
import '../../tokens/m3_type.dart';

class M3UpdateHeadline extends StatelessWidget {
  const M3UpdateHeadline({
    super.key,
    required this.source,
    required this.words,
    this.lines = 3,
  });

  /// The lines under the title that room is held for.
  final int lines;

  /// The updater; [words] is read again each time it speaks.
  final Listenable source;
  final UpdateWords Function() words;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final title =
        type.emphasized.headlineSmall!.copyWith(color: scheme.onSurface);
    final quiet = M3Type.tabular(
        type.baseline.bodyMedium!.copyWith(color: scheme.onSurfaceVariant));
    final scale = MediaQuery.textScalerOf(context);
    // A title and the lines under it.
    final room = scale.scale(title.fontSize!) * title.height! +
        8 +
        scale.scale(quiet.fontSize!) * quiet.height! * lines +
        4;

    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: room, minWidth: double.infinity),
      child: UpdateSelector<UpdateWords>(
        listenable: source,
        select: words,
        builder: (context, w, _) => AnimatedSwitcher(
          duration: Motion.resolve(context, Motion.emphasized),
          layoutBuilder: (current, previous) => Stack(
            alignment: Alignment.topCenter,
            children: [...previous, if (current != null) current],
          ),
          // Keyed by the title: the numbers under it change in place.
          child: Column(
            key: ValueKey(w.title),
            children: [
              Text(w.title, textAlign: TextAlign.center, style: title),
              const SizedBox(height: 8),
              Text(w.subtitle, textAlign: TextAlign.center, style: quiet),
              if (w.detail != null && w.detail!.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(w.detail!, textAlign: TextAlign.center, style: quiet),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class M3UpdateJourneySlot extends StatelessWidget {
  const M3UpdateJourneySlot({
    super.key,
    required this.state,
    required this.installed,
    required this.now,
    required this.progress,
  });

  final UpdateState state;
  final AppInfo installed;
  final DateTime now;
  final ValueListenable<double> progress;

  @override
  Widget build(BuildContext context) {
    final rail = updateRail(state);
    final versions = updateVersions(state.release, installed);
    final standing = updateStandingLine(state, installed, now);
    final scale = MediaQuery.textScalerOf(context);
    final room = scale.scale(14) * 20 / 14 + 14 + 6 + 8 + scale.scale(12) * 16 / 12;

    final Widget child;
    if (rail != null) {
      child = Column(
        key: const ValueKey('update_journey'),
        mainAxisSize: MainAxisSize.min,
        children: [
          if (versions != null) ...[
            _Versions(from: versions.from, to: versions.to),
            const SizedBox(height: 14),
          ],
          _Rail(
            steps: rail,
            progress: progress,
            downloading: state.status == UpdateStatus.downloading ||
                state.failedDuring == UpdateStatus.downloading,
            resting: state.reconnecting,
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
          child: child,
        ),
      ),
    );
  }
}

class _Versions extends StatelessWidget {
  const _Versions({required this.from, required this.to});

  final String from;
  final String to;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    return Semantics(
      label: '$from to $to',
      excludeSemantics: true,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(from,
                style: type.baseline.labelLarge!
                    .copyWith(color: scheme.onSurfaceVariant)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Icon(Icons.arrow_forward_rounded,
                  size: 16, color: scheme.primary),
            ),
            Text(to,
                style: type.emphasized.labelLarge!
                    .copyWith(color: scheme.onSurface)),
          ],
        ),
      ),
    );
  }
}

class _Standing extends StatelessWidget {
  const _Standing({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: ShapeDecoration(
          color: scheme.surfaceContainerHigh, shape: const StadiumBorder()),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.schedule_rounded,
                size: 16, color: scheme.onSurfaceVariant),
            const SizedBox(width: 8),
            Flexible(
              child: Text(text,
                  textAlign: TextAlign.center,
                  style: M3Type.of(context)
                      .baseline
                      .labelLarge!
                      .copyWith(color: scheme.onSurfaceVariant)),
            ),
          ],
        ),
      ),
    );
  }
}

class _Rail extends StatelessWidget {
  const _Rail({
    required this.steps,
    required this.progress,
    required this.downloading,
    required this.resting,
  });

  final List<({String label, RailState state})> steps;
  final ValueListenable<double> progress;

  /// The first bar shows how much of the file is here.
  final bool downloading;

  /// Waiting for the network: the bar rests with the ring.
  final bool resting;

  @override
  Widget build(BuildContext context) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (i, step) in steps.indexed) ...[
            if (i > 0) const SizedBox(width: M3Corners.extraSmall),
            Expanded(child: _step(context, i, step)),
          ],
        ],
      );

  Widget _step(
      BuildContext context, int i, ({String label, RailState state}) step) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final state = step.state;
    final color = switch (state) {
      RailState.failed => scheme.error,
      RailState.done => scheme.tertiary,
      _ => resting ? scheme.outline : scheme.primary,
    };
    final track = scheme.surfaceContainerHighest;
    final live = i == 0 &&
        downloading &&
        (state == RailState.current || state == RailState.failed);
    final target = state == RailState.pending ? 0.0 : 1.0;
    final quiet = state == RailState.pending;
    final label = (quiet ? type.baseline : type.emphasized).labelMedium!.copyWith(
        color: quiet ? scheme.onSurfaceVariant : scheme.onSurface);

    return Semantics(
      container: true,
      label: '${step.label}, ${state.name}',
      excludeSemantics: true,
      child: Column(
        children: [
          SizedBox(
            height: 6,
            width: double.infinity,
            child: live
                ? RepaintBoundary(
                    child: CustomPaint(painter: _Bar(progress, color, track)))
                : M3SpringBuilder(
                    target: target,
                    spring: (m) => m.effectsSlow,
                    builder: (context, value, _) => CustomPaint(
                      painter: _Bar(
                          AlwaysStoppedAnimation(value), color, track),
                    ),
                  ),
          ),
          const SizedBox(height: 8),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (state == RailState.done) ...[
                  Icon(Icons.check_rounded, size: 14, color: scheme.tertiary),
                  const SizedBox(width: 4),
                ],
                Text(step.label, maxLines: 1, style: label),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Bar extends CustomPainter {
  _Bar(this.fill, this.color, this.track) : super(repaint: fill);

  final ValueListenable<double> fill;
  final Color color;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = Radius.circular(size.height / 2);
    canvas.drawRRect(RRect.fromRectAndRadius(Offset.zero & size, radius),
        Paint()..color = track);
    final w = size.width * fill.value.clamp(0.0, 1.0);
    if (w <= 0) return;
    canvas.drawRRect(
        RRect.fromRectAndRadius(Offset.zero & Size(w, size.height), radius),
        Paint()..color = color);
  }

  @override
  bool shouldRepaint(_Bar old) => true;
}
