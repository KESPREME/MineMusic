import 'dart:io';

import 'package:flutter/material.dart';

import '../../utils/app_image_cache.dart';
import '../../widgets/fallback_network_image.dart';
import '../components/m3_initial_art.dart';

/// A cover filling its box, with a plain tonal face until it arrives.
class M3Art extends StatelessWidget {
  const M3Art(this.url,
      {super.key,
      this.icon = Icons.music_note_rounded,
      this.initial,
      this.alignment = Alignment.center,
      this.width = AppImageCache.cardMemCache,
      this.bare = false});

  final String url;
  final IconData icon;

  /// Draws nothing until the picture is there: something lies under it.
  final bool bare;

  /// Stands in with its first letter instead of [icon].
  final String? initial;

  /// Which part shows when the picture is cut.
  final Alignment alignment;

  /// How wide it is decoded, in pixels. At the card size a page that opens
  /// from here has its picture at once.
  final int width;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final blank = bare
        ? const SizedBox.expand()
        : initial != null
        ? M3InitialArt(text: initial!)
        : ColoredBox(
            color: scheme.surfaceContainerHighest,
            child: Center(child: Icon(icon, color: scheme.onSurfaceVariant)),
          );
    if (url.isEmpty) return blank;
    if (url.startsWith('file:') || !url.contains('://')) {
      return Image.file(
        url.startsWith('file:') ? File.fromUri(Uri.parse(url)) : File(url),
        fit: BoxFit.cover,
        alignment: alignment,
        cacheWidth: width,
        errorBuilder: (_, __, ___) => blank,
      );
    }
    return FallbackNetworkImage.forUrl(url,
        placeholder: blank, memCacheWidth: width, alignment: alignment);
  }
}
