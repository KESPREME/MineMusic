// The charts of the story: months as bars, listening days as dots, genres by
// their share and the hours of the day round a clock. Colours come from the
// caller, so both themes draw them; [grow] is the story's own clock, and only
// paint follows it.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../services/replay/replay_recap.dart';
import '../../services/replay/replay_summary.dart';

const String _initials = 'JFMAMJJASOND';

/// Twelve bars, January first, the best month in [color].
class MonthArc extends StatelessWidget {
  const MonthArc({
    super.key,
    required this.recap,
    required this.color,
    required this.muted,
    required this.label,
    this.grow = kAlwaysCompleteAnimation,
    this.height = 200,
  });

  final YearRecap recap;
  final Color color;
  final Color muted;

  /// Of the month letters.
  final TextStyle label;
  final Animation<double> grow;
  final double height;

  String get _spoken {
    final parts = [
      for (var i = 0; i < 12; i++)
        if (recap.monthMs[i] >= Duration.millisecondsPerMinute)
          '${ReplaySummary.monthName(i + 1)} '
              '${groupThousands(recap.monthMs[i] ~/ Duration.millisecondsPerMinute)} '
              'minutes',
    ];
    return 'Listening by month. ${parts.join(', ')}.';
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: _spoken,
      image: true,
      child: RepaintBoundary(
        child: CustomPaint(
          size: Size(double.infinity, height),
          painter: _MonthPainter(
            recap.monthMs,
            recap.bestMonth - 1,
            color,
            muted,
            DefaultTextStyle.of(context).style.merge(label),
            // Twelve letters share the width: they stop growing early.
            MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3),
            grow,
          ),
        ),
      ),
    );
  }
}

class _MonthPainter extends CustomPainter {
  _MonthPainter(this.ms, this.best, this.color, this.muted, this.label,
      this.scaler, this.grow)
      : super(repaint: grow);

  final List<int> ms;
  final int best;
  final Color color;
  final Color muted;
  final TextStyle label;
  final TextScaler scaler;
  final Animation<double> grow;

  @override
  void paint(Canvas canvas, Size size) {
    final slot = size.width / 12;
    final letters = [
      for (var i = 0; i < 12; i++)
        TextPainter(
          text: TextSpan(
              text: _initials[i],
              style: i == best ? label.copyWith(color: color) : label),
          textDirection: TextDirection.ltr,
          textScaler: scaler,
        )..layout(),
    ];
    final foot = letters.first.height + 8;
    final room = size.height - foot;
    final top = ms[best] <= 0 ? 1 : ms[best];
    final width = slot * .68;
    final radius = Radius.circular(width * .35);
    for (var i = 0; i < 12; i++) {
      final x = i * slot + (slot - width) / 2;
      // A month with nothing keeps a stub, so the year reads as twelve.
      final full = ms[i] <= 0 ? 4.0 : 4 + (room - 4) * ms[i] / top;
      final h = 4 + (full - 4) * grow.value;
      canvas.drawRRect(
        RRect.fromRectAndCorners(Rect.fromLTWH(x, room - h, width, h),
            topLeft: radius, topRight: radius),
        Paint()..color = i == best ? color : muted,
      );
      letters[i].paint(
          canvas, Offset(i * slot + (slot - letters[i].width) / 2, room + 8));
      letters[i].dispose();
    }
  }

  @override
  bool shouldRepaint(_MonthPainter old) =>
      old.ms != ms || old.color != color || old.muted != muted;
}

/// A row a month, a dot a day: filled where there was music.
class DayDots extends StatelessWidget {
  const DayDots({
    super.key,
    required this.recap,
    required this.color,
    required this.muted,
    required this.label,
    this.grow = kAlwaysCompleteAnimation,
  });

  final YearRecap recap;
  final Color color;
  final Color muted;
  final TextStyle label;
  final Animation<double> grow;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Calendar of ${recap.year}. Music on ${recap.listeningDays} days.',
      image: true,
      child: RepaintBoundary(
        child: AspectRatio(
          aspectRatio: 31 / 14,
          child: CustomPaint(
            painter: _DotPainter(recap.year, recap.days, color, muted,
                DefaultTextStyle.of(context).style.merge(label), grow),
          ),
        ),
      ),
    );
  }
}

