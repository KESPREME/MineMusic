// The palette is now quantised once, small, in a background isolate. These hold
// it to the colours the old path gave, and to its cache behaving.

import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/utils/artwork_palette_resolver.dart';
import 'package:palette_generator/palette_generator.dart';

Future<Uint8List> _png(int width, int height, void Function(Canvas) paint) async {
  final recorder = ui.PictureRecorder();
  paint(Canvas(recorder));
  final image = await recorder.endRecording().toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
}

void _fill(Canvas canvas, Rect rect, Color color) =>
    canvas.drawRect(rect, Paint()..color = color..isAntiAlias = false);

/// Blocks of the given colours in rows, the last one across the bottom band.
Future<Uint8List> _blocks(int width, int height, List<Color> colors) =>
    _png(width, height, (canvas) {
      final h = height / colors.length;
      for (var i = 0; i < colors.length; i++) {
        _fill(canvas, Rect.fromLTWH(0, i * h, width.toDouble(), h), colors[i]);
      }
    });

/// A gradient under seeded speckles: many colours, so the quantiser has to cut.
Future<Uint8List> _noisy(int width, int height, int seed) =>
    _png(width, height, (canvas) {
      final rect = Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
      canvas.drawRect(
        rect,
        Paint()
          ..shader = ui.Gradient.linear(rect.topLeft, rect.bottomRight,
              const [Color(0xFF2B1B5E), Color(0xFFD98A3C)]),
      );
      final random = Random(seed);
      for (var i = 0; i < 1500; i++) {
        _fill(
          canvas,
          Rect.fromLTWH(random.nextInt(width).toDouble(),
              random.nextInt(height).toDouble(), 2, 2),
          Color(0xFF000000 | random.nextInt(0xFFFFFF)),
        );
      }
    });

/// The resolver's algorithm as it was before: two passes over the picture as
/// the provider gives it.
Future<ArtworkPalette> _oldPath(ImageProvider provider) async {
  final paletteGen = await PaletteGenerator.fromImageProvider(
    provider,
    size: const Size(128, 128),
    maximumColorCount: 24,
    filters: const [],
  );
  final colors = paletteGen.paletteColors;
  var dominant = colors.first;
  for (final swatch in colors) {
    if (swatch.population > dominant.population) dominant = swatch;
  }
  var vibrant = colors.first;
  var best = -1.0;
  for (final swatch in colors) {
    final score =
        HSLColor.fromColor(swatch.color).saturation * sqrt(swatch.population);
    if (score > best) {
      best = score;
      vibrant = swatch;
    }
  }
  var edge = dominant.color;
  try {
    final edgeGen = await PaletteGenerator.fromImageProvider(
      provider,
      size: const Size(128, 128),
      region: const Rect.fromLTWH(0, 104, 128, 24),
      maximumColorCount: 8,
      filters: const [],
    );
    if (edgeGen.paletteColors.isNotEmpty) {
      double total = 0, r = 0, g = 0, b = 0;
      for (final pc in edgeGen.paletteColors) {
        final w = pc.population.toDouble();
        r += pc.color.r * 255.0 * w;
        g += pc.color.g * 255.0 * w;
        b += pc.color.b * 255.0 * w;
        total += w;
      }
      edge = Color.fromARGB(255, (r / total).round(), (g / total).round(),
          (b / total).round());
    }
  } catch (_) {
    edge = dominant.color;
  }
  return ArtworkPaletteResolver.fromColors(dominant.color,
      vibrantColor: vibrant.color, edgeColor: edge);
}

List<Color> _colorsOf(ArtworkPalette p) => [
      p.background,
      p.wash,
      p.elevated,
      p.accent,
      p.onBackground,
      p.onBackgroundVariant,
      p.divider,
    ];

/// A provider keyed by its URL, like the network one, whose load is scripted.
class _ScriptedImage extends ImageProvider<_ScriptedImage> {
  _ScriptedImage(this.url, this.load);

