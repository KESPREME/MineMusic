import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../models/discover_models.dart';
import '../../../models/track.dart';
import '../../../providers/music_provider.dart';
import '../../../screens/all_genres_screen.dart' show AllGenresScreen;
import '../../../widgets/mood_art/mood_art_spec.dart';
import '../../../widgets/mood_art/mood_cover_art.dart';
import '../../../widgets/themed_genre_songs_screen.dart';
import '../../components/m3_empty.dart';
import '../../components/m3_press.dart';
import '../../shapes/m3_shapes.dart';
import '../../tokens/m3_corners.dart';
import '../../tokens/m3_type.dart';
import '../m3_open.dart';
import '../m3_fade_in.dart';
import '../m3_page.dart';
import '../m3_song_rows.dart';
import 'm3_cards.dart';
import 'm3_home_items.dart' show m3CollectionPage;
import 'm3_home_page.dart' show M3MoodsLoader, m3LoadMoods;
import 'm3_home_parts.dart';

/// Expressive Material You mood cards in a responsive grid, each opening its
/// mood page via container transform.
class M3MoodTiles extends StatelessWidget {
  const M3MoodTiles({super.key, required this.moods});

  final List<DiscoverMood> moods;

  static double cardHeight(BuildContext context, {double base = 108}) {
    final scaler = MediaQuery.textScalerOf(context);
    return math.max(base, 54.0 + scaler.scale(20.0) * 2.2);
  }

  @override
  Widget build(BuildContext context) {
    final height = cardHeight(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: kM3PageSide),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final columns = constraints.maxWidth > 600 ? 3 : 2;
          final width =
              (constraints.maxWidth - 10 * (columns - 1)) / columns;
          return Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final (i, mood) in moods.indexed)
                _M3ArtCard(
                  key: ValueKey(mood.params),
                  label: mood.title,
                  index: i,
                  width: width,
                  height: height,
                  page: (_) =>
                      M3MoodSongsPage(title: mood.title, params: mood.params),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// Material 3 Expressive mood/genre card sharing the procedural cover art,
/// styled with M3 Expressive corners, shape-squeeze press, expressive badge,
/// and Google Sans Flex typography.
class _M3ArtCard extends StatelessWidget {
  const _M3ArtCard({
    super.key,
    required this.label,
    required this.index,
    required this.page,
    required this.width,
    required this.height,
  });

  final String label;
  final int index;
  final WidgetBuilder page;
  final double width;
  final double height;

  static final _badgeShapes = [
    M3Shapes.softBurst,
    M3Shapes.cookie4Sided,
    M3Shapes.clover4Leaf,
    M3Shapes.sunny,
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final brightness = theme.brightness;
    final type = M3Type.of(context);
    final spec = MoodArtCatalog.resolve(label);
    final palette = spec.paletteFor(brightness);
    final badgeShape = _badgeShapes[index % _badgeShapes.length];

    BorderRadius radius(double pressed) => BorderRadius.circular(
        M3Corners.extraLarge - 10 * pressed.clamp(0.0, 1.0));

    return M3Open(
      page: page,
      corner: M3Corners.extraLarge,
      builder: (context, open) => M3Press(
        onTap: () => m3OpenOnce(open),
        semanticLabel: label,
        stateLayerColor: palette.ink,
        stateLayerShape: (pressed) =>
            RoundedRectangleBorder(borderRadius: radius(pressed)),
        builder: (context, pressed, states) {
          final r = radius(pressed);
          return SizedBox(
            width: width,
            height: height,
            child: ClipRRect(
              borderRadius: r,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  MoodCoverArt(spec: spec, brightness: brightness),
                  // Subtle M3 Expressive tonal outline
                  IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: r,
                        border: Border.all(
                          width: 1.0,
                          color: scheme.outlineVariant.withValues(
                            alpha: brightness == Brightness.dark ? 0.32 : 0.42,
                          ),
                        ),
                      ),
                    ),
                  ),
                  // Expressive M3 corner shape accent
                  ExcludeSemantics(
                    child: Align(
                      alignment: AlignmentDirectional.topStart,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: DecoratedBox(
                          decoration: ShapeDecoration(
                            color: palette.primary.withValues(
                              alpha: brightness == Brightness.dark ? 0.30 : 0.22,
                            ),
                            shape: M3ShapeBorder(badgeShape),
                          ),
                          child: const SizedBox.square(dimension: 14),
                        ),
                      ),
                    ),
                  ),
                  // Bottom-left Google Sans Flex label inside protected contrast zone
                  ExcludeSemantics(
                    child: Align(
                      alignment: AlignmentDirectional.bottomStart,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                        child: Text(
                          label,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: type.emphasized.titleMedium!.copyWith(
                            color: palette.ink,
                            height: 1.15,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Every mood and genre there is to browse.
class M3GenresPage extends StatefulWidget {
  const M3GenresPage({super.key, this.loadMoods = m3LoadMoods});

  final M3MoodsLoader loadMoods;

  @override
  State<M3GenresPage> createState() => _M3GenresPageState();
}

class _M3GenresPageState extends State<M3GenresPage> {
  List<DiscoverMood> _moods = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final moods = await widget.loadMoods();
      if (mounted) setState(() => _moods = moods);
    } catch (_) {
      // The genres below need no network to be listed.
    }
  }

  @override
  Widget build(BuildContext context) {
    final genres = AllGenresScreen.genres;
    return M3Page(
      title: 'Moods and genres',
      onRefresh: _load,
      slivers: [
        if (_moods.isNotEmpty) ...[
          const SliverToBoxAdapter(child: M3SectionHeading('Moods')),
          SliverToBoxAdapter(child: M3MoodTiles(moods: _moods)),
        ],
        const SliverToBoxAdapter(child: M3SectionHeading('Genres')),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: kM3PageSide),
          sliver: SliverLayoutBuilder(builder: (context, constraints) {
            final columns = constraints.crossAxisExtent > 600 ? 3 : 2;
            final width =
                (constraints.crossAxisExtent - 10 * (columns - 1)) / columns;
            final height = M3MoodTiles.cardHeight(context);
            return SliverToBoxAdapter(
              child: Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final (i, genre) in genres.indexed)
                    _M3ArtCard(
                      label: genre['name'] as String,
                      index: i,
                      width: width,
                      height: height,
                      page: (_) => ThemedGenreSongsScreen(
                          genre: genre['name'] as String),
                    ),
                ],
              ),
            );
          }),
        ),
      ],
    );
  }
}

/// The songs of one mood.
class M3MoodSongsPage extends StatefulWidget {
  const M3MoodSongsPage(
      {super.key, required this.title, required this.params});

  final String title;
  final String params;

  @override
  State<M3MoodSongsPage> createState() => _M3MoodSongsPageState();
}

class _M3MoodSongsPageState extends State<M3MoodSongsPage> {
  List<Track>? _tracks;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final tracks = await context
        .read<MusicProvider>()
        .fetchMoodTracks(widget.params, genre: widget.title);
    if (mounted) setState(() => _tracks = tracks);
  }

  @override
  Widget build(BuildContext context) {
    final tracks = _tracks;
    return M3Page(
      title: widget.title,
      onRefresh: _load,
      slivers: [
        if (tracks == null)
          const M3Wait()
        else if (tracks.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: M3Empty(
              icon: Icons.music_off_rounded,
              title: 'Nothing for ${widget.title}',
              message: 'Check your connection and try again.',
              actionLabel: 'Try again',
              onAction: _load,
            ),
          )
        else
          M3FadeIn.sliver(child: M3MoodResults(tracks: tracks)),
      ],
    );
  }
}

/// What a mood holds: its playlists as cards, then any songs.
class M3MoodResults extends StatelessWidget {
  const M3MoodResults({super.key, required this.tracks});

