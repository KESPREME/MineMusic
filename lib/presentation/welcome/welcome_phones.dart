// The two looks, as small phones drawn in code: the same song in each.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/app_font.dart';
import '../../m3/tokens/m3_type.dart';
import 'ribbon.dart';

/// Drawn at this size and scaled to fit.
const Size kPhoneSize = Size(220, 452);

class WelcomePhone extends StatelessWidget {
  const WelcomePhone({
    super.key,
    required this.scheme,
    required this.materialYou,
    required this.black,
  });

  /// The Material You colours this phone would have.
  final ColorScheme scheme;
  final bool materialYou;
  final bool black;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: FittedBox(
          child: SizedBox.fromSize(
            size: kPhoneSize,
            child: MediaQuery.withNoTextScaling(
              child: CustomPaint(
                painter: materialYou
                    ? _MaterialPhone(scheme, black: black)
                    : _GlassPhone(black: black),
              ),
            ),
          ),
        ),
      );
}

const Radius _corner = Radius.circular(34);

void _shell(Canvas canvas, Size size, void Function(Rect screen) inside) {
  final body = RRect.fromRectAndRadius(Offset.zero & size, _corner);
  canvas.drawRRect(
      body.shift(const Offset(0, 14)),
      Paint()
        ..color = const Color(0x66000000)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 18));
  canvas.drawRRect(body, Paint()..color = const Color(0xFF0B0D12));
  final screen = (Offset.zero & size).deflate(5);
  canvas.save();
  canvas.clipRRect(
      RRect.fromRectAndRadius(screen, const Radius.circular(29)));
  inside(screen);
  canvas.restore();
  canvas.drawRRect(
      body.deflate(.75),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF8C94A6), Color(0xFF2A2F3A), Color(0xFF6B7384)],
        ).createShader(Offset.zero & size));
}

void _words(Canvas canvas, String text, Offset at, TextStyle style,
    {double width = 190, TextAlign align = TextAlign.left}) {
  final t = TextPainter(
    text: TextSpan(text: text, style: style),
    textAlign: align,
    textDirection: TextDirection.ltr,
    maxLines: 1,
  )..layout(minWidth: width, maxWidth: width);
  t
    ..paint(canvas, at)
    ..dispose();
}

void _icon(Canvas canvas, IconData icon, Offset center, double size, Color c) {
  final t = TextPainter(
    text: TextSpan(
        text: String.fromCharCode(icon.codePoint),
        style: TextStyle(
            fontFamily: icon.fontFamily, fontSize: size, color: c, height: 1)),
    textDirection: TextDirection.ltr,
  )..layout();
  t
    ..paint(canvas, center - Offset(t.width / 2, t.height / 2))
    ..dispose();
}

/// The cover of a song that does not exist: the sun over water.
void paintSampleCover(Canvas canvas, Rect r) {
  canvas.drawRect(
      r,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF16356B), Color(0xFFD9785A), Color(0xFFF6C08A)],
          stops: [0, .62, 1],
        ).createShader(r));
  final sun = Offset(r.center.dx, r.top + r.height * .58);
  canvas.drawCircle(
      sun, r.width * .19, Paint()..color = const Color(0xFFFFE9C9));
  for (var i = 0; i < 5; i++) {
    final y = r.top + r.height * (.64 + i * .078);
    final wave = Path()..moveTo(r.left, y);
    for (var k = 0; k <= 20; k++) {
      final x = k / 20;
      wave.lineTo(r.left + x * r.width,
          y + math.sin(x * 9 + i * 1.3) * r.height * .012);
    }
    wave
      ..lineTo(r.right, r.bottom)
      ..lineTo(r.left, r.bottom)
      ..close();
    canvas.drawPath(
        wave,
        Paint()
          ..color = Color.lerp(const Color(0xFF3C5D95), const Color(0xFF0C1C3D),
                  i / 4)!
              .withValues(alpha: .55));
  }
}

class _GlassPhone extends CustomPainter {
  _GlassPhone({required this.black});
  final bool black;