  final String url;
  final Future<Uint8List> Function() load;

  @override
  Future<_ScriptedImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
          _ScriptedImage key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(
        codec: load().then((bytes) async =>
            decode(await ui.ImmutableBuffer.fromUint8List(bytes))),
        scale: 1,
      );

  @override
  bool operator ==(Object other) => other is _ScriptedImage && other.url == url;

  @override
  int get hashCode => url.hashCode;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    ArtworkPaletteResolver.debugClear();
    imageCache.clear();
    imageCache.clearLiveImages();
  });

  tearDown(() => ArtworkPaletteResolver.debugProvider = null);

  group('same colours as the two passes on the UI isolate', () {
    const warm = [
      Color(0xFFB4532A),
      Color(0xFFE8C9A0),
      Color(0xFF1F3B73),
      Color(0xFFC2A878),
    ];
    final pictures = <String, Future<Uint8List> Function()>{
      'square blocks': () => _blocks(128, 128, warm),
      'square noise': () => _noisy(128, 128, 7),
      'small, not scaled up': () => _noisy(96, 96, 11),
      'monochrome': () => _blocks(128, 128,
          const [Color(0xFF000000), Color(0xFF808080), Color(0xFFFFFFFF)]),
      'portrait': () => _noisy(128, 200, 3),
      'landscape': () => _noisy(128, 85, 5),
      // Larger than the decode: flat areas come through the downscale whole.
      'large square blocks': () => _blocks(512, 512, warm),
      'large landscape blocks': () => _blocks(1280, 800, warm),
    };

    pictures.forEach((name, build) {
      test(name, () async {
        final bytes = await build();
        final before = await _oldPath(MemoryImage(bytes));

        ArtworkPaletteResolver.debugProvider = (_) => MemoryImage(bytes);
        final after = await ArtworkPaletteResolver.resolve('art:$name');

        expect(_colorsOf(after), _colorsOf(before));
        expect(ArtworkPaletteResolver.getCached('art:$name'), same(after));
      });
    });
  });

  test('two calls for one picture share one extraction', () async {
    final bytes = await _noisy(128, 128, 1);
    var loads = 0;
    ArtworkPaletteResolver.debugProvider = (url) => _ScriptedImage(url, () async {
          loads++;
          return bytes;
        });

    final first = ArtworkPaletteResolver.resolve('art:shared');
    final second = ArtworkPaletteResolver.resolve('art:shared');

    expect(identical(first, second), isTrue);
    expect(await first, same(await second));
    expect(loads, 1);
  });

  test('a failure is not remembered: the next call loads again', () async {
    final bytes = await _noisy(128, 128, 2);
    var loads = 0;
    ArtworkPaletteResolver.debugProvider = (url) => _ScriptedImage(url, () async {
          if (loads++ == 0) throw StateError('offline');
          return bytes;
        });

    final failed = await ArtworkPaletteResolver.resolve('art:flaky');
    expect(failed, same(ArtworkPalette.defaultDark));
    expect(ArtworkPaletteResolver.getCached('art:flaky'), isNull);

    final ok = await ArtworkPaletteResolver.resolve('art:flaky');
    expect(ok, isNot(same(ArtworkPalette.defaultDark)));
    expect(loads, 2);
  });

  test('reading a palette keeps it: the least recently read goes first', () {
    for (var i = 0; i < 128; i++) {
      ArtworkPaletteResolver.putCached('art:$i', ArtworkPalette.defaultDark);
    }
    expect(ArtworkPaletteResolver.getCached('art:0'), isNotNull);

    ArtworkPaletteResolver.putCached('art:new', ArtworkPalette.defaultDark);

    expect(ArtworkPaletteResolver.getCached('art:0'), isNotNull);
    expect(ArtworkPaletteResolver.getCached('art:1'), isNull);
  });
}
