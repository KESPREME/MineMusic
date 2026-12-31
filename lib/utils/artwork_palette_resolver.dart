import 'dart:async';
import 'dart:collection';
import 'dart:math';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:palette_generator/palette_generator.dart';

/// The finished color set an album, playlist or artist screen paints itself in.
/// Direct Flutter parity with BitChord's \ArtworkPalette.kt\.
@immutable
class ArtworkPalette {
  /// The page's background wash.
  final Color background;

  /// The colour the artwork's own bottom edge blurs down to.
  final Color wash;

  /// Fill for the glass buttons and chips that sit on [background].
  final Color elevated;

  /// The artwork's own colour, contrast-corrected — titles, icons, Play button.
  final Color accent;

  final Color onBackground;
  final Color onBackgroundVariant;
  final Color divider;

  const ArtworkPalette({
    required this.background,
    required this.wash,
    required this.elevated,
    required this.accent,
    required this.onBackground,
    required this.onBackgroundVariant,
    required this.divider,
  });

  /// BitChord default dark fallback palette when no artwork is loaded yet.
  static const ArtworkPalette defaultDark = ArtworkPalette(
    background: Color(0xFF0A080C),
    wash: Color(0xFF131018),
    elevated: Color(0xFF1D1824),
    accent: Color(0xFFFF5252),
    onBackground: Colors.white,
    onBackgroundVariant: Color(0xCCFFFFFF),
    divider: Color(0x1FFFFFFF),
  );
}

/// Helper that adjusts HSL values, matching BitChord's \withHsl\ in ArtworkPalette.kt.
Color _withHsl(
  Color color, {
  double Function(double)? saturation,
  double Function(double)? lightness,
}) {
  final hsl = HSLColor.fromColor(color);
  final newSat = saturation != null
      ? saturation(hsl.saturation).clamp(0.0, 1.0)
      : hsl.saturation;
  final newLight = lightness != null
      ? lightness(hsl.lightness).clamp(0.0, 1.0)
      : hsl.lightness;
  return hsl.withSaturation(newSat).withLightness(newLight).toColor();
}

/// Extracts and caches BitChord [ArtworkPalette] instances from artwork URLs.
///
/// The picture is decoded once, at [_kDecodeWidth], and quantised in a
/// background isolate: it happens while an album or artist page is sliding in,
/// and the UI isolate is also the audio thread.
class ArtworkPaletteResolver {
  static const int _kMaxCacheEntries = 128;
  static const int _kDecodeWidth = 128;
  static const Duration _kLoadTimeout = Duration(seconds: 4);

  /// Least recently read first.
  static final LinkedHashMap<String, ArtworkPalette> _cache = LinkedHashMap();
  static final Map<String, Future<ArtworkPalette>> _inFlight = {};

  /// Test seam: the picture behind a URL.
  @visibleForTesting
  static ImageProvider Function(String url)? debugProvider;

  @visibleForTesting
  static void debugClear() {
    _cache.clear();
    _inFlight.clear();
  }

  /// Synchronously returns cached palette if previously extracted.
  static ArtworkPalette? getCached(String? imageUrl) {
    if (imageUrl == null || imageUrl.isEmpty) return null;
    final hit = _cache.remove(imageUrl);
    if (hit != null) _cache[imageUrl] = hit;
    return hit;
  }

