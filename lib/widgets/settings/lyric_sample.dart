// lib/widgets/settings/lyric_sample.dart
//
// Two lines of a made-up song, lit the way the switches below will light real
// ones: not at all, a line at a time, or word by word. It sweeps once when a
// switch changes and then rests.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../design/tokens/motion.dart';
import '../../providers/music_provider.dart';
import '../../theme/app_font.dart';
import 'settings_style.dart';

enum LyricTiming { plain, line, word }

class LyricSample extends StatefulWidget {
  const LyricSample({super.key});

  static const String current = 'Light moves slowly on the water';
  static const String next = 'and I hum it back to you';

  static String caption(LyricTiming timing) => switch (timing) {
        LyricTiming.plain => 'Plain words, no timing',
        LyricTiming.line => 'Line by line',
        LyricTiming.word => 'Word by word, when the source has it',
      };

  @override
  State<LyricSample> createState() => _LyricSampleState();
}

class _LyricSampleState extends State<LyricSample>
    with SingleTickerProviderStateMixin {
  late final AnimationController _sweep =
      AnimationController(vsync: this, duration: Motion.demo, value: 1);
  LyricTiming? _shown;

  @override
  void dispose() {
    _sweep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final timing = context.select<MusicProvider, LyricTiming>((p) {
      if (!p.syncedLyricsEnabled) return LyricTiming.plain;
      return p.prioritizeSyllableSync ? LyricTiming.word : LyricTiming.line;
    });
    if (_shown != null && _shown != timing) {
      if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
        _sweep.value = 1;
      } else {
        _sweep.forward(from: 0);
      }
    }
    _shown = timing;
    final grow = (MediaQuery.textScalerOf(context).scale(22) / 22)
        .clamp(1.0, 1.3)
        .toDouble();
    final style = AppFont.style(
      color: Colors.white,
      fontSize: 22 * grow,
      fontWeight: FontWeight.w800,
      letterSpacing: -0.4,
      height: 1.3,
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            label: 'Sample: ${LyricSample.caption(timing)}',
            excludeSemantics: true,
            child: RepaintBoundary(
              child: CustomPaint(
                size: Size(double.infinity, style.fontSize! * 1.3 * 2 + 6),
                painter: _LyricPainter(
                  sweep: _sweep,
                  timing: timing,
                  style: style,
                  direction: Directionality.of(context),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          ExcludeSemantics(
            child: Text(
              LyricSample.caption(timing),
              style: SettingsStyle.detail(),
            ),
          ),
        ],
      ),
    );
  }
}

class _LyricPainter extends CustomPainter {
  _LyricPainter({
    required this.sweep,
    required this.timing,
    required this.style,
    required this.direction,
  }) : super(repaint: sweep);

  final Animation<double> sweep;
  final LyricTiming timing;
  final TextStyle style;
  final TextDirection direction;

  /// How far into its line the word sweep rests: mid-word, so it reads as one.
  static const double restAt = 0.58;

  TextPainter _line(String text, double alpha, double maxWidth) {
    var painter = TextPainter(
      text: TextSpan(
          text: text,
          style: style.copyWith(color: Colors.white.withValues(alpha: alpha))),
      textDirection: direction,
      maxLines: 1,
    )..layout();
    if (painter.width > maxWidth) {
      final size = style.fontSize! * maxWidth / painter.width;
      painter.dispose();
      painter = TextPainter(
        text: TextSpan(
            text: text,
            style: style.copyWith(
                fontSize: size,
                color: Colors.white.withValues(alpha: alpha))),
        textDirection: direction,
        maxLines: 1,
      )..layout();
    }
    return painter;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final t = Motion.standard.transform(sweep.value);
    final rowHeight = style.fontSize! * 1.3 + 6;

    void draw(String text, double alpha, double y) {
      final p = _line(text, alpha, size.width);
      p.paint(canvas, Offset(0, y));
      p.dispose();
    }

    switch (timing) {
      case LyricTiming.plain:
        draw(LyricSample.current, 0.62, 0);
        draw(LyricSample.next, 0.62, rowHeight);
      case LyricTiming.line:
        // The whole line lights at once.
        draw(LyricSample.current, 0.34 + 0.66 * (t * 3).clamp(0.0, 1.0), 0);
        draw(LyricSample.next, 0.34, rowHeight);
      case LyricTiming.word:
        draw(LyricSample.current, 0.34, 0);
        draw(LyricSample.next, 0.34, rowHeight);
        final lit = _line(LyricSample.current, 1, size.width);
        final edge = lit.width * restAt * t;
        canvas.save();
        canvas.clipRect(Rect.fromLTWH(0, 0, edge, rowHeight));
        lit.paint(canvas, Offset.zero);
        canvas.restore();
        lit.dispose();
    }
  }

  @override
  bool shouldRepaint(_LyricPainter old) =>
      old.timing != timing || old.style != style;
}
