import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../design/tokens/motion.dart';
import '../../utils/app_image_cache.dart';
import '../../utils/image_quality_utils.dart';
import '../../widgets/fallback_network_image.dart';

/// The picture of a detail page's header.
///
/// The picture the listener tapped is already on the phone: it stands until the
/// large one is decoded, and the large one fades in over it, in the same crop.
/// A later, different picture fades in over the one before. With no picture at
/// all nothing is drawn, and the page's own wash shows.
class DetailHeroPhoto extends StatefulWidget {
  const DetailHeroPhoto({
    super.key,
    required this.url,
    this.tapped,
    this.fallbackUrl,
    this.alignment = Alignment.center,
  });

  /// The page's picture; its upgraded link is tried first.
  final String? url;

  /// The small picture on the card that was tapped, exactly as the card had it.
  final String? tapped;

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
  ImageStream? _watched;
  ImageStreamListener? _listener;
  Timer? _covered;

  List<String> _links() {
    final url = widget.url ?? '';
    if (url.isEmpty) return const [];
    final fallback = widget.fallbackUrl ?? '';
    return [
      ...ImageQualityUtils.candidates(url),
      if (fallback.isNotEmpty && fallback != url) ...ImageQualityUtils.candidates(fallback),
    ];
  }

  @override
  void initState() {
    super.initState();
    final tapped = widget.tapped ?? '';
    if (tapped.startsWith('http')) _under = CachedNetworkImageProvider(tapped);
    _urls = _links();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_watched == null) _watch(0);
  }

  @override
  void didUpdateWidget(DetailHeroPhoto old) {
    super.didUpdateWidget(old);
    final urls = _links();
    if (urls.join('|') == _urls.join('|')) return;
    _urls = urls;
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
    final provider = FallbackNetworkImage.providerFor(_urls[i], memCacheWidth: AppImageCache.heroMemCache);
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
    // Once the fade is over, nothing under it can be seen: stop drawing it.
    _covered?.cancel();
    _covered = Timer(Motion.emphasized * 2, () {
      if (mounted && _under != null) setState(() => _under = null);
    });
  }

  @override
  void dispose() {
    _covered?.cancel();
    _unwatch();
    super.dispose();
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
        if (_urls.isNotEmpty)
          FallbackNetworkImage(
            urls: _urls,
            fit: BoxFit.cover,
            alignment: widget.alignment,
            memCacheWidth: AppImageCache.heroMemCache,
            fadeInDuration: Motion.resolve(context, Motion.emphasized),
            placeholder: const SizedBox.expand(),
          ),
      ],
    );
  }
}
