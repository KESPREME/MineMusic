import 'dart:io';

import 'package:flutter/material.dart';
import 'package:palette_generator/palette_generator.dart';

import '../../../utils/app_image_cache.dart';
import '../../../utils/image_quality_utils.dart';
import '../../../widgets/fallback_network_image.dart';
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

/// A cover filling its box. The card's picture shows at once; a sharper one
/// lands on top of it.
class M3CoverImage extends StatelessWidget {
  const M3CoverImage(this.url,
      {super.key,
      this.large = false,
      this.icon = Icons.album_rounded,
      this.alignment = Alignment.center});

  final String url;
  final bool large;
  final IconData icon;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) {
    // As every card shows it, so that a page opens with its picture there.
    final card = M3Art(url, icon: icon, alignment: alignment);
    if (!large || url.isEmpty || isLocalImagePath(url)) return card;
    final sharp = ImageQualityUtils.getHighResArtwork(url);
    return Stack(
      fit: StackFit.expand,
      children: [
        card,
        Image(
          image: FallbackNetworkImage.providerFor(sharp, memCacheWidth: 1080),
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
  const M3Mosaic(this.urls, {super.key, this.large = false});

  final List<String> urls;
  final bool large;

  @override
  Widget build(BuildContext context) {
    if (urls.length < 4) {
      return M3CoverImage(urls.isEmpty ? '' : urls.first,
          large: large, icon: Icons.queue_music_rounded);
    }
    Widget row(int a, int b) => Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: M3CoverImage(urls[a], large: large)),
              Expanded(child: M3CoverImage(urls[b], large: large)),
            ],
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
      await _M3CoverScopeState._readSeed(url, ResizeImage(image, width: 100));
    } catch (_) {
      // The scope reads it itself, or keeps the colours it has.
    }
  }

  @override
  State<M3CoverScope> createState() => _M3CoverScopeState();
}

class _M3CoverScopeState extends State<M3CoverScope> {
  static final Map<String, _Seed> _seeds = {};
  static const int _kept = 30;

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
    // Small: every pixel is counted on the thread that draws.
    final image = m3CardImage(url, width: 100);
    if (image == null) return;
    try {
      final seed = await _readSeed(url, image);
      if (mounted && widget.url == url) setState(() => _seed = seed);
    } catch (_) {
      // No colours of its own: the app's stay.
    }
  }

  static Future<_Seed> _readSeed(String url, ImageProvider image) async {
    final palette = await PaletteGenerator.fromImageProvider(image,
        maximumColorCount: 15);
    final seed = seedFromPalette(palette.paletteColors);
    if (_seeds.length >= _kept) _seeds.remove(_seeds.keys.first);
    return _seeds[url] = seed;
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
