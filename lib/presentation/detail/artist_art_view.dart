// Apple's art for an artist page, made ready to draw: asked for when the
// listener allows it, and handed over only with its pictures decoded, so that
// it takes YouTube's place in one step.

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../providers/music_provider.dart';
import '../../services/artist_art/artist_art.dart';
import '../../services/artist_art/artist_art_service.dart';
import 'artist_page.dart';

/// How large a logo is asked for, in pixels.
const int _logoPixels = 900;

/// No photo and no name go to Apple unless this says so.
bool artistArtAllowed(MusicProvider music) =>
    music.artistPhotosFromApple &&
    !music.isOfflineMode &&
    !music.isLowDataMode;

/// The songs and releases the page knows this artist by.
List<String> artistTitles(ArtistPage page) => [
      for (final song in page.topSongs) ...[
        if (song.trackName.isNotEmpty) song.trackName,
        if (song.albumName.isNotEmpty) song.albumName,
      ],
      for (final shelf in page.shelves)
        for (final item in shelf.items)
          if (item.type == 'album' || item.type == 'single') item.title,
    ];

abstract final class ArtistArtImages {
  /// Test seam: the picture behind a link.
  @visibleForTesting
  static ImageProvider Function(String url)? debugProvider;

  static ImageProvider of(String url) =>
      debugProvider?.call(url) ?? CachedNetworkImageProvider(url);
}

class ArtistHeaderArt {
  const ArtistHeaderArt({
    this.photoUrl,
    this.photo,
    this.logo,
    this.logoAspect = 1,
    this.logoInLight = false,
    this.logoShade = 0,
    this.background,
  });

  /// Apple's photo, when it could be had.
  final String? photoUrl;
  final ImageProvider? photo;

  /// The artist's name as Apple draws it; only when it can be seen there.
  final ImageProvider? logo;
  final double logoAspect;

  /// The logo is too dark for the page as it is: drawn as a light outline of
  /// itself, in the colour of the lettering it stands for.
  final bool logoInLight;

  /// How dark the foot of the photo has to be made under [logo], 0 to 1.
  final double logoShade;

  /// The photo's own colour, for a page that could not read it.
  final Color? background;
}

/// How tall a logo stands on a page with [width] to spare: not from edge to
/// edge, and not up over the face.
double artistLogoHeight(double aspect, double width) =>
    math.min(72, width * .8 / aspect);

/// The least shade under a logo: the foot of a photo is seldom as even as its
/// mean says.
const double _leastShade = .38;

/// A logo with more of its box filled than this is a picture, not lettering.
const double _mostSolid = .8;

/// How much black to lay over a picture whose lower part has the luminance
/// [foot] so that a logo of luminance [logo] stands out three to one; null if
/// no amount does. A dark logo is used as it is only on a picture light enough,
/// and never on a page that shades its own foot ([darkPage]).
double? logoShade(
    {required double logo, required double foot, required bool darkPage}) {
  double contrast(double a, double b) =>
      (math.max(a, b) + .05) / (math.min(a, b) + .05);
  if (logo < .18) {
    return !darkPage && contrast(logo, foot) >= 3 ? 0 : null;
  }
  final under = (logo + .05) / 3 - .05;
  if (foot <= under) return _leastShade;
  // Black laid over a picture dims its light by about this power.
  final shade = 1 - math.pow(under / foot, 1 / 2.2).toDouble();
  return shade.clamp(_leastShade, .85);
}

/// Looks [name] up, if the listener allows it, and decodes what was found.
/// Null when there is nothing to show. [photoPixels] is the longer side of the
/// header on this screen.
Future<ArtistHeaderArt?> loadArtistHeaderArt(
  MusicProvider music,
  ArtistPage page,
  String name, {
  required int photoPixels,
  required bool darkPage,
}) async {
  if (!artistArtAllowed(music) || page.failure != null) return null;
  if (name.trim().isEmpty || name == 'Artist') return null;
  final ArtistArt? art = await ArtistArtService.instance.find(
    name,
    channelId: page.channelId,
    titles: artistTitles(page),
  );
  if (art == null || !artistArtAllowed(music)) return null;

  final photoUrl = art.photoUrl(photoPixels.clamp(1, 1200));
  var photo = photoUrl == null ? null : ArtistArtImages.of(photoUrl);
  // The lower third of the picture, where the name stands. Unknown: white.
  var foot = 1.0;
  if (photo != null) {
    final read = await _read(photo, from: 2 / 3);
    if (read == null) {
      photo = null;
    } else {
      foot = read.luminance;
    }
  }

  ImageProvider? logo;
  double? shade;
  var inLight = false;
  final logoUrl = art.logoUrl(_logoPixels);
  if (logoUrl != null) {
    final provider = ArtistArtImages.of(logoUrl);
    // What is see-through in a logo is not part of its colour.
    final own = await _read(provider);
    if (own != null) {
      shade = logoShade(logo: own.luminance, foot: foot, darkPage: darkPage);
      // Lana Del Rey's is a deep red. A box has no outline to draw.
      if (shade == null && own.solid <= _mostSolid) {
        inLight = true;
        shade = logoShade(logo: 1, foot: foot, darkPage: darkPage);
      }
      if (shade != null) logo = provider;
    }
  }

  if (photo == null && logo == null) return null;
  return ArtistHeaderArt(
    photoUrl: photo == null ? null : photoUrl,
    photo: photo,
    logo: logo,
    logoAspect: art.logoAspect ?? 1,
    logoInLight: inLight,
    logoShade: shade ?? 0,
    background: art.background == null ? null : Color(art.background!),
  );
}

/// Decodes [image] and answers the mean luminance of what is solid in it, from
/// the fraction [from] of its height down, and how much of it that is. Null if
/// it cannot be had.
Future<({double luminance, double solid})?> _read(ImageProvider image,
    {double from = 0}) async {
  final loaded = Completer<ImageInfo>();
  final stream = image.resolve(ImageConfiguration.empty);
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
    final info = await loaded.future.timeout(const Duration(seconds: 8));
    try {
      final picture = info.image;
      final data = await picture.toByteData(
          format: ui.ImageByteFormat.rawStraightRgba);
      if (data == null) return null;
      final width = picture.width, height = picture.height;
      // A few thousand pixels say as much as all of them.
      final step = math.max(1, math.max(width, height) ~/ 64);
      var sum = 0.0, weight = 0.0, all = 0;
      for (var y = (height * from).floor(); y < height; y += step) {
        for (var x = 0; x < width; x += step) {
          final at = (y * width + x) * 4;
          final alpha = data.getUint8(at + 3) / 255;
          all++;
          if (alpha == 0) continue;
          sum += alpha *
              Color.fromARGB(255, data.getUint8(at), data.getUint8(at + 1),
                      data.getUint8(at + 2))
                  .computeLuminance();
          weight += alpha;
        }
      }
      if (weight == 0) return null;
      return (luminance: sum / weight, solid: weight / all);
    } finally {
      info.dispose();
    }
  } catch (_) {
    // Or the image cache hands the same failed load to the next attempt.
    unawaited(image.evict());
    return null;
  } finally {
    stream.removeListener(listener);
  }
}
