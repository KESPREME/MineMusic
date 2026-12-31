// lib/widgets/fallback_network_image.dart
//
// A network picture that does not give up at the first bad link.
//
// The app upgrades artwork links to a higher resolution (ImageQualityUtils). An
// upgrade is a guess - the resolution may not exist, the signature may not
// survive - and the old widgets answered a failed guess with a flat colour, so a
// cover that the SOURCE would have served went blank. This tries the candidates
// in order (the upgraded link, then the original) and only then shows the
// placeholder. The placeholder is also what shows while the first one loads, so
// nothing flashes between attempts.

import 'dart:io' show HttpException, SocketException;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../utils/image_quality_utils.dart';

class FallbackNetworkImage extends StatefulWidget {
  /// Candidates are tried in order; empty and duplicate entries are ignored.
  const FallbackNetworkImage({
    super.key,
    required this.urls,
    required this.placeholder,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
    this.memCacheWidth,
    this.fadeInDuration = const Duration(milliseconds: 180),
    this.debugLoader,
  });

  /// One picture from the link a source gave: the upgraded link first, the original
  /// as the fallback.
  FallbackNetworkImage.forUrl(
    String? url, {
    super.key,
    required this.placeholder,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
    this.memCacheWidth,
    this.fadeInDuration = const Duration(milliseconds: 180),
    this.debugLoader,
  }) : urls = ImageQualityUtils.candidates(url);

  static final _Again _again = _Again();

  /// Every picture on screen that ran out of links tries them again: called when
  /// the connection is back.
  static void retryFailed() => _again.fire();

  final List<String> urls;
  final Widget placeholder;
  final BoxFit fit;
  final Alignment alignment;
  final int? memCacheWidth;
  final Duration fadeInDuration;

  /// The provider this widget's picture is read through for [url] at
  /// [memCacheWidth], and so the key it holds in the [ImageCache].
  ///
  /// [CachedNetworkImage] hands its `Image` a `ResizeImage` of a plain
  /// `CachedNetworkImageProvider(url)` at `memCacheWidth`. A picture warmed with
  /// `precacheImage` is only found again if it was warmed through that same
  /// provider: a `CachedNetworkImageProvider(maxWidth:, maxHeight:)` is another
  /// key, and also resizes on disk (a decode and a PNG encode) before the
  /// decode the picture then pays anyway. Warm through this, not by hand.
  /// test/hero_artwork_cache_test.dart fails if the two ever drift apart.
  static ImageProvider providerFor(String url, {int? memCacheWidth}) =>
      ResizeImage.resizeIfNeeded(
        memCacheWidth,
        null,
        CachedNetworkImageProvider(url),
      );

  /// Test seam: replaces the network image so a test can fail chosen links
  /// deterministically (the test binding's own failure timing is not something to
  /// build an assertion on). Call onError the way an image's error builder would.
  @visibleForTesting
  final Widget Function(BuildContext context, String url, VoidCallback onError)? debugLoader;

  @override
  State<FallbackNetworkImage> createState() => _FallbackNetworkImageState();
}

class _Again extends ChangeNotifier {
  void fire() => notifyListeners();
}

class _FallbackNetworkImageState extends State<FallbackNetworkImage> {
  int _index = 0;
  bool _advancing = false;

  /// The last link failed too.
  bool _gaveUp = false;
  int _round = 0;

  @override
  void initState() {
    super.initState();
    FallbackNetworkImage._again.addListener(_retry);
  }

  @override
  void dispose() {
    FallbackNetworkImage._again.removeListener(_retry);
    super.dispose();
  }

  void _retry() {
    if (!_gaveUp || !mounted) return;
    setState(() {
      _gaveUp = false;
      _index = 0;
      _round++;
    });
  }

  List<String> get _urls => [
        for (final u in widget.urls)
          if (u.trim().isNotEmpty) u,
      ];

  @override
  void didUpdateWidget(FallbackNetworkImage old) {
    super.didUpdateWidget(old);
    // A different picture starts again from its best candidate.
    if (old.urls.join('|') != widget.urls.join('|')) {
      _index = 0;
      _gaveUp = false;
    }
  }

  /// Links whose file on the phone has been thrown away once.
  static final Set<String> _renewed = {};

  /// The link answered, but what is kept of it is no picture: a download cut
  /// short, such as by the app being closed, leaves an empty file that would be
  /// found again every time. Throws it away and asks once more. False when that
  /// is not the trouble, or has been tried.
  bool _renew(String url, Object error) {
    if (error is HttpException || error is SocketException) return false;
    if (!_renewed.add(url)) return false;
    void again() {
      if (mounted) setState(() => _round++);
    }

    CachedNetworkImage.evictFromCache(url)
        .then((_) => again(), onError: (Object _) => again());
    return true;
  }

  void _next() {
    if (_advancing) return;
    _advancing = true;
    // The error builder runs during build: step on after the frame.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _advancing = false;
      if (mounted) setState(() => _index++);
    });
  }

  @override
  Widget build(BuildContext context) {
    final urls = _urls;
    if (_index >= urls.length) return widget.placeholder;
    final loader = widget.debugLoader;
    if (loader != null) {
      return loader(context, urls[_index], () {
        if (_index + 1 < urls.length) {
          _next();
        } else {
          _gaveUp = true;
        }
      });
    }
    final zoom = widget.fit == BoxFit.cover
        ? ImageQualityUtils.barZoom(urls[_index])
        : 1.0;
    final placeholder = zoom == 1
        ? widget.placeholder
        : Transform.scale(scale: 1 / zoom, child: widget.placeholder);
    final picture = CachedNetworkImage(
      key: ValueKey('${_round}_${_index}_${urls[_index]}'),
      imageUrl: urls[_index],
      fit: widget.fit,
      alignment: widget.alignment,
      // Width only: a height as well decodes to an exact box and squashes any
      // picture that is not square (a 16:9 thumbnail) before it is cropped.
      memCacheWidth: widget.memCacheWidth,
      fadeInDuration: widget.fadeInDuration,
      placeholder: (_, __) => placeholder,
      errorWidget: (_, url, error) {
        if (_renew(url, error)) return placeholder;
        if (_index + 1 < urls.length) {
          _next();
        } else {
          _gaveUp = true;
        }
        return placeholder;
      },
    );
    return zoom == 1
        ? picture
        : ClipRect(child: Transform.scale(scale: zoom, child: picture));
  }
}
