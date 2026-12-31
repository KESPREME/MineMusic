// lib/widgets/local_artwork.dart
//
// The embedded cover of a file on this device, read once through MediaStore and
// cached by the provider. A file with no cover gets a tinted note, in a hue
// taken from its album so a folder of uncovered files is not one grey wall.

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/track.dart';
import '../providers/music_provider.dart';
import 'art_placeholder.dart';

class LocalArtwork extends StatefulWidget {
  const LocalArtwork({super.key, required this.track, required this.size});

  final Track track;
  final double size;

  @override
  State<LocalArtwork> createState() => _LocalArtworkState();
}

class _LocalArtworkState extends State<LocalArtwork> {
  Future<Uint8List?>? _art;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _art ??= _load();
  }

  @override
  void didUpdateWidget(LocalArtwork old) {
    super.didUpdateWidget(old);
    if (old.track.id != widget.track.id) _art = _load();
  }

  Future<Uint8List?> _load() {
    try {
      return context.read<MusicProvider>().localArtwork(widget.track.previewUrl.isNotEmpty ? widget.track.previewUrl : widget.track.id);
    } catch (_) {
      return Future.value(null);
    }
  }

  Widget _fallback() =>
      SizedBox.square(dimension: widget.size, child: const ArtPlaceholder());

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List?>(
      future: _art,
      builder: (context, snap) {
        final bytes = snap.data;
        if (bytes == null || bytes.isEmpty) return _fallback();
        return Image.memory(
          bytes,
          width: widget.size,
          height: widget.size,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          cacheWidth: (widget.size * MediaQuery.devicePixelRatioOf(context)).round(),
          errorBuilder: (_, __, ___) => _fallback(),
        );
      },
    );
  }
}
