import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/widgets.dart';

import '../../utils/image_quality_utils.dart';

/// The widths the app's cards and rows decode at (`memCacheWidth`).
const _widths = [800, 640, 480, 440, 420, 400, 340, 300, 280, 240, 200, 160, 120];

/// Those decoded to an exact square (width and height both given).
const _squares = [800, 400, 256, 224, 160];

/// The copy of [url] that is already decoded, as whatever was tapped drew it, or
/// null if none is.
///
/// A picture is kept in the [ImageCache] under the provider that decoded it,
/// size included: asking any other way decodes it again, and the header is blank
/// meanwhile. So every way the app draws artwork is asked for.
ImageProvider? decodedPicture(String url, {required double pixelRatio}) {
  for (final u in {url, ImageQualityUtils.getHighResArtwork(url)}) {
    if (u.isEmpty) continue;
    for (final provider in _asDrawn(u, pixelRatio)) {
      if (_isDecoded(provider)) return provider;
    }
  }
  return null;
}

/// Best first: whole pictures, then widths, then squares.
Iterable<ImageProvider> _asDrawn(String url, double dpr) sync* {
  // `Image.network`: the search grids and rows.
  final plain = NetworkImage(url);
  final disk = CachedNetworkImageProvider(url);
  yield disk;
  yield plain;
  for (final w in _widths) {
    yield ResizeImage(disk, width: w);
  }
  for (final s in _squares) {
    yield ResizeImage(disk, width: s, height: s);
  }
  // Rows size their pictures in logical pixels.
  for (final side in const [40, 50]) {
    yield ResizeImage(disk, width: (side * dpr).round());
  }
  for (final (w, h) in const [(64, 64), (104, 58)]) {
    yield ResizeImage(plain, width: (w * dpr).round(), height: (h * dpr).round());
  }
}

bool _isDecoded(ImageProvider provider) {
  var decoded = false;
  // These providers know their key at once, so this answers before it returns.
  provider.obtainKey(ImageConfiguration.empty).then((key) {
    final status = PaintingBinding.instance.imageCache.statusForKey(key);
    decoded = (status.keepAlive || status.live) && !status.pending;
  });
  return decoded;
}