  /// Manually seeds the cache (e.g. for testing or pre-warmed art).
  static void putCached(String imageUrl, ArtworkPalette palette) {
    _cache.remove(imageUrl);
    _cache[imageUrl] = palette;
    while (_cache.length > _kMaxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
  }

  /// Extracts [ArtworkPalette] from [imageUrl] asynchronously.
  /// If cached, returns immediately. Calls that overlap share one extraction.
  /// A failure answers [ArtworkPalette.defaultDark] and is not remembered.
  static Future<ArtworkPalette> resolve(
    String? imageUrl, {
    bool dark = true,
  }) {
    if (imageUrl == null || imageUrl.isEmpty) {
      return Future.value(ArtworkPalette.defaultDark);
    }

    final cached = getCached(imageUrl);
    if (cached != null) return Future.value(cached);

    final key = '$dark|$imageUrl';
    return _inFlight[key] ??= _extract(imageUrl, dark).whenComplete(() {
      _inFlight.remove(key); // block body: must not return a Future
    });
  }

  static Future<ArtworkPalette> _extract(String imageUrl, bool dark) async {
    try {
      final (rgba, width, height) = await _decodeSmall(imageUrl);
      final palette =
          await compute(_paletteInBackground, (rgba, width, height, dark));
      if (palette == null) return ArtworkPalette.defaultDark;
      putCached(imageUrl, palette);
      return palette;
    } catch (_) {
      return ArtworkPalette.defaultDark;
    }
  }

  /// The picture's RGBA bytes, [_kDecodeWidth] wide (never scaled up).
  static Future<(Uint8List, int, int)> _decodeSmall(String imageUrl) =>
      pixelsOf(ResizeImage(
        debugProvider?.call(imageUrl) ?? CachedNetworkImageProvider(imageUrl),
        width: _kDecodeWidth,
      ));

  /// The RGBA bytes of [provider]'s picture, for a background isolate to count.
  static Future<(Uint8List, int, int)> pixelsOf(ImageProvider provider) async {
    final stream = provider.resolve(ImageConfiguration.empty);
    final loaded = Completer<ImageInfo>();
    final listener = ImageStreamListener(
      (info, _) {
        if (loaded.isCompleted) {
          info.dispose();
        } else {
          loaded.complete(info);
        }
      },
      onError: (error, stack) {
        if (!loaded.isCompleted) loaded.completeError(error, stack);
      },
    );
    stream.addListener(listener);
    try {
      final info = await loaded.future.timeout(_kLoadTimeout);
      try {
        final data = await info.image.toByteData();
        if (data == null) throw StateError('No pixels for $provider');
        return (
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          info.image.width,
          info.image.height,
        );
      } finally {
        info.dispose();
      }
    } catch (_) {
      // Or the image cache hands the same failed load to the next attempt.
      unawaited(provider.evict());
      rethrow;
    } finally {
      stream.removeListener(listener);
    }
  }

  static Future<ArtworkPalette?> _paletteInBackground(
          (Uint8List, int, int, bool) picture) =>
      paletteFromPixels(picture.$1, picture.$2, picture.$3, dark: picture.$4);

  /// The palette of an RGBA picture, or null when it has no colour at all.
  /// Pure Dart: it runs in a background isolate.
  @visibleForTesting
  static Future<ArtworkPalette?> paletteFromPixels(
    Uint8List rgba,
    int width,
    int height, {
    bool dark = true,
  }) async {
    final picture = EncodedImage(
      rgba.buffer.asByteData(rgba.offsetInBytes, rgba.lengthInBytes),
      width: width,
      height: height,
    );

    // BitChord ArtworkPalette.kt parity: clear filters so near-red/orange/skin/sand tones
    // (e.g. The Slow Rush) and monochrome black/white sleeves are not discarded.
    final paletteGen = await PaletteGenerator.fromByteData(
      picture,
      maximumColorCount: 24,
      filters: const [],
    );

    final colors = paletteGen.paletteColors;
    if (colors.isEmpty) return null;

    // 1. Dominant: Swatch with maximum population
    var dominantSwatch = colors.first;
    for (final swatch in colors) {
      if (swatch.population > dominantSwatch.population) {
        dominantSwatch = swatch;
      }
    }

    // 2. Vibrant: Score saturation against sqrt(population)
    // BitChord: hsl[1] * sqrt(swatch.population.toFloat())
    var vibrantSwatch = colors.first;
    var maxVibrantScore = -1.0;
    for (final swatch in colors) {
      final hsl = HSLColor.fromColor(swatch.color);
      final score = hsl.saturation * sqrt(swatch.population);
      if (score > maxVibrantScore) {
        maxVibrantScore = score;
        vibrantSwatch = swatch;
      }
    }

    final dominantColor = dominantSwatch.color;
    final vibrantColor = vibrantSwatch.color;

    // 3. Bottom edge color (BitChord bottomEdgeColor parity):
    // Calculate the arithmetic mean of the bottom 18% band of the artwork.
    // With filters: const [], desert sand, warm earth, or monochrome edges are never rejected.
    //
    // The band is rows 104-128 of a 128-wide picture, scaled by the width. A
    // picture wider than it is tall has no such rows, and its edge is the
    // dominant colour.
    Color edgeColor = dominantColor;
    final scale = width / 128;
    final band = Rect.fromLTRB(0, 104 * scale, width.toDouble(), width.toDouble());
    if (band.bottom <= height) {
      final edgeGen = await PaletteGenerator.fromByteData(
        picture,
        region: band,
        maximumColorCount: 8,
        filters: const [],
      );

      if (edgeGen.paletteColors.isNotEmpty) {
        double totalWeight = 0;
        double r = 0, g = 0, b = 0;
        for (final pc in edgeGen.paletteColors) {
          final w = pc.population.toDouble();
          r += pc.color.r * 255.0 * w;
          g += pc.color.g * 255.0 * w;
          b += pc.color.b * 255.0 * w;
          totalWeight += w;
        }
        if (totalWeight > 0) {
          edgeColor = Color.fromARGB(
            255,
            (r / totalWeight).round().clamp(0, 255),
            (g / totalWeight).round().clamp(0, 255),
            (b / totalWeight).round().clamp(0, 255),
          );
        }
      }
    }

    return fromColors(
      dominantColor,
      vibrantColor: vibrantColor,
      edgeColor: edgeColor,
      dark: dark,
    );
  }

  /// Generates an [ArtworkPalette] directly from dominant, vibrant, and edge colors.
  static ArtworkPalette fromColors(
    Color dominantColor, {
    Color? vibrantColor,
    Color? edgeColor,
    bool dark = true,
  }) {
    final effectiveVibrant = vibrantColor ?? dominantColor;
    final effectiveEdge = edgeColor ?? dominantColor;

    final domHsl = HSLColor.fromColor(dominantColor);
    final isDomMono = domHsl.saturation < 0.05;

    final edgeHsl = HSLColor.fromColor(effectiveEdge);
    final isEdgeMono = edgeHsl.saturation < 0.05;

    return dark
        ? ArtworkPalette(
            background: _withHsl(
              dominantColor,
              saturation: (s) => isDomMono ? 0.0 : s.clamp(0.20, 0.62),
              lightness: (_) => 0.13,
            ),
            wash: _withHsl(
              effectiveEdge,
              saturation: (s) => isEdgeMono ? 0.0 : s.clamp(0.18, 0.58),
              lightness: (l) => l.clamp(0.14, 0.24),
            ),
            elevated: _withHsl(
              dominantColor,
              saturation: (s) => isDomMono ? 0.0 : s.clamp(0.20, 0.62),
              lightness: (_) => 0.22,
            ),
            accent: _withHsl(
              effectiveVibrant,
              saturation: (s) => s.clamp(0.55, 1.0),
              lightness: (l) => l.clamp(0.62, 0.78),
            ),
            onBackground: Colors.white,
            onBackgroundVariant: Colors.white.withValues(alpha: 0.80),
            divider: Colors.white.withValues(alpha: 0.12),
          )
        : ArtworkPalette(
            background: _withHsl(
              dominantColor,
              saturation: (s) => isDomMono ? 0.0 : s.clamp(0.14, 0.50),
              lightness: (_) => 0.91,
            ),
            wash: _withHsl(
              effectiveEdge,
              saturation: (s) => isEdgeMono ? 0.0 : s.clamp(0.12, 0.46),
              lightness: (l) => l.clamp(0.78, 0.90),
            ),
            elevated: _withHsl(
              dominantColor,
              saturation: (s) => isDomMono ? 0.0 : s.clamp(0.14, 0.50),
              lightness: (_) => 0.83,
            ),
            accent: _withHsl(
              effectiveVibrant,
              saturation: (s) => s.clamp(0.55, 1.0),
              lightness: (l) => l.clamp(0.30, 0.44),
            ),
            onBackground: Colors.black,
            onBackgroundVariant: Colors.black.withValues(alpha: 0.70),
            divider: Colors.black.withValues(alpha: 0.10),
          );
  }
}
