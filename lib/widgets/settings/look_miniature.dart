// lib/widgets/settings/look_miniature.dart
//
// A small live picture of the app as it is set up: the wash of the playing
// song's artwork (or the accent), a title in the chosen face and weight, three
// covers and the glass bar across them, frosted or refracting as the Glass
// rendering setting resolves. Every change in Appearance is seen here, and
// crosses over rather than jumping.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../design/glass/chrome_glass.dart';
import '../../design/tokens/motion.dart';
import '../../providers/accent_controller.dart';
import '../../providers/music_provider.dart';
import '../../providers/theme_provider.dart';
import '../../theme/app_font.dart';
import 'look_painter.dart';

class LookMiniature extends StatelessWidget {
  const LookMiniature({super.key, this.height = 208, this.radius = 24});

  final double height;
  final double radius;

  static const String fallbackTitle = 'Aa  Mine Music';

  @override
  Widget build(BuildContext context) {
    final song = context.select<MusicProvider,
        ({String? title, Color? dominant, Color? vibrant})>((p) => (
          title: p.currentTrack?.trackName,
          dominant: p.paletteGenerator?.dominantColor?.color,
          vibrant: p.paletteGenerator?.vibrantColor?.color,
        ));
    final look = context.select<ThemeProvider,
        ({bool amoled, GlassRendering glass, String family, int weight})>(
      (t) => (
        amoled: t.isAmoled,
        glass: t.glassRendering,
        family: t.fontFamily,
        weight: t.fontWeightDelta,
      ),
    );
    final accent = context.select<AccentController, Color>((a) => a.accent);
    final frosted = ChromeGlassSpec.resolve(
            amoled: look.amoled, rendering: look.glass)
        .frosted;
    final title = (song.title == null || song.title!.trim().isEmpty)
        ? fallbackTitle
        : song.title!;

    return RepaintBoundary(
      child: ExcludeSemantics(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: SizedBox(
            height: height,
            width: double.infinity,
            child: TweenAnimationBuilder<LookColours>(
              duration: Motion.resolve(context, Motion.emphasized),
              curve: Motion.standard,
              tween: LookColoursTween(
                end: LookColours(
                  accent: accent,
                  washA: song.dominant ?? accent,
                  washB: song.vibrant ?? accent,
                  black: look.amoled ? 1 : 0,
                  frost: frosted ? 1 : 0,
                ),
              ),
              builder: (context, colours, _) => LayoutBuilder(
                builder: (context, box) => _picture(
                  context,
                  LookGeometry(Size(box.maxWidth, height)),
                  colours,
                  title,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _picture(
    BuildContext context,
    LookGeometry g,
    LookColours colours,
    String title,
  ) {
    final glyph = g.bar.height * 0.46;
    Widget icon(IconData data, int place, Color colour) {
      final centre = g.glyphCentre(place);
      return Positioned(
        left: centre.dx - glyph / 2,
        top: centre.dy - glyph / 2,
        child: Icon(data, size: glyph, color: colour),
      );
    }

    return Stack(
      children: [
        Positioned.fill(
          child: CustomPaint(painter: LookPainter(colours: colours)),
        ),
        Positioned(
          left: LookGeometry.pad,
          right: LookGeometry.pad,
          top: g.big ? 16 : 12,
          // A picture, not copy: it does not follow the system text size.
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // The weight and the face cross over like the colours do.
              TweenAnimationBuilder<TextStyle>(
                duration: Motion.resolve(context, Motion.emphasized),
                curve: Motion.standard,
                tween: TextStyleTween(
                  end: AppFont.style(
                    color: Colors.white,
                    fontSize: g.big ? 28 : 24,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.7,
                    height: 1.25,
                  ),
                ),
                builder: (context, style, _) => Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textScaler: TextScaler.noScaling,
                  style: style,
                ),
              ),
              SizedBox(height: g.big ? 4 : 0),
              // A lyric mid-line: the words sung, and the words to come.
              Text.rich(
                const TextSpan(
                  text: 'Sing the part ',
                  children: [
                    TextSpan(
                      text: 'you love',
                      style: TextStyle(color: Color(0x66FFFFFF)),
                    ),
                  ],
                ),
                maxLines: 1,
                textScaler: TextScaler.noScaling,
                style: AppFont.style(
                  color: const Color(0xF2FFFFFF),
                  fontSize: g.big ? 16 : 14,
                  fontWeight: FontWeight.w600,
                  height: 1.25,
                ),
              ),
            ],
          ),
        ),
        icon(Icons.home_rounded, 0, colours.accent),
        icon(Icons.explore_outlined, 1, Colors.white),
        icon(Icons.library_music_outlined, 2, Colors.white),
        icon(Icons.search_rounded, 3, Colors.white),
      ],
    );
  }
}
