import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:provider/provider.dart';
import '../theme/app_font.dart';
import '../providers/music_provider.dart';
import '../services/innertube/innertube_service.dart';
import '../models/track.dart';
import '../widgets/themed_artist_detail_screen.dart';
import '../widgets/skeleton.dart';
import '../theme/amoled_theme.dart';
import '../widgets/large_title_app_bar.dart';

class AllArtistsScreen extends StatefulWidget {
  const AllArtistsScreen({super.key});

  @override
  State<AllArtistsScreen> createState() => _AllArtistsScreenState();
}

class _AllArtistsScreenState extends State<AllArtistsScreen> {
  late Future<List<Track>> _artistsFuture;
  final InnerTubeService _innerTubeService = InnerTubeService();

  @override
  void initState() {
    super.initState();
    // Use searchArtists to get actual artist objects (Track wrapper)
    // Query 'Popular Music Artists' for better relevance/quantity
    _artistsFuture = _innerTubeService.searchArtists('Popular Music Artists', limit: 30);
  }

  Future<void> _refreshArtists() async {
    setState(() {
      _artistsFuture = _innerTubeService.searchArtists('Popular Music Artists', limit: 30);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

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
          onRefresh: _refreshArtists,
          child: CustomScrollView(
            physics: const BouncingScrollPhysics(),
            slivers: [
              const LargeTitleAppBar(title: 'Top Artists'),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 100),
                sliver: FutureBuilder<List<Track>>(
                  future: _artistsFuture,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting) {
                      return const SkeletonScope(
                        child: SliverSkeletonRows(art: 70, circle: true, padding: EdgeInsets.zero, gap: 12),
                      );
                    }
                    if (snapshot.hasError) {
                      return SliverFillRemaining(
                        hasScrollBody: false,
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'Could not load artists',
                                style: AppFont.style(color: Colors.white54),
                              ),
                              const SizedBox(height: 8),
                              TextButton(
                                onPressed: _refreshArtists,
                                style: TextButton.styleFrom(
                                    minimumSize: const Size(96, 48)),
                                child: const Text('Try again'),
                              ),
                            ],
                          ),
                        ),
                      );
                    }
                    if (!snapshot.hasData || snapshot.data!.isEmpty) {
                      return SliverFillRemaining(
                        child: Center(
                          child: Text(
                            'No artists found',
                            style: AppFont.style(color: Colors.white54),
                          ),
                        ),
                      );
                    }

                    // For searchArtists, results are already unique artists
                    // In Artist Search: trackName = Artist Name, artistName = "Artist"
                    final artists = snapshot.data!;
                    
                    return SliverList(
                      delegate: SliverChildBuilderDelegate(
                        (context, index) {
                          final artistTrack = artists[index];
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: _buildLiquidArtistTile(context, artistTrack),
                          );
                        },
                        childCount: artists.length,
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLiquidArtistTile(BuildContext context, Track artistTrack) {
    // In searchArtists result:
    // trackName -> The Artist's Name (e.g. "The Weeknd")
    // artistName -> Subtitle (e.g. "Artist • 35M subscribers")
    // id -> The Browse ID (Artist ID)
    final artistName = artistTrack.trackName;
    
    return InkWell(
      onTap: () {
        // Use the robust Object navigation which uses ID directly
        Provider.of<MusicProvider>(context, listen: false).navigateToArtistObject(artistTrack);
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => ThemedArtistDetailScreen(
              artistId: artistTrack.id,
              artistName: artistName,
              artistImage: artistTrack.albumArtUrl,
            ),
          ),
        );
      },
      borderRadius: BorderRadius.circular(20),
      // No BackdropFilter: it blurred a flat gradient (nothing to see) at a
      // backdrop blur per row per scroll frame.
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.04),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
            ),
            child: Row(
              children: [
                Hero(
                  tag: 'artist_${artistTrack.id}', // Use ID for unique tag
                  child: Container(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white.withValues(alpha: 0.1), width: 2),
                      boxShadow: [const BoxShadow(color: Colors.black26, blurRadius: 8, offset: Offset(0, 4))],
                    ),
                    child: CircleAvatar(
                      radius: 35,
                      backgroundColor: Colors.grey[900],
                      backgroundImage: artistTrack.albumArtUrl.isNotEmpty
                          ? ResizeImage(CachedNetworkImageProvider(artistTrack.albumArtUrl), width: 224, height: 224)
                          : null,
                      child: artistTrack.albumArtUrl.isEmpty ? const Icon(Icons.person, color: Colors.white54) : null,
                    ),
                  ),
                ),
                const SizedBox(width: 20),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        artistName,
                        style: AppFont.style(
                          fontWeight: FontWeight.bold,
                          fontSize: 18,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        "Artist", // Simple subtitle
                        style: AppFont.style(
                          fontSize: 13,
                          color: Colors.white54,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.05),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.arrow_forward_ios_rounded, color: Colors.white54, size: 16),
                ),
              ],
            ),
          ),
      ),
    );
  }
}