class _DotPainter extends CustomPainter {
  _DotPainter(
      this.year, this.days, this.color, this.muted, this.label, this.grow)
      : super(repaint: grow);

  final int year;
  final Set<int> days;
  final Color color;
  final Color muted;
  final TextStyle label;
  final Animation<double> grow;

  @override
  void paint(Canvas canvas, Size size) {
    final gutter = size.width * .055;
    final dx = (size.width - gutter) / 31, dy = size.height / 12;
    final radius = (dx < dy ? dx : dy) * .4;
    final on = Paint()..color = color;
    final off = Paint()..color = muted;
    var day = 0;
    for (var m = 1; m <= 12; m++) {
      final y = (m - .5) * dy;
      final letter = TextPainter(
        text: TextSpan(
            text: _initials[m - 1],
            style: label.copyWith(fontSize: dy * .8, height: 1)),
        textDirection: TextDirection.ltr,
      )..layout();
      letter.paint(canvas, Offset(0, y - letter.height / 2));
      letter.dispose();
      final length = DateTime.utc(year, m + 1, 0).day;
      for (var d = 0; d < length; d++, day++) {
        final at = Offset(gutter + (d + .5) * dx, y);
        // The year fills in from January as the page opens.
        final lit = days.contains(day) && day <= grow.value * 366;
        canvas.drawCircle(at, radius, lit ? on : off);
      }
    }
  }

  @override
  bool shouldRepaint(_DotPainter old) =>
      old.year != year || old.color != color || old.muted != muted;
}

/// A bar a genre, as long as its share of the listening.
class GenreBars extends StatelessWidget {
  const GenreBars({
    super.key,
    required this.genres,
    required this.totalMs,
    required this.color,
    required this.other,
    required this.track,
    required this.name,
    required this.detail,
    this.grow = kAlwaysCompleteAnimation,
  });

  final List<ReplayEntry> genres;

  /// Of everything heard: what the percentages are parts of.
  final int totalMs;

  /// The biggest genre's bar; [other] the rest, on [track].
  final Color color;
  final Color other;
  final Color track;
  final TextStyle name;
  final TextStyle detail;
  final Animation<double> grow;

  String _share(ReplayEntry e) {
    if (totalMs <= 0) return '';
    final pct = (e.ms * 100 / totalMs).round().clamp(0, 100);
    return pct < 1 ? '<1%' : '$pct%';
  }

  @override
  Widget build(BuildContext context) {
    // Out of everything heard, as the number beside it is.
    final whole =
        math.max(totalMs, genres.fold<int>(1, (m, e) => math.max(m, e.ms)));
    return Semantics(
      label: 'Listening by genre. ${[
        for (final e in genres)
          '${e.title} ${_share(e).replaceAll('%', ' percent')}, '
              '${formatListenTime(e.ms)}',
      ].join('. ')}.',
      image: true,
      excludeSemantics: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, e) in genres.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Expanded(
                        child: Text(e.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: name),
                      ),
                      const SizedBox(width: 12),
                      Text(_share(e), style: name),
                    ],
                  ),
                  const SizedBox(height: 8),
                  RepaintBoundary(
                    child: CustomPaint(
                      size: const Size(double.infinity, 16),
                      painter: _SharePainter(e.ms / whole,
                          i == 0 ? color : other, track, grow),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(formatListenTime(e.ms), style: detail),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _SharePainter extends CustomPainter {
  _SharePainter(this.part, this.color, this.track, this.grow)
      : super(repaint: grow);

  /// Of the track.
  final double part;
  final Color color;
  final Color track;
  final Animation<double> grow;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = Radius.circular(size.height / 2);
    canvas.drawRRect(RRect.fromRectAndRadius(Offset.zero & size, radius),
        Paint()..color = track);
    // The smallest share is still a dot.
    final full = math.max(size.height, size.width * part.clamp(0.0, 1.0));
    final width = size.height + (full - size.height) * grow.value;
    canvas.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromLTWH(0, 0, width, size.height), radius),
        Paint()..color = color);
  }

  @override
  bool shouldRepaint(_SharePainter old) =>
      old.part != part || old.color != color || old.track != track;
}

