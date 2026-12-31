import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../design/tokens/motion.dart';
import '../../utils/app_image_cache.dart';
import '../../utils/image_quality_utils.dart';
import '../../widgets/fallback_network_image.dart';
import '../../widgets/picture_flight.dart';
import 'cached_picture.dart';

/// Header pictures are asked for in steps of this many pixels, so that headers
/// of nearly the same size share what is cached.
const _step = 120;

int _stepUp(double pixels) => ((pixels / _step).ceil() * _step).clamp(_step, 1920);

/// [url] cut by the server to [width] x [height] pixels around the face (`-p`),
/// or null for a link that cannot be asked that way.
@visibleForTesting
String? croppedLink(String url, int width, int height) {
  if (!url.contains('googleusercontent.com')) return null;
  final size = '=w$width-h$height-p-l90-rj';
  final suffix = RegExp(r'=(w\d+-h\d+|s\d+)[^"\s]*');
  if (suffix.hasMatch(url)) return url.replaceFirst(suffix, size);
  return url.contains('=') ? null : '$url$size';
}

/// The picture of a detail page's header.
///
/// The picture the listener tapped is already decoded: it is there from the
/// first frame, and the large one fades in over it.
/// Where that picture flies in from its tile, the large one waits for it to
/// land: the flight ends on what the header shows.
/// A later, different picture fades in over the one before. With no picture at
/// all nothing is drawn, and the page's own wash shows.
class DetailHeroPhoto extends StatefulWidget {
  const DetailHeroPhoto({
    super.key,
    required this.url,
    required this.box,
    this.crop = false,
    this.tapped,
    this.fallbackUrl,
    this.alignment = Alignment.center,
  });

  /// The page's picture; its upgraded link is tried first.
  final String? url;

  /// The small picture on the card that was tapped, by the card's own link.
  final String? tapped;

  /// The header's size, in logical pixels.
  final Size box;

  /// A portrait: ask for it cut to the header's shape. Covers stay square.
  final bool crop;

  /// Tried when every link of [url] fails.
  final String? fallbackUrl;

  final Alignment alignment;

  @override
  State<DetailHeroPhoto> createState() => _DetailHeroPhotoState();
}

class _DetailHeroPhotoState extends State<DetailHeroPhoto> {
  /// What stands under the loading picture; null once it is covered for good.
  ImageProvider? _under;

  /// The newest picture known to be decoded.
  ImageProvider? _decoded;

  List<String> _urls = const [];

  /// The width, in pixels, the header's picture is decoded at.
  int _width = AppImageCache.heroMemCache;
  double? _pixelRatio;
  ImageStream? _watched;
  ImageStreamListener? _listener;
  Timer? _covered;

  /// The flight that brings the tapped picture here.
  PictureFlight? _flight;

  /// The large picture waits for the flight to land.
  bool _waiting = false;

  /// It did wait, so it fades in even when it is already decoded.
  bool _waited = false;

  void _landing() {
    if (!(_flight?.landed ?? true)) return;
    _flight?.removeListener(_landing);
    if (mounted) setState(() => _waiting = false);
  }

  /// What to ask for, best first, and the width to decode it at.
  ({List<String> urls, int width}) _wanted() {
    final url = widget.url ?? '';
    final dpr = _pixelRatio!;
    final headerWidth = widget.box.width * dpr;
    // A square cover is never wanted larger than its own 1200.
    var width = headerWidth.ceil().clamp(1, 1200);
    if (url.isEmpty) return (urls: const [], width: width);
    final fallback = widget.fallbackUrl ?? '';
    final urls = [
      ...ImageQualityUtils.candidates(url),
      if (fallback.isNotEmpty && fallback != url) ...ImageQualityUtils.candidates(fallback),
    ];
    if (widget.crop) {
      final w = _stepUp(headerWidth);
      final cut = croppedLink(urls.first, w, _stepUp(widget.box.height * dpr));
      if (cut != null) {
        width = w;
        urls.insert(0, cut);
      }
    }
    return (urls: urls.toSet().toList(), width: width);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final first = _pixelRatio == null;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    if (_pixelRatio == dpr) return;
    _pixelRatio = dpr;
    final wanted = _wanted();
    _urls = wanted.urls;
    _width = wanted.width;
    final tapped = widget.tapped ?? '';
    if (first && tapped.startsWith('http')) {
      // Failing a decoded copy, a small decode of the one on the phone's disk.
      _under = decodedPicture(tapped, pixelRatio: dpr) ??
          ResizeImage(CachedNetworkImageProvider(tapped), width: AppImageCache.cardMemCache);
    }
    if (first && _under != null) {
      final flight = PictureFlightScope.maybeOf(context);
      if (flight != null && !flight.landed) {
        _flight = flight..addListener(_landing);
        _waiting = _waited = true;
      }
    }
    _watch(0);
  }

  @override
  void didUpdateWidget(DetailHeroPhoto old) {
    super.didUpdateWidget(old);
    final wanted = _wanted();
    if (wanted.width == _width && wanted.urls.join('|') == _urls.join('|')) return;
    _urls = wanted.urls;
    _width = wanted.width;
    _covered?.cancel();
    // The picture on screen stays under the new one.
    _under = _decoded ?? _under;
    _watch(0);
  }

  /// Listens for [_urls][i] to be decoded, through the very cache entry the
  /// picture widget reads.
  void _watch(int i) {
    _unwatch();
    if (i >= _urls.length) return;
    final provider = FallbackNetworkImage.providerFor(_urls[i], memCacheWidth: _width);
    final listener = ImageStreamListener(
      (info, _) {
        info.dispose();
        _onDecoded(provider);
      },
      onError: (_, __) {
        if (mounted) _watch(i + 1);
      },
    );
    _listener = listener;
    _watched = provider.resolve(createLocalImageConfiguration(context))..addListener(listener);
  }

  void _unwatch() {
    final listener = _listener;
    _listener = null;
    if (listener != null) _watched?.removeListener(listener);
  }

  void _onDecoded(ImageProvider provider) {
    if (!mounted) return;
    _decoded = provider;
    // A square cover is framed as the small one is, so the copy in flight can
    // take it on the way. A cropped portrait is not.
    if (!widget.crop) {
      PictureFlightScope.maybeOf(context)?.sharp = provider;
    }
    // Once the fade is over, nothing under it can be seen: stop drawing it.
    _covered?.cancel();
    _covered = Timer(Motion.emphasized * 2, () {
      if (mounted && _under != null) setState(() => _under = null);
    });
  }

  @override
  void dispose() {
    _flight?.removeListener(_landing);
    _covered?.cancel();
    _unwatch();
    super.dispose();
  }

  Widget _large(BuildContext context) {
    final picture = FallbackNetworkImage(
      urls: _urls,
      fit: BoxFit.cover,
      alignment: widget.alignment,
      memCacheWidth: _width,
      fadeInDuration: Motion.resolve(context, Motion.emphasized),
      placeholder: const SizedBox.expand(),
    );
    if (!_waited) return picture;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Motion.resolve(context, Motion.emphasized),
      child: picture,
      builder: (context, t, child) => Opacity(opacity: t, child: child),
    );
  }

  @override
  Widget build(BuildContext context) {
    final under = _under;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (under != null)
          Image(
            image: under,
            fit: BoxFit.cover,
            alignment: widget.alignment,
            gaplessPlayback: true,
            errorBuilder: (_, __, ___) => const SizedBox.shrink(),
          ),
        if (_urls.isNotEmpty && !_waiting)
          _large(context),
      ],
    );
  }
}
