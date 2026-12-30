import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../providers/music_provider.dart';
import '../../../widgets/artist_picker_sheet.dart' show ArtistPickerSheet;
import '../../../widgets/fallback_network_image.dart';
import '../../components/m3_press.dart';
import '../../components/m3_shaped_art.dart';
import '../../shapes/m3_shapes.dart';
import '../../sheets/m3_sheet_parts.dart' show m3CoverProvider;
import '../../tokens/m3_corners.dart';
import '../../tokens/m3_type.dart';
import '../m3_open.dart';

/// A cover filling its box, with a plain tonal face until it arrives.
class M3Art extends StatelessWidget {
  const M3Art(this.url,
      {super.key, this.icon = Icons.music_note_rounded, this.width = 320});

  final String url;
  final IconData icon;

  /// How wide it is decoded, in pixels.
  final int width;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final blank = ColoredBox(
      color: scheme.surfaceContainerHighest,
      child: Center(child: Icon(icon, color: scheme.onSurfaceVariant)),
    );
    if (url.isEmpty) return blank;
    if (url.startsWith('file:') || !url.contains('://')) {
      return Image.file(
        url.startsWith('file:') ? File.fromUri(Uri.parse(url)) : File(url),
        fit: BoxFit.cover,
        cacheWidth: width,
        errorBuilder: (_, __, ___) => blank,
      );
    }
    return FallbackNetworkImage.forUrl(url,
        placeholder: blank, memCacheWidth: width);
  }
}

/// Height of the two caption lines under a card, at the reader's text size.
double m3CaptionHeight(BuildContext context) {
  final scaler = MediaQuery.textScalerOf(context);
  return (8 + scaler.scale(20) + scaler.scale(16) + 4).ceilToDouble();
}

/// A second tap while a page is on its way must not open it twice.
DateTime _lastOpen = DateTime.fromMillisecondsSinceEpoch(0);
void m3OpenOnce(VoidCallback open) {
  final now = DateTime.now();
  if (now.difference(_lastOpen) < const Duration(milliseconds: 250)) return;
  _lastOpen = now;
  open();
}

/// A cover with a title and a line under it. With [page] the cover grows into
/// that page; without it a tap runs [onTap].
class M3Card extends StatelessWidget {
  const M3Card({
    super.key,
    required this.url,
    required this.title,
    required this.subtitle,
    required this.width,
    this.aspectRatio = 1,
    this.icon = Icons.music_note_rounded,
    this.cover,
    this.page,
    this.onTap,
    this.onLongPress,
    this.corner = M3Corners.large,
    this.action,
  });

  final String url;
  final String title;
  final String subtitle;
  final double width;
  final double aspectRatio;
  final IconData icon;

  /// In place of the picture made from [url].
  final Widget? cover;
  final WidgetBuilder? page;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double corner;

  /// A control of its own on the picture, such as play.
  final Widget? action;

  Widget _picture(BuildContext context) =>
      cover ?? M3Art(url, icon: icon, width: (width * 2).round());

  Widget _body(BuildContext context, VoidCallback? tap) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    return M3Press(
      onTap: tap,
      onLongPress: onLongPress,
      semanticLabel: subtitle.isEmpty ? title : '$title, $subtitle',
      stateLayerShape: (_) => RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(corner)),
      builder: (context, pressed, states) => Transform.scale(
        scale: 1 - .04 * pressed,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(corner),
              child: SizedBox(
                width: width,
                height: width / aspectRatio,
                child: _picture(context),
              ),
            ),
            const SizedBox(height: 8),
            Text(title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style:
                    type.baseline.titleSmall!.copyWith(color: scheme.onSurface)),
            Text(subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: type.baseline.bodySmall!
                    .copyWith(color: scheme.onSurfaceVariant)),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final page = this.page;
    final card = page == null
        ? _body(context, onTap)
        : M3Open(
            page: page,
            picture: _picture,
            corner: corner,
            builder: (context, open) =>
                _body(context, () => m3OpenOnce(open)),
          );
    return SizedBox(
      width: width,
      child: action == null
          ? card
          : Stack(
              children: [
                card,
                PositionedDirectional(
                  top: width / aspectRatio - 52,
                  end: 4,
                  child: action!,
                ),
              ],
            ),
    );
  }
}

/// Cards running off the side of the screen.
class M3Rail extends StatelessWidget {
  const M3Rail({
    super.key,
    required this.storageKey,
    required this.height,
    required this.itemCount,
    required this.itemBuilder,
    this.spacing = 12,
  });

  /// Keeps the place along the rail when it is scrolled away and built again.
  final String storageKey;
  final double height;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final double spacing;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: height,
        child: ListView.separated(
          key: PageStorageKey(storageKey),
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          itemCount: itemCount,
          separatorBuilder: (_, __) => SizedBox(width: spacing),
          itemBuilder: itemBuilder,
        ),
      );
}

/// Whether [credit] names [name], alone or among several.
bool m3CreditNames(String credit, String name) {
  final wanted = name.trim().toLowerCase();
  if (wanted.isEmpty) return false;
  if (credit.trim().toLowerCase() == wanted) return true;
  return ArtistPickerSheet.parseArtists(credit)
      .any((a) => a.trim().toLowerCase() == wanted);
}

/// An artist as a round portrait that takes a cookie's shape while one of
/// their songs plays.
class M3ArtistPortrait extends StatelessWidget {
  const M3ArtistPortrait({
    super.key,
    required this.name,
    required this.imageUrl,
    this.page,
    this.onOpen,
    this.size = 104,
  });

  final String name;
  final String imageUrl;
  final WidgetBuilder? page;

  /// Run just before the page opens.
  final VoidCallback? onOpen;
  final double size;

  static double heightFor(BuildContext context, [double size = 104]) =>
      (size + 8 + MediaQuery.textScalerOf(context).scale(20) + 4)
          .ceilToDouble();

  @override
  Widget build(BuildContext context) {
    final playing = context.select<MusicProvider, bool>((p) =>
        p.isPlaying &&
        m3CreditNames(p.currentTrack?.artistName ?? '', name));
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final image = m3CoverProvider(imageUrl);

    Widget body(VoidCallback? tap) => M3Press(
          onTap: tap,
          semanticLabel: playing ? '$name, playing' : name,
          stateLayerShape: (_) => RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(M3Corners.large)),
          builder: (context, pressed, states) => Transform.scale(
            scale: 1 - .05 * pressed,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                M3ShapedArt(
                  image: image,
                  size: size,
                  shape: M3Shapes.circle,
                  activeShape: M3Shapes.cookie9Sided,
                  active: playing,
                ),
                const SizedBox(height: 8),
                Text(name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: (playing ? type.emphasized : type.baseline)
                        .titleSmall!
                        .copyWith(
                            color:
                                playing ? scheme.primary : scheme.onSurface)),
              ],
            ),
          ),
        );

    final page = this.page;
    return SizedBox(
      width: size,
      child: page == null
          ? body(onOpen)
          : M3Open(
              page: page,
              corner: size / 2,
              picture: (_) => M3Art(imageUrl, icon: Icons.person_rounded),
              builder: (context, open) => body(() => m3OpenOnce(() {
                    onOpen?.call();
                    open();
                  })),
            ),
    );
  }
}
