// The picture behind the welcome's words: the light in the page, and the
// ribbon, which is the same ribbon on every page.

import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'ribbon.dart';
import 'welcome_look.dart';
import 'welcome_phones.dart' show paintSampleCover;

/// The pages, in order.
abstract final class WelcomePage {
  static const int hello = 0;
  static const int mix = 1;
  static const int lyrics = 2;
  static const int look = 3;
  static const int ready = 4;
  static const int count = 5;
}

double _smooth(double a, double b, double x) {
  final t = ((x - a) / (b - a)).clamp(0.0, 1.0);
  return t * t * (3 - 2 * t);
}

/// How closely the beats of the two songs line up with the crossfader at [mix]:
/// together in the middle, each at its own pace at the ends.
double beatLock(double mix) => _smooth(0, .42, mix) * (1 - _smooth(.58, 1, mix));

/// Everything that moves the picture. The painter listens to these and nothing
/// is rebuilt.
class WelcomeMotion {
  WelcomeMotion({
    required this.page,
    required this.draw,
    required this.breath,
    required this.mix,
    required this.song,
    required this.pluck,
    required this.land,
    required this.still,
  });

  /// Page position, in pages.
  final ValueListenable<double> page;

  /// 0 to 1: the logo drawing itself.
  final Animation<double> draw;

  /// 0 to 1, round and round.
  final Animation<double> breath;

  /// The crossfader, 0 to 1.
  final ValueListenable<double> mix;

  /// Through the sung lines, 0 to 1.
  final Animation<double> song;

  /// A touched ribbon coming to rest, 0 to 1.
  final Animation<double> pluck;

  /// The welcome giving way to the app, 0 to 1.
  final Animation<double> land;

  /// Reduced motion: pages change by fading, nothing flows.
  final bool still;

  Listenable get all =>
      Listenable.merge([page, draw, breath, mix, song, pluck, land]);
}

/// A finger on the ribbon.
class RibbonTouch extends ChangeNotifier {
  Offset at = Offset.zero;
  Offset pull = Offset.zero;
  int point = -1;

  /// Held now, not yet let go.
  bool held = false;

  void grab(int point, Offset at) {
    this.point = point;
    this.at = at;
    pull = Offset.zero;
    held = true;
    notifyListeners();
  }

  void drag(Offset to) {
    final d = to - at;
    // Gives less the further it is pulled.
    final l = d.distance;
    pull = l == 0 ? Offset.zero : d / l * (70 * (1 - math.exp(-l / 90)));
    notifyListeners();
  }

  void letGo() {
    held = false;
    notifyListeners();
  }
}

/// The lights in the page. Apart from the ribbon, so that a breathing ribbon
/// does not redraw a whole screen of gradient.
class WelcomeGround extends CustomPainter {
  WelcomeGround({
    required this.look,
    required this.was,
    required this.spread,
    required this.origin,
    required this.page,
    required this.land,
  }) : super(repaint: Listenable.merge([spread, page, land]));

  final WelcomeLook look;

  /// The look it is changing from, and how far the new one has spread from
  /// [origin].
  final WelcomeLook was;
  final Animation<double> spread;
  final Offset origin;
  final ValueListenable<double> page;
  final Animation<double> land;

  @override
  void paint(Canvas canvas, Size size) {
    final full = Offset.zero & size;
    canvas.save();
    if (land.value > 0) {
      // The app is uncovered from its bottom bar outwards.
      final r = land.value * (size.height + size.width * .3);
      canvas.clipPath(Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(full)
        ..addOval(Rect.fromCircle(
            center: Offset(size.width / 2, size.height), radius: r)));
    }
    final t = spread.value;
    if (t < 1) {
      _fill(canvas, size, was);
      canvas.clipPath(Path()
        ..addOval(Rect.fromCircle(
            center: origin,
            radius: t * (size.longestSide + size.shortestSide))));
    }
    _fill(canvas, size, look);
    canvas.restore();
  }

  void _fill(Canvas canvas, Size size, WelcomeLook l) {
    final full = Offset.zero & size;
    canvas.drawRect(full, Paint()..color = l.ground);
    if (l.glowA.a == 0) return;
    final p = page.value;
    void glow(Color c, Offset at, double r, double a) {
      canvas.drawRect(
        full,
        Paint()
          ..shader = RadialGradient(colors: [
            c.withValues(alpha: a),
            c.withValues(alpha: a * .42),
            c.withValues(alpha: 0),
          ], stops: const [
            0,
            .45,
            1
          ]).createShader(Rect.fromCircle(center: at, radius: r)),
      );
    }

    final w = size.width, h = size.height;
    final drift = math.sin(p * 1.2);
    glow(l.glowA, Offset(w * (.18 + .16 * p), h * (.20 + .08 * drift)),
        h * .52, .62);
    glow(l.glowB, Offset(w * (1.02 - .18 * p), h * (.52 - .07 * drift)),
        h * .42, .40);
  }