/// The day as a clock of 24 bars, midnight at the top, [peak] marked; [centre]
/// sits inside the ring.
class HourRing extends StatelessWidget {
  const HourRing({
    super.key,
    required this.hourMs,
    required this.peak,
    required this.color,
    required this.muted,
    required this.label,
    required this.centre,
    this.grow = kAlwaysCompleteAnimation,
  });

  /// 24 entries, midnight first.
  final List<int> hourMs;
  final int peak;
  final Color color;
  final Color muted;

  /// Of the four hour names round the ring.
  final TextStyle label;
  final Widget centre;
  final Animation<double> grow;

  String get _spoken {
    final all = hourMs.fold<int>(0, (a, b) => a + b);
    String part(String name, int from, int to) {
      var ms = 0;
      for (var h = from; h != to; h = (h + 1) % 24) {
        ms += hourMs[h];
      }
      return '$name ${all <= 0 ? 0 : (ms * 100 / all).round()} percent';
    }

    return 'Listening by hour of the day. Most around ${formatHour(peak)}. '
        '${part('Night', 22, 5)}, ${part('morning', 5, 12)}, '
        '${part('afternoon', 12, 17)}, ${part('evening', 17, 22)}.';
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: _spoken,
      image: true,
      child: LayoutBuilder(
        builder: (context, box) {
          final side = math.min(box.maxWidth, 340.0);
          return Center(
            child: SizedBox.square(
              dimension: side,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Positioned.fill(
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: _HourPainter(
                          hourMs,
                          peak,
                          color,
                          muted,
                          DefaultTextStyle.of(context).style.merge(label),
                          MediaQuery.textScalerOf(context)
                              .clamp(maxScaleFactor: 1.3),
                          grow,
                        ),
                      ),
                    ),
                  ),
                  ExcludeSemantics(
                    child: SizedBox(
                      width: _HourPainter.inner(side) * 1.6,
                      child: FittedBox(fit: BoxFit.scaleDown, child: centre),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _HourPainter extends CustomPainter {
  _HourPainter(this.ms, this.peak, this.color, this.muted, this.label,
      this.scaler, this.grow)
      : super(repaint: grow);

  final List<int> ms;
  final int peak;
  final Color color;
  final Color muted;
  final TextStyle label;
  final TextScaler scaler;
  final Animation<double> grow;

  /// Room round the ring for the hour names.
  static const double _names = 46;
  static double outer(double side) => side / 2 - _names;
  static double inner(double side) => outer(side) * .6;

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    final centre = size.center(Offset.zero);
    final r0 = inner(side), r1 = outer(side);
    final width = 2 * math.pi * r0 / 24 * .64;
    final most = ms.fold<int>(1, math.max);
    final bar = Paint()
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round;
    final track = Paint()
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..color = muted.withValues(alpha: muted.a * .28);
    for (var h = 0; h < 24; h++) {
      final angle = -math.pi / 2 + h * math.pi / 12;
      final way = Offset(math.cos(angle), math.sin(angle));
      // Each hour has its place, and one with nothing is a dot there.
      final from = r0 + width / 2;
      canvas.drawLine(centre + way * from, centre + way * r1, track);
      final reach = (r1 - from) * ms[h] / most * grow.value;
      canvas.drawLine(centre + way * from, centre + way * (from + reach + .01),
          bar..color = h == peak ? color : muted);
      if (h == peak) {
        canvas.drawCircle(centre + way * (from + reach + width / 2 + 7), 3.5,
            Paint()..color = color);
      }
    }
    for (final (hour, way) in const [
      ('12 AM', Offset(0, -1)),
      ('6 AM', Offset(1, 0)),
      ('12 PM', Offset(0, 1)),
      ('6 PM', Offset(-1, 0)),
    ]) {
      final text = TextPainter(
        text: TextSpan(text: hour, style: label),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
      )..layout();
      // Just outside the ring, clear of the mark on the peak.
      final out = r1 + width / 2 + 14;
      final at = centre +
          Offset(way.dx * (out + text.width / 2 - 6),
              way.dy * (out + text.height / 2 - 4));
      text.paint(canvas, at - Offset(text.width / 2, text.height / 2));
      text.dispose();
    }
  }

  @override
  bool shouldRepaint(_HourPainter old) =>
      old.ms != ms ||
      old.peak != peak ||
      old.color != color ||
      old.muted != muted;
}
