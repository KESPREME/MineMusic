import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../models/track.dart';
import '../../../providers/music_provider.dart';
import '../../../utils/read_signature.dart';
import '../../components/m3_empty.dart';
import '../m3_fade_in.dart';
import '../m3_page.dart';
import '../m3_song_rows.dart';
import 'm3_home_parts.dart';

/// The whole chart.
class M3TrendingPage extends StatefulWidget {
  const M3TrendingPage({super.key});

  @override
  State<M3TrendingPage> createState() => _M3TrendingPageState();
}

class _M3TrendingPageState extends State<M3TrendingPage> {
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    if (context.read<MusicProvider>().fullTrendingTracks.isEmpty) {
      _loading = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    }
  }

  Future<void> _load({bool force = false}) async {
    if (!mounted) return;
    await context
        .read<MusicProvider>()
        .fetchTrendingTracks(forceRefresh: force);
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _retry() {
    setState(() => _loading = true);
    return _load(force: true);
  }

  @override
  Widget build(BuildContext context) {
    context.select<MusicProvider, ReadSignature>((p) => ReadSignature(
        [List.of(p.fullTrendingTracks), p.errorMessage, p.isOfflineMode]));
    final music = context.read<MusicProvider>();
    final List<Track> tracks = music.fullTrendingTracks;

    final Widget body;
    if (tracks.isNotEmpty) {
      body = M3FadeIn.sliver(
        child: M3SongRows(
          tracks: tracks,
          onPlay: (i) => music.playTrack(tracks[i], playlistTracks: tracks),
        ),
      );
    } else if (_loading) {
      body = const M3Wait();
    } else {
      final offline = music.isOfflineMode;
      final failed =
          music.errorMessage?.toLowerCase().contains('trending') ?? false;
      body = SliverFillRemaining(
        hasScrollBody: false,
        child: M3Empty.error(
          icon: offline
              ? Icons.wifi_off_rounded
              : failed
                  ? Icons.cloud_off_rounded
                  : Icons.trending_up_rounded,
          title: offline
              ? 'You\'re offline'
              : failed
                  ? 'Couldn\'t load trending songs'
                  : 'No trending songs right now',
          message: 'Check your connection and try again.',
          actionLabel: 'Try again',
          onAction: _retry,
        ),
      );
    }
    return M3Page(
      title: 'Trending now',
      onRefresh: () => _load(force: true),
      slivers: [body],
    );
  }
}