  @override
  bool shouldRepaint(WelcomeGround old) =>
      old.look != look || old.was != was || old.origin != origin;
}

/// The ribbon, and what belongs to it on each page.
class WelcomeStage extends CustomPainter {
  WelcomeStage({
    required this.motion,
    required this.touch,
    required this.look,
    required this.stages,
    required this.navBar,
  }) : super(repaint: Listenable.merge([motion.all, touch]));

  final WelcomeMotion motion;
  final RibbonTouch touch;
  final WelcomeLook look;

  /// Where each page's picture goes; the words are under it.
  final List<Rect> stages;

  /// Where the app's own bar is, for the landing.
  final Rect navBar;

  // Kept between frames and between painters.
  static final RibbonPose _from = RibbonPose.blank();
  static final RibbonPose _to = RibbonPose.blank();
  static final RibbonPose _main = RibbonPose.blank();
  static final RibbonPose _second = RibbonPose.blank();
  static final RibbonBrush _brush = RibbonBrush();

  /// The point of the ribbon under [at], or -1.
  static int pointAt(Offset at, {double reach = 64}) {
    var best = -1;
    var near = reach * reach;
    for (var i = 0; i < kRibbonPoints; i++) {
      final dx = (_main.ax[i] + _main.bx[i]) / 2 - at.dx;
      final dy = (_main.ay[i] + _main.by[i]) / 2 - at.dy;
      final d = dx * dx + dy * dy;
      if (d < near) {
        near = d;
        best = i;
      }
    }
    return best;
  }

  double get _sway => math.sin(motion.breath.value * 2 * math.pi);

  void _pose(RibbonPose out, int page, {bool second = false}) {
    final stage = stages[page];
    final w = stage.width, h = stage.height;
    final c = stage.center;
    final turn = motion.breath.value * 2 * math.pi;
    switch (page) {
      case WelcomePage.hello:
        final scale = math.min(w * .74, h * 1.28);
        out
          ..copyFrom(RibbonPose.mark)
          ..place(scale, Offset(c.dx, c.dy + h * .02));
        for (var i = 0; i < kRibbonPoints; i++) {
          final t = i / (kRibbonPoints - 1);
          final d = math.sin(turn + t * 5) * scale * .011;
          out.ay[i] += d;
          out.by[i] += d * .7;
        }
      case WelcomePage.mix:
        final m = motion.mix.value, lock = beatLock(m);
        // Equal power: what one song gives up the other takes.
        final loud = second ? math.sin(m * math.pi / 2) : math.cos(m * math.pi / 2);
        final waves = second ? lerpDouble(2.1, 1.5, lock)! : 1.5;
        final amp = h * (.05 + .17 * loud);
        final apart = (1 - lock) * h * .15 * (second ? 1 : -1);
        final phase = (second ? math.pi : 0) + turn + m * 2.2;
        out.trace((t, side) {
          final y = math.sin(t * waves * 2 * math.pi + phase);
          return Offset(
            stage.left - w * .14 + t * w * 1.2 + side * w * .10,
            c.dy - h * .06 + apart + y * amp + side * h * .035,
          );
        });
      case WelcomePage.lyrics:
        final head = -.05 + motion.song.value * 3 % 1.0001 * 1.1;
        out.trace((t, side) {
          final near = math.exp(-math.pow((t - head) / .13, 2));
          final y = math.sin((t - head) * 46) * near * h * .088 +
              math.sin(t * 7 + turn) * h * .010;
          final wide = h * (.012 + .030 * near);
          return Offset(
            stage.left - 10 + t * (w + 20),
            stage.bottom - h * .12 + y + (side == 0 ? -wide : wide),
          );
        });
      case WelcomePage.look:
        out.trace((t, side) => Offset(
              stage.left - w * .2 + t * w * 1.3 + side * w * .15,
              c.dy +
                  (t - .5) * h * -.34 -
                  h * .03 +
                  math.sin(t * 2 * math.pi * 1.25 + .5 + _sway * .16) *
                      h *
                      .27 +
                  side * h * .05,
            ));
      default:
        final home = Rect.fromCenter(
            center: Offset(c.dx, c.dy + h * .16 + _sway * 2),
            width: math.min(w * .84, 420),
            height: 68);
        _capsule(out, Rect.lerp(home, navBar, _landed)!);
    }
  }

  double get _landed {
    final x = (motion.land.value / .55).clamp(0.0, 1.0);
    return 1 - math.pow(1 - x, 3).toDouble();
  }