  @override
  void paint(Canvas canvas, Size size) => _shell(canvas, size, (s) {
        canvas.drawRect(s, Paint()..color = const Color(0xFF000000));
        if (!black) {
          void glow(Color c, Offset at, double r) => canvas.drawRect(
              s,
              Paint()
                ..shader = RadialGradient(
                        colors: [c, c.withValues(alpha: 0)])
                    .createShader(Rect.fromCircle(center: at, radius: r)));
          glow(const Color(0xFF2C5597), s.topLeft + const Offset(20, 30), 300);
          glow(const Color(0xFFB0604A), s.centerRight + const Offset(0, 10), 240);
          glow(const Color(0xFF16305E), s.bottomLeft, 220);
        }
        const white = Color(0xFFFFFFFF);
        final art = Rect.fromLTWH(s.left + 18, s.top + 44, s.width - 36, s.width - 36);
        canvas.drawRRect(
            RRect.fromRectAndRadius(art, const Radius.circular(18))
                .shift(const Offset(0, 10)),
            Paint()
              ..color = const Color(0x55000000)
              ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 14));
        canvas.save();
        canvas.clipRRect(
            RRect.fromRectAndRadius(art, const Radius.circular(18)));
        paintSampleCover(canvas, art);
        canvas.restore();
        final x = s.left + 20, w = s.width - 40;
        var y = art.bottom + 22;
        TextStyle t(double size, double a, FontWeight weight) => AppFont.style(
            fontSize: size,
            fontWeight: weight,
            letterSpacing: -.3,
            color: white.withValues(alpha: a));
        _words(canvas, 'Slow Tide', Offset(x, y), t(17, 1, FontWeight.w800), width: w);
        _words(canvas, 'Harbour Lights', Offset(x, y + 23),
            t(12.5, .66, FontWeight.w500), width: w);
        y += 56;
        final line = Paint()
          ..strokeWidth = 4.5
          ..strokeCap = StrokeCap.round
          ..color = white.withValues(alpha: .24);
        canvas.drawLine(Offset(x, y), Offset(x + w, y), line);
        canvas.drawLine(
            Offset(x, y), Offset(x + w * .42, y), line..color = white.withValues(alpha: .92));
        y += 38;
        _icon(canvas, Icons.fast_rewind_rounded, Offset(s.center.dx - 56, y), 34, white);
        _icon(canvas, Icons.pause_rounded, Offset(s.center.dx, y), 46, white);
        _icon(canvas, Icons.fast_forward_rounded, Offset(s.center.dx + 56, y), 34, white);
        // The bar: glass has a bright edge above and a faint one below.
        final bar = RRect.fromRectAndRadius(
            Rect.fromLTWH(s.left + 16, s.bottom - 62, s.width - 32, 44),
            const Radius.circular(22));
        canvas.drawRRect(
            bar,
            Paint()
              ..shader = LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [white.withValues(alpha: .20), white.withValues(alpha: .09)],
              ).createShader(bar.outerRect));
        canvas.drawRRect(
            bar.deflate(.5),
            Paint()
              ..style = PaintingStyle.stroke
              ..shader = LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  white.withValues(alpha: .62),
                  white.withValues(alpha: .10),
                  white.withValues(alpha: .36),
                ],
              ).createShader(bar.outerRect));
        final c = bar.center.dy;
        for (final (i, icon) in const [
          Icons.lyrics_rounded,
          Icons.shuffle_rounded,
          Icons.repeat_rounded,
          Icons.queue_music_rounded,
        ].indexed) {
          _icon(canvas, icon, Offset(bar.left + bar.width * (i + .5) / 4, c), 20,
              white.withValues(alpha: .92));
        }
      });

  @override
  bool shouldRepaint(_GlassPhone old) => old.black != black;
}

class _MaterialPhone extends CustomPainter {
  _MaterialPhone(this.scheme, {required this.black});
  final ColorScheme scheme;
  final bool black;

