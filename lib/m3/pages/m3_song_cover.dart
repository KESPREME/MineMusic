import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../models/track.dart';
import '../../utils/app_image_cache.dart';
import '../../utils/image_quality_utils.dart';
import '../components/m3_initial_art.dart';

/// The picture of a song in a list: its cover, and its letter while there is
/// none or it cannot be read.
Widget m3SongCover(Track track) {
  final blank = M3InitialArt(text: track.trackName);
  if (track.albumArtUrl.isEmpty) return blank;
  final art = ImageQualityUtils.getHighResArtwork(track.albumArtUrl);
  if (!art.contains('://')) {
    return Image.file(
      File(art),
      fit: BoxFit.cover,
      cacheWidth: AppImageCache.thumbnailMemCache,
      errorBuilder: (_, __, ___) => blank,
    );
  }
  return CachedNetworkImage(
    imageUrl: art,
    fit: BoxFit.cover,
    memCacheWidth: AppImageCache.thumbnailMemCache,
    memCacheHeight: AppImageCache.thumbnailMemCache,
    placeholder: (_, __) => blank,
    errorWidget: (_, __, ___) => blank,
  );
}
