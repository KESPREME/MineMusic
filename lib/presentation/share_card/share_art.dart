// The pictures of a card: where each may come from, and loading them from the
// app's own image cache.

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/widgets.dart';

import '../../utils/image_quality_utils.dart';

/// One place a picture may come from. [zoom] crops away black bars baked into
/// it, as plain YouTube thumbnails have.
@immutable
class ShareSource {
  const ShareSource(this.image, {this.zoom = 1});

  final ImageProvider image;
  final double zoom;
}

/// One picture, as the sources to try in order.
@immutable
class ShareArt {
  const ShareArt(this.tries);

  final List<ShareSource> tries;
}

/// A cover by its link, from the image cache; a local file as a file. Null when
/// there is none, and a card draws its placeholder.
ShareArt? shareArt(String url) {
  final raw = url.trim();
  if (raw.isEmpty) return null;
  ShareSource sized(ImageProvider image, [double zoom = 1]) =>
      ShareSource(ResizeImage(image, width: 600), zoom: zoom);
  if (raw.startsWith('file:')) {
    return ShareArt([sized(FileImage(File.fromUri(Uri.parse(raw))))]);
  }
  if (raw.startsWith('/')) {
    return ShareArt([sized(FileImage(File(raw)))]);
  }
  return ShareArt([
    for (final u in ImageQualityUtils.candidates(raw))
      sized(CachedNetworkImageProvider(u), ImageQualityUtils.barZoom(u)),
  ]);
}

/// The decoded picture, or null if it does not arrive within [patience]. The
/// caller disposes what it gets.
Future<ui.Image?> loadShareImage(ImageProvider provider,
    {Duration patience = const Duration(seconds: 6)}) {
  final done = Completer<ui.Image?>();
  final stream = provider.resolve(ImageConfiguration.empty);
  late final ImageStreamListener listener;
  Timer? timer;
  void finish(ui.Image? image) {
    if (done.isCompleted) {
      image?.dispose();
      return;
    }
    timer?.cancel();
    stream.removeListener(listener);
    done.complete(image);
  }

  listener = ImageStreamListener(
    (info, _) {
      finish(info.image.clone());
      info.dispose();
    },
    onError: (_, __) => finish(null),
  );
  // Before listening: a cached picture answers at once and cancels it.
  timer = Timer(patience, () => finish(null));
  stream.addListener(listener);
  return done.future;
}
