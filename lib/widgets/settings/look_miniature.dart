// lib/widgets/settings/look_miniature.dart
//
// A small live picture of the app as it is set up: the wash of the playing
// song's artwork (or the accent), a title in the chosen face and weight, and
// the glass dock with its accent play button, frosted or refracting as the
// Glass rendering setting resolves. Every change in Appearance is seen here.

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
  const LookMiniature({super.key, this.height = 156, this.radius = 22});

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
                ),
              ),
              builder: (context, colours, _) => LayoutBuilder(
                builder: (context, box) => _picture(
                  LookGeometry(Size(box.maxWidth, height)),
                  colours,
                  title,
                  amoled: look.amoled,
                  frosted: frosted,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _picture(
    LookGeometry g,
    LookColours colours,
    String title, {
    required bool amoled,
    required bool frosted,
  }) {
    final big = height >= 150;
    final glyph = g.pill.height * 0.48;
    Widget icon(IconData data, Offset centre, Color colour) => Positioned(
          left: centre.dx - glyph / 2,
          top: centre.dy - glyph / 2,
          child: Icon(data, size: glyph, color: colour),
        );

    return Stack(
      children: [
        Positioned.fill(
          child: CustomPaint(
            painter: LookPainter(
              colours: colours,
              amoled: amoled,
              frosted: frosted,
            ),
          ),
        ),
        Positioned(
          left: 18,
          right: 18,
          top: big ? 18 : 12,
          // A picture, not copy: it does not follow the system text size.
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textScaler: TextScaler.noScaling,
                style: AppFont.style(
                  color: Colors.white,
                  fontSize: big ? 27 : 22,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.7,
                  height: 1.2,
                ),
              ),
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
                  color: const Color(0xE6FFFFFF),
                  fontSize: big ? 15 : 13,
                  fontWeight: FontWeight.w600,
                  height: 1.3,
                ),
              ),
            ],
          ),
        ),
        icon(Icons.home_rounded, g.glyphCentre(0), colours.accent),
        icon(Icons.explore_outlined, g.glyphCentre(1), Colors.white),
        icon(Icons.library_music_outlined, g.glyphCentre(2), Colors.white),
        icon(Icons.search_rounded, g.search.center, Colors.white),
      ],
    );
  }
}
