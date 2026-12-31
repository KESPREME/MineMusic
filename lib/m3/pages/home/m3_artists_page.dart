import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../models/track.dart';
import '../../../providers/music_provider.dart';
import '../../../services/innertube/innertube_service.dart';
import '../../../widgets/themed_artist_detail_screen.dart';
import '../../components/m3_empty.dart';
import '../m3_fade_in.dart';
import '../m3_page.dart';
import 'm3_cards.dart';
import 'm3_home_parts.dart';

typedef M3ArtistsLoader = Future<List<Track>> Function();

Future<List<Track>> m3LoadTopArtists() => InnerTubeService()
    .searchArtists('Popular Music Artists', limit: 30);

/// The popular artists, as portraits.
class M3ArtistsPage extends StatefulWidget {
  const M3ArtistsPage({super.key, this.load = m3LoadTopArtists});

  /// Each result carries the artist's name as its title.
  final M3ArtistsLoader load;

  @override
  State<M3ArtistsPage> createState() => _M3ArtistsPageState();
}

class _M3ArtistsPageState extends State<M3ArtistsPage> {
  List<Track>? _artists;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final artists = await widget.load();
      if (!mounted) return;
      setState(() {
        _artists = artists;
        _failed = false;
      });
    } catch (_) {
      // What is shown stays; only an empty page turns into the error.
      if (mounted) setState(() => _failed = true);
    }
  }

  void _retry() {
    setState(() {
      _artists = null;
      _failed = false;
    });
    unawaited(_load());
  }

  @override
  Widget build(BuildContext context) {
    final artists = _artists ?? const <Track>[];
    final offline =
        context.select<MusicProvider, bool>((p) => p.isOfflineMode);
    final music = context.read<MusicProvider>();

    final Widget body;
    if (artists.isNotEmpty) {
      body = M3FadeIn.sliver(
        child: SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: kM3PageSide),
          sliver: SliverLayoutBuilder(builder: (context, constraints) {
            final columns =
                math.max(2, (constraints.crossAxisExtent / 120).floor());
            final cell =
                (constraints.crossAxisExtent - 8 * (columns - 1)) / columns;
            final size = cell - 4;
            return SliverGrid.builder(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                crossAxisSpacing: 8,
                mainAxisSpacing: 16,
                mainAxisExtent: M3ArtistPortrait.heightFor(context, size),
              ),
              itemCount: artists.length,
              itemBuilder: (context, i) {
                final a = artists[i];
                return Center(
                  child: M3ArtistPortrait(
                    key: ValueKey(a.id),
                    size: size,
                    name: a.trackName,
                    imageUrl: a.albumArtUrl,
                    onOpen: () => music.navigateToArtistObject(a),
                    page: (_) => ThemedArtistDetailScreen(
                      artistId: a.id,
                      artistName: a.trackName,
                      artistImage: a.albumArtUrl,
                    ),
                  ),
                );
              },
            );
          }),
        ),
      );
    } else if (_artists == null && !_failed) {
      body = const M3Wait();
    } else {
      body = SliverFillRemaining(
        hasScrollBody: false,
        child: M3Empty.error(
          icon: offline ? Icons.wifi_off_rounded : Icons.cloud_off_rounded,
          title: offline
              ? 'You\'re offline'
              : _failed
                  ? 'Couldn\'t load artists'
                  : 'No artists found',
          message: 'Check your connection and try again.',
          actionLabel: 'Try again',
          onAction: _retry,
        ),
      );
    }
    return M3Page(title: 'Top artists', onRefresh: _load, slivers: [body]);
  }
}