  @override
  void paint(Canvas canvas, Size size) => _shell(canvas, size, (s) {
        canvas.drawRect(
            s,
            Paint()
              ..color = black ? const Color(0xFF000000) : scheme.surfaceContainer);
        final art = Rect.fromCenter(
            center: Offset(s.center.dx, s.top + 44 + (s.width - 36) / 2),
            width: s.width - 30,
            height: s.width - 30);
        canvas.save();
        canvas.clipPath(_cookie(art));
        paintSampleCover(canvas, art);
        canvas.restore();
        final x = s.left + 20, w = s.width - 40;
        var y = s.top + 44 + (s.width - 36) + 22;
        TextStyle t(double size, Color c, FontWeight weight) => TextStyle(
            inherit: false,
            fontFamily: kM3FontFamily,
            fontSize: size,
            fontWeight: weight,
            fontVariations: [FontVariation.weight(weight.value.toDouble())],
            color: c);
        _words(canvas, 'Slow Tide', Offset(x, y),
            t(18, scheme.onSurface, FontWeight.w700), width: w);
        _words(canvas, 'Harbour Lights', Offset(x, y + 23),
            t(13, scheme.onSurfaceVariant, FontWeight.w500), width: w);
        y += 56;
        final done = w * .42;
        final wave = Path()..moveTo(x, y);
        for (var d = 0.0; d <= done; d += 2) {
          wave.lineTo(x + d, y + math.sin(d / 5.2) * 3.2);
        }
        final line = Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 4.5
          ..color = scheme.primary;
        canvas.drawPath(wave, line);
        canvas.drawLine(Offset(x + done + 12, y), Offset(x + w, y),
            line..color = scheme.secondaryContainer);
        canvas.drawLine(Offset(x + done + 5, y - 8), Offset(x + done + 5, y + 8),
            line..color = scheme.primary);
        // The button group: the middle one is the loud one.
        y += 42;
        void button(Rect r, double round, Color c, IconData icon, Color on) {
          canvas.drawRRect(RRect.fromRectAndRadius(r, Radius.circular(round)),
              Paint()..color = c);
          _icon(canvas, icon, r.center, 24, on);
        }

        button(Rect.fromLTWH(x, y - 25, 46, 50), 25, scheme.secondaryContainer,
            Icons.skip_previous_rounded, scheme.onSecondaryContainer);
        button(Rect.fromLTWH(x + 52, y - 25, w - 104, 50), 16, scheme.primary,
            Icons.pause_rounded, scheme.onPrimary);
        button(Rect.fromLTWH(x + w - 46, y - 25, 46, 50), 25,
            scheme.secondaryContainer, Icons.skip_next_rounded,
            scheme.onSecondaryContainer);
        final bar = Rect.fromLTWH(s.left + 16, s.bottom - 58, s.width - 32, 42);
        canvas.drawRRect(
            RRect.fromRectAndRadius(bar, const Radius.circular(21)),
            Paint()..color = scheme.surfaceContainerHighest);
        canvas.drawRRect(
            RRect.fromRectAndRadius(
                Rect.fromCenter(
                    center: Offset(bar.left + bar.width / 8, bar.center.dy),
                    width: 38,
                    height: 30),
                const Radius.circular(15)),
            Paint()..color = scheme.primaryContainer);
        for (final (i, icon) in const [
          Icons.lyrics_rounded,
          Icons.shuffle_rounded,
          Icons.repeat_rounded,
          Icons.queue_music_rounded,
        ].indexed) {
          _icon(
              canvas,
              icon,
              Offset(bar.left + bar.width * (i + .5) / 4, bar.center.dy),
              19,
              i == 0 ? scheme.onPrimaryContainer : scheme.onSurfaceVariant);
        }
      });

  /// Twelve soft scallops.
  static Path _cookie(Rect r) {
    final path = Path();
    for (var i = 0; i <= 240; i++) {
      final a = i / 240 * 2 * math.pi;
      final d = r.width / 2 * (.955 + .045 * math.cos(a * 12));
      final p = r.center + Offset(math.cos(a), math.sin(a)) * d;
      i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
    }
    return path..close();
  }

  @override
  bool shouldRepaint(_MaterialPhone old) =>
      old.scheme != scheme || old.black != black;
}

/// The ribbon at rest as the logo, for places outside the welcome.
class RibbonMark extends StatelessWidget {
  const RibbonMark({super.key, required this.width, this.ink = RibbonInk.ice});
  final double width;
  final RibbonInk ink;

  @override
  Widget build(BuildContext context) => CustomPaint(
      size: Size(width, width * .68), painter: _MarkPainter(ink));
}

class _MarkPainter extends CustomPainter {
  _MarkPainter(this.ink);
  final RibbonInk ink;

  @override
  void paint(Canvas canvas, Size size) => RibbonBrush().paint(
        canvas,
        RibbonPose.blank()
          ..copyFrom(RibbonPose.mark)
          ..place(size.width, size.center(Offset.zero)),
        ink,
        light: .25,
      );

  @override
  bool shouldRepaint(_MarkPainter old) => old.ink != ink;
}