  static void _capsule(RibbonPose out, Rect r) {
    final half = r.width / 2, round = r.height / 2;
    out.trace((t, side) {
      final x = half * math.sin(math.pi * (t - .5));
      final into = math.max(0, x.abs() - (half - round)) / round;
      final y = round * math.sqrt(math.max(0, 1 - into * into));
      return Offset(r.center.dx + x, r.center.dy + (side == 0 ? -y : y));
    });
  }

  void _pull(RibbonPose p) {
    if (touch.point < 0) return;
    final t = motion.pluck.value;
    if (!touch.held && (t >= 1 || t <= 0)) return;
    for (var i = 0; i < kRibbonPoints; i++) {
      final far = (i - touch.point).abs();
      final double k;
      if (touch.held) {
        k = math.exp(-math.pow(far / 15, 2)).toDouble();
      } else {
        // Let go: the bend swings, and runs along the ribbon as it dies.
        k = math.exp(-math.pow(far / (15 + 60 * t), 2)) *
            math.exp(-5.2 * t) *
            math.cos(26 * t - far * .16 * math.min(1, t * 6));
      }
      p.ax[i] += touch.pull.dx * k;
      p.ay[i] += touch.pull.dy * k;
      p.bx[i] += touch.pull.dx * k * .86;
      p.by[i] += touch.pull.dy * k * .86;
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    final p = motion.page.value.clamp(0.0, WelcomePage.count - 1.0);
    final i = p.floor();
    final f = p - i;
    var solid = 1.0;
    if (motion.still) {
      // One still picture gives way to the next.
      _pose(_main, p.round());
      solid = _smooth(0, .5, (f - .5).abs());
    } else {
      _pose(_from, i);
      if (f > 0) {
        _pose(_to, i + 1);
        _main.flow(_from, _to, f);
      } else {
        _main.copyFrom(_from);
      }
    }
    _pull(_main);

    // How much this page is the one of two songs.
    final two = (1 - (p - WelcomePage.mix).abs()).clamp(0.0, 1.0);
    final m = motion.mix.value;
    final light = motion.breath.value + motion.draw.value * 1.2 + p * .8;
    final done = 1 - _smooth(.55, .95, motion.land.value);

    if (two > 0) {
      if (motion.still) {
        _pose(_second, WelcomePage.mix, second: true);
      } else {
        _pose(_to, WelcomePage.mix, second: true);
        _second.flow(_main, _to, _smooth(0, 1, two), trail: .2);
      }
      _brush.paint(
        canvas,
        _second,
        look.songB.faded(_smooth(.1, .9, two) * solid * (.26 + .74 * _smooth(0, .5, m))),
        light: -light,
      );
    }
    final ink = two > 0
        ? RibbonInk.lerp(look.ribbon, look.songA, _smooth(0, 1, two))
            .faded(1 - two * .74 * _smooth(.5, 1, m))
        // Behind the phones it is only the light between them.
        : look.ribbon.faded(
            1 - .45 * (1 - (p - WelcomePage.look).abs()).clamp(0.0, 1.0));
    _brush.paint(
      canvas,
      _main,
      ink.faded(solid * done),
      drawn: motion.draw.value,
      light: light,
      rimWidth: 1.5,
    );
    if (two > .5) _beats(canvas, _smooth(.5, 1, two) * solid);
    final ready = (1 - (p - WelcomePage.ready).abs()).clamp(0.0, 1.0);
    if (ready > .5) _bar(canvas, _smooth(.6, 1, ready) * solid * done);
  }

  /// The beats of both songs, drifting apart or falling in step.
  void _beats(Canvas canvas, double a) {
    final m = motion.mix.value, lock = beatLock(m);
    final stage = stages[WelcomePage.mix];
    final w = stage.width, y = stage.bottom - stage.height * .10;
    final gapA = w / 9, gapB = lerpDouble(w / 6.7, gapA, lock)!;
    final shift = lerpDouble(w * .05, 0, lock)!;
    final dot = Paint();
    void row(RibbonInk ink, double gap, double off, double dy, double loud) {
      for (var k = -5; k <= 5; k++) {
        final x = stage.center.dx + k * gap + off;
        final fade = 1 - _smooth(.34, .5, (x - stage.center.dx).abs() / w);
        if (fade <= 0) continue;
        dot.color = ink.body.withValues(alpha: a * fade * (.35 + .65 * loud));
        canvas.drawCircle(Offset(x, y + dy), k % 4 == 0 ? 5.5 : 3.8, dot);
      }
    }

    final together = _smooth(.9, 1, lock);
    if (together > 0) {
      final link = Paint()
        ..strokeWidth = 2
        ..color = look.ink.withValues(alpha: .70 * a * together);
      for (var k = -4; k <= 4; k++) {
        final x = stage.center.dx + k * gapA;
        final fade = 1 - _smooth(.34, .5, (x - stage.center.dx).abs() / w);
        if (fade > .1) {
          canvas.drawLine(Offset(x, y - 5), Offset(x, y + 5), link);
        }
      }
    }
    row(look.songA, gapA, 0, -11, math.cos(m * math.pi / 2));
    row(look.songB, gapB, shift, 11, math.sin(m * math.pi / 2));
  }

  /// What is in the bar the ribbon has become.
  void _bar(Canvas canvas, double a) {
    final r = Rect.fromLTRB(
      (_main.ax.first), _minY, (_main.ax.last), _maxY);
    const icons = [
      Icons.home_rounded,
      Icons.explore_rounded,
      Icons.library_music_rounded,
      Icons.search_rounded,
    ];
    // Still water inside the glass, so that what is on it can be read.
    canvas.drawRRect(
        RRect.fromRectAndRadius(r.deflate(1.5), Radius.circular(r.height / 2)),
        Paint()..color = look.ground.withValues(alpha: a * .62));
    final slot = r.width / icons.length;
    canvas.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromCenter(
                center: Offset(r.left + slot * .5 + 4, r.center.dy),
                width: math.min(slot - 14, 72),
                height: r.height - 20),
            Radius.circular(r.height / 2)),
        Paint()..color = look.accent.withValues(alpha: a * .22));
    // Gone before the app is uncovered under it.
    final player = a * (1 - _smooth(0, .18, motion.land.value));
    final room = stages[WelcomePage.ready].height >= 200;
    if (player > 0 && room) _miniPlayer(canvas, r, player);
    for (var i = 0; i < icons.length; i++) {
      final text = TextPainter(
        text: TextSpan(
          text: String.fromCharCode(icons[i].codePoint),
          style: TextStyle(
            fontFamily: icons[i].fontFamily,
            fontSize: 26,
            color: look.ink.withValues(alpha: a * (i == 0 ? 1 : .78)),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final x = r.left + slot * (i + .5) + (i == 0 ? 4 : 0);
      text
        ..paint(canvas, Offset(x - text.width / 2, r.center.dy - text.height / 2))
        ..dispose();
    }
  }

  /// The song that was playing all along, waiting above the bar.
  void _miniPlayer(Canvas canvas, Rect bar, double a) {
    final rise = 14 * (1 - a);
    final r = Rect.fromLTWH(bar.left, bar.top - 84 + rise, bar.width, 68);
    final shape = RRect.fromRectAndRadius(
        r, Radius.circular(look.materialYou ? 24 : 34));
    canvas
      ..drawRRect(shape, Paint()..color = look.panel.withValues(alpha: look.panel.a * a))
      ..drawRRect(
          shape.deflate(.5),
          Paint()
            ..style = PaintingStyle.stroke
            ..color = look.edge.withValues(alpha: look.edge.a * 1.6 * a));
    final art = Rect.fromLTWH(r.left + 12, r.top + 11, 46, 46);
    canvas.saveLayer(art, Paint()..color = Color.fromRGBO(0, 0, 0, a));
    canvas.clipRRect(RRect.fromRectAndRadius(
        art, Radius.circular(look.materialYou ? 14 : 23)));
    paintSampleCover(canvas, art);
    canvas.restore();
    void words(String text, double dy, TextStyle style, Color c) {
      final t = TextPainter(
        text: TextSpan(
            text: text, style: style.copyWith(color: c.withValues(alpha: a))),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout(maxWidth: math.max(20, r.width - 130));
      t
        ..paint(canvas, Offset(art.right + 12, r.top + dy))
        ..dispose();
    }

    words('Slow Tide', 14, look.label, look.ink);
    words('Harbour Lights', 36, look.body.copyWith(fontSize: 13, height: 1.2),
        look.soft);
    final play = Path();
    final c = Offset(r.right - 34, r.center.dy);
    play
      ..moveTo(c.dx - 6, c.dy - 9)
      ..lineTo(c.dx + 9, c.dy)
      ..lineTo(c.dx - 6, c.dy + 9)
      ..close();
    canvas.drawPath(
        play,
        Paint()
          ..style = PaintingStyle.fill
          ..color = look.ink.withValues(alpha: a));
    canvas.drawPath(
        play,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..strokeJoin = StrokeJoin.round
          ..color = look.ink.withValues(alpha: a));
  }

  double get _minY => _main.ay.reduce(math.min);
  double get _maxY => _main.by.reduce(math.max);

  @override
  bool shouldRepaint(WelcomeStage old) =>
      old.look != look || !listEquals(old.stages, stages) || old.motion != motion;
}
