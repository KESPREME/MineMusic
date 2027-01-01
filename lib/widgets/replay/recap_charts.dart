// The two pictures of a year: its months as bars and its listening days as
// dots. Colours come from the caller, so both themes draw them; [grow] is the
// story's own clock, and only paint follows it.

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
