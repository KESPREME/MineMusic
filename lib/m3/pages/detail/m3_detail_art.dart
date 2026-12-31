import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show Uint8List, compute;
import 'package:flutter/material.dart';
import 'package:palette_generator/palette_generator.dart';

import '../../../utils/app_image_cache.dart';
import '../../../utils/artwork_palette_resolver.dart';
import '../../../utils/image_quality_utils.dart';
import '../../../widgets/fallback_network_image.dart';
import '../../../widgets/picture_flight.dart';
import '../../../widgets/playlist/playlist_cover.dart' show isLocalImagePath;
import '../../player/m3_album_scope.dart' show m3PictureColours;
import '../../theme/m3_theme.dart';
import '../../tokens/m3_color.dart';
import '../m3_art.dart';

typedef _Seed = ({Color seed, bool monochrome});

/// A cover at card size: the entry a card and its page share. Another [width]
/// is a picture of its own.
ImageProvider? m3CardImage(String url,
    {int width = AppImageCache.cardMemCache}) {
  if (url.isEmpty) return null;
  if (isLocalImagePath(url)) {
    final path = url.startsWith('file:') ? Uri.parse(url).toFilePath() : url;
    return ResizeImage(FileImage(File(path)),
        width: width);
  }
  return FallbackNetworkImage.providerFor(url, memCacheWidth: width);
}

/// The sharper picture of a header, where the link can be asked for one.
ImageProvider? m3SharpImage(String url, {int width = _sharpWidth}) =>
    url.isEmpty || isLocalImagePath(url)
        ? null
        : FallbackNetworkImage.providerFor(
            ImageQualityUtils.getHighResArtwork(url),
            memCacheWidth: width);

const int _sharpWidth = 1080;

/// The picture of the tile that opened this page, if one did: a header lies
/// it under its own, so that it has a picture from the moment of landing.
Widget? m3Tapped(BuildContext context) {
  final flight = PictureFlightScope.maybeOf(context);
  final picture = flight?.source.picture;
  if (picture == null) return null;
  final child = Builder(builder: picture);
  return flight!.themes?.wrap(child) ?? child;
}

/// A cover filling its box. The card's picture shows at once; a sharper one
/// lands on top of it.
class M3CoverImage extends StatelessWidget {
  const M3CoverImage(this.url,
      {super.key,
      this.large = false,
      this.icon = Icons.album_rounded,
      this.alignment = Alignment.center,
      this.under,
      this.sharpWidth = _sharpWidth});

  final String url;
  final bool large;

  /// The pixels across the box of a [large] cover; at card size or under, the
  /// card's picture is all there is to show.
  final int sharpWidth;
  final IconData icon;
  final Alignment alignment;

  /// Shows until the picture of [url] is there.
  final Widget? under;

  /// The tile's picture is a square: it is cropped as the header's own is.
  Widget _placed(Widget under) => alignment == Alignment.center
      ? under
      : FittedBox(
          fit: BoxFit.cover,
          alignment: alignment,
          clipBehavior: Clip.hardEdge,
          child: SizedBox.square(dimension: 240, child: under),
        );

  @override
  Widget build(BuildContext context) {
    final under = this.under;
    // As every card shows it, so that a page opens with its picture there.
    final card = M3Art(url,
        icon: icon,
        alignment: alignment,
        bare: under != null && url.isNotEmpty);
    final sharp = large && sharpWidth > AppImageCache.cardMemCache
        ? m3SharpImage(url, width: sharpWidth)
        : null;
    if (under == null && sharp == null) return card;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (under != null) _placed(under),
        if (under == null || url.isNotEmpty) card,
        if (sharp != null)
          Image(
            image: sharp,
            fit: BoxFit.cover,
            alignment: alignment,
            gaplessPlayback: true,
            excludeFromSemantics: true,
            errorBuilder: (_, __, ___) => const SizedBox.shrink(),
          ),
      ],
    );
  }
}

/// Four covers as one.
class M3Mosaic extends StatelessWidget {
  const M3Mosaic(this.urls, {super.key, this.large = false, this.under});

  final List<String> urls;
  final bool large;

  /// Shows until the pictures are there.
  final Widget? under;

  @override
  Widget build(BuildContext context) {
    final under = this.under;
    if (urls.length < 4) {
      return M3CoverImage(urls.isEmpty ? '' : urls.first,
          large: large, icon: Icons.queue_music_rounded, under: under);
    }
    // Each quarter is decoded for its own size, not for the whole header's.
    final grid = !large
        ? _grid(_sharpWidth)
        : LayoutBuilder(builder: (context, box) {
            final side = math.max(box.maxWidth, box.maxHeight) /
                2 *
                MediaQuery.devicePixelRatioOf(context);
            return _grid(side < _sharpWidth ? side.ceil() : _sharpWidth);
          });
    return under == null
        ? grid
        : Stack(fit: StackFit.expand, children: [under, grid]);
  }

