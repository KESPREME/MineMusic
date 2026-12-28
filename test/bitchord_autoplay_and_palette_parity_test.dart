import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/widgets/bitchord_detail/artwork_wash.dart';
import 'package:music_streaming_app/utils/artwork_palette_resolver.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BitChord Detail Screen Wash & Frosted Bar Parity Tests', () {
    testWidgets('ArtworkWash renders CustomPaint painter and never spawns blurred image', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ArtworkWash(
              backgroundColor: Color(0xFF101416),
              washColor: Color(0xFF1C272B),
              accentColor: Color(0xFF2E4E54),
              elevatedColor: Color(0xFF182226),
              imageUrl: 'https://example.com/album.jpg',
            ),
          ),
        ),
      );

      // ArtworkWash must render a CustomPaint
      expect(find.byType(CustomPaint), findsWidgets);

      // It must NOT contain ImageFiltered or Image widgets (which cause white wash out on light covers)
      expect(find.byType(ImageFiltered), findsNothing);
      expect(find.byType(Image), findsNothing);
    });
  });

  group('BitChord Palette & Fallback Tests', () {
    test('ArtworkPalette.defaultDark returns cohesive dark palette', () {
      const defaultDark = ArtworkPalette.defaultDark;
      expect(defaultDark.background, const Color(0xFF0A080C));
      expect(defaultDark.wash, const Color(0xFF131018));
      expect(defaultDark.accent, const Color(0xFFFF5252));
    });

    test('ArtworkPaletteResolver.fromColors resolves dark palette with dark theme parity', () {
      final palette = ArtworkPaletteResolver.fromColors(
        const Color(0xFF1A3B44),
        vibrantColor: const Color(0xFF2E6573),
        dark: true,
      );
      expect(palette.accent, isNotNull);
      expect(palette.background.computeLuminance(), lessThan(0.06));
    });

    test('ArtworkPaletteResolver.fromColors preserves sleek charcoal for monochrome art', () {
      // Greyscale / monochrome photo (e.g. B&W artist portrait like Tame Impala)
      const monoGrey = Color(0xFF404040);
      final palette = ArtworkPaletteResolver.fromColors(
        monoGrey,
        vibrantColor: monoGrey,
        edgeColor: monoGrey,
        dark: true,
      );
      final hsl = HSLColor.fromColor(palette.background);
      // Saturation must stay 0.0 (sleek charcoal) instead of being forced into muddy reddish-brown
      expect(hsl.saturation, equals(0.0));
      expect(hsl.lightness, closeTo(0.13, 0.01));
    });

    test('ArtworkPaletteResolver.fromColors extracts rich warm tones for terracotta/sand art', () {
      // Warm terracotta/sand (e.g. The Slow Rush)
      const terracotta = Color(0xFFB8452B);
      const sandEdge = Color(0xFFD49B6A);
      final palette = ArtworkPaletteResolver.fromColors(
        terracotta,
        vibrantColor: terracotta,
        edgeColor: sandEdge,
        dark: true,
      );
      final hsl = HSLColor.fromColor(palette.background);
      expect(hsl.saturation, greaterThan(0.19));
      expect(hsl.lightness, closeTo(0.13, 0.01));
    });
  });
}