  final List<Track> tracks;

  @override
  Widget build(BuildContext context) {
    final songs = [for (final t in tracks) if (t.id.length == 11) t];
    final lists = [for (final t in tracks) if (t.id.length != 11) t];
    final music = context.read<MusicProvider>();
    return SliverMainAxisGroup(slivers: [
      if (lists.isNotEmpty)
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(kM3PageSide, 8, kM3PageSide, 16),
          sliver: SliverLayoutBuilder(builder: (context, constraints) {
            final columns =
                (constraints.crossAxisExtent / 180).floor().clamp(2, 5);
            final width =
                (constraints.crossAxisExtent - 12 * (columns - 1)) / columns;
            return SliverGrid.builder(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                crossAxisSpacing: 12,
                mainAxisSpacing: 16,
                mainAxisExtent: width + m3CaptionHeight(context),
              ),
              itemCount: lists.length,
              itemBuilder: (context, i) {
                final t = lists[i];
                return M3Card(
                  url: t.albumArtUrl,
                  icon: Icons.queue_music_rounded,
                  title: t.trackName,
                  subtitle: t.artistName,
                  width: width,
                  corner: M3Corners.large,
                  page: (_) => m3CollectionPage(t.id,
                      title: t.trackName, image: t.albumArtUrl),
                );
              },
            );
          }),
        ),
      if (songs.isNotEmpty)
        M3SongRows(
          tracks: songs,
          onPlay: (i) => music.playTrack(songs[i], playlistTracks: songs),
        ),
    ]);
  }
}

/// The songs of one genre.
class M3GenreSongsPage extends StatefulWidget {
  const M3GenreSongsPage({super.key, required this.genre});

  final String genre;

  @override
  State<M3GenreSongsPage> createState() => _M3GenreSongsPageState();
}

class _M3GenreSongsPageState extends State<M3GenreSongsPage> {
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    // After the frame: a cached genre is announced at once.
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load({bool force = false}) async {
    if (!mounted) return;
    await context
        .read<MusicProvider>()
        .fetchGenreTracks(widget.genre, forceRefresh: force);
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _retry() {
    setState(() => _loading = true);
    return _load(force: true);
  }

  Widget _problem(IconData icon, String title, String message) =>
      SliverFillRemaining(
        hasScrollBody: false,
        child: M3Empty.error(
          icon: icon,
          title: title,
          message: message,
          actionLabel: 'Try again',
          onAction: _retry,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final tracks =
        context.select<MusicProvider, List<Track>>((p) => p.genreTracks);
    final error =
        context.select<MusicProvider, String?>((p) => p.errorMessage) ?? '';
    final music = context.read<MusicProvider>();
    final Widget body;
    if (_loading) {
      body = const M3Wait();
    } else if (music.isOfflineMode && error.startsWith('Offline')) {
      body = _problem(Icons.wifi_off_rounded, 'You\'re offline',
          '${widget.genre} needs a connection.');
    } else if (error == 'Failed for ${widget.genre}.') {
      body = _problem(Icons.cloud_off_rounded,
          'Couldn\'t load ${widget.genre}', 'Check your connection.');
    } else if (tracks.isEmpty) {
      body = _problem(Icons.music_off_rounded, 'No songs found',
          'Nothing for ${widget.genre} right now.');
    } else {
      body = M3FadeIn.sliver(
        child: M3SongRows(
          tracks: tracks,
          onPlay: (i) => music.playTrack(tracks[i], playlistTracks: tracks),
        ),
      );
    }
    return M3Page(
        title: widget.genre, onRefresh: _retry, slivers: [body]);
  }
}