  Widget _grid(int sharpWidth) {
    final bare = under == null ? null : const SizedBox.shrink();
    Widget cell(int i) => Expanded(
        child: M3CoverImage(urls[i],
            large: large, under: bare, sharpWidth: sharpWidth));
    Widget row(int a, int b) => Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [cell(a), cell(b)],
          ),
        );
    return Column(children: [row(0, 1), row(2, 3)]);
  }
}

/// Colours [child] by the cover at [url]. Until it has been read the app's
/// colours stay, then they cross over once.
class M3CoverScope extends StatefulWidget {
  const M3CoverScope(
      {super.key, required this.url, this.hint, required this.child});

  final String url;

  /// The picture's colour as its source tells it, for while the picture
  /// itself has not been read.
  final Color? hint;
  final Widget child;

  /// Reads the colours of [url], drawn by [image], ahead of the scope that
  /// will show it, so that picture and colours change together.
  static Future<void> prepare(String url, ImageProvider image) async {
    if (_M3CoverScopeState._seeds.containsKey(url)) return;
    try {
      await _M3CoverScopeState._readSeed(url, ResizeImage(image, width: _M3CoverScopeState._width));
    } catch (_) {
      // The scope reads it itself, or keeps the colours it has.
    }
  }

  @visibleForTesting
  static bool debugKnows(String url) =>
      _M3CoverScopeState._seeds.containsKey(url);

  /// Reads the colours of [url] ahead of the page that will take them.
  static void warm(String url) {
    if (_M3CoverScopeState._seeds.containsKey(url)) return;
    final image = m3CardImage(url, width: _M3CoverScopeState._width);
    if (image != null) {
      _M3CoverScopeState._readSeed(url, image).ignore();
    }
  }

  @override
  State<M3CoverScope> createState() => _M3CoverScopeState();
}

class _M3CoverScopeState extends State<M3CoverScope> {
  static final Map<String, _Seed> _seeds = {};
  static final Map<String, Future<_Seed>> _reading = {};
  static const int _kept = 30;

  /// Small: every pixel is counted.
  static const int _width = 100;

  _Seed? _seed;
  (_Seed, Brightness)? _schemed;
  ColorScheme? _scheme;

  @override
  void initState() {
    super.initState();
    _read();
  }

  @override
  void didUpdateWidget(M3CoverScope old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url) _read();
  }

  Future<void> _read() async {
    final url = widget.url;
    final kept = _seeds[url];
    if (kept != null) {
      _seed = kept;
      return;
    }
    final image = m3CardImage(url, width: _width);
    if (image == null) return;
    try {
      final seed = await _readSeed(url, image);
      if (mounted && widget.url == url) setState(() => _seed = seed);
    } catch (_) {
      // No colours of its own: the app's stay.
    }
  }

  static Future<_Seed> _readSeed(String url, ImageProvider image) =>
      _reading[url] ??= _count(url, image).whenComplete(() {
        _reading.remove(url); // block body: must not return a Future
      });

  // Counted in the background: a page is flying in meanwhile.
  static Future<_Seed> _count(String url, ImageProvider image) async {
    final seed = await compute(
        _seedOf, await ArtworkPaletteResolver.pixelsOf(image));
    if (_seeds.length >= _kept) _seeds.remove(_seeds.keys.first);
    return _seeds[url] = seed;
  }

  static Future<_Seed> _seedOf((Uint8List, int, int) picture) async {
    final (rgba, width, height) = picture;
    final palette = await PaletteGenerator.fromByteData(
      EncodedImage(
          rgba.buffer.asByteData(rgba.offsetInBytes, rgba.lengthInBytes),
          width: width,
          height: height),
      maximumColorCount: 15,
    );
    return seedFromPalette(palette.paletteColors);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final hint = widget.hint;
    final seed = _seed ??
        (hint == null ? null : (seed: hint, monochrome: false));
    if (seed == null || !m3PictureColours(context)) {
      return M3AlbumTheme(scheme: colors, child: widget.child);
    }
    if (_schemed != (seed, colors.brightness)) {
      _schemed = (seed, colors.brightness);
      _scheme = schemeFromSeed(seed.seed, colors.brightness,
          monochrome: seed.monochrome);
    }
    return M3AlbumTheme(scheme: _scheme!, child: widget.child);
  }
}
