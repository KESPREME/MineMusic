import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../theme/app_font.dart';
import '../providers/music_provider.dart';
import '../widgets/track_tile.dart';
import '../widgets/skeleton.dart';
import '../models/track.dart';
import '../theme/amoled_theme.dart';
import '../widgets/large_title_app_bar.dart';

class TrendingNowScreen extends StatelessWidget {
  const TrendingNowScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final musicProvider = Provider.of<MusicProvider>(context);
    final List<Track> trendingTracks = musicProvider.fullTrendingTracks;

    return Scaffold(
      extendBodyBehindAppBar: true,
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: AmoledTheme.gradient(context, isDark 
              ? [const Color(0xFF141414), const Color(0xFF1E1E1E), const Color(0xFF000000)]
              : [const Color(0xFFF7F7F7), const Color(0xFFFFFFFF)]),
          ),
        ),
        child: RefreshIndicator(
          color: const Color(0xFFFF1744),
          backgroundColor: AmoledTheme.surfaceOf(context, const Color(0xFF1E1E1E)),
          onRefresh: () => musicProvider.fetchTrendingTracks(forceRefresh: true),
          child: CustomScrollView(
            physics: const BouncingScrollPhysics(),
            slivers: [
              const LargeTitleAppBar(title: 'Trending Now'),
              
              if (trendingTracks.isEmpty)
                 musicProvider.errorMessage != null && musicProvider.errorMessage!.toLowerCase().contains("trending")
                    ? SliverFillRemaining(
                        child: Center(
                          child: Text('Could not load trending tracks', style: AppFont.style(color: Colors.white54)),
                        ),
                      )
                    : (musicProvider.tracks.isEmpty && !musicProvider.isLoadingLocal)
                        ? SliverFillRemaining(
                            child: Center(
                              child: Text('No trending tracks available', style: AppFont.style(color: Colors.white54)),
                            ),
                          )
                        // The list's own shape while it loads, not a spinner.
                        : const SkeletonScope(child: SliverSkeletonRows(art: 50))
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 100),
                  sliver: SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (context, index) {
                        final track = trendingTracks[index];
                        final isPlaying = musicProvider.currentTrack?.id == track.id && musicProvider.isPlaying;
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: _buildLiquidTrackTile(context, track, isPlaying, () {
                            musicProvider.playTrack(track, playlistTracks: trendingTracks);
                          }),
                        );
                      },
                      childCount: trendingTracks.length,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLiquidTrackTile(BuildContext context, Track track, bool isPlaying, VoidCallback onTap) {
    // No BackdropFilter: it blurred a smooth gradient (no visible difference)
    // and cost a backdrop blur per row on every scroll frame. A Material, so the
    // row's press ink shows.
    return Material(
      color: Colors.white.withValues(alpha: 0.05),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.05)),
      ),
      child: TrackTile(
        track: track,
        isPlaying: isPlaying,
        onTap: onTap,
      ),
    );
  }
}
