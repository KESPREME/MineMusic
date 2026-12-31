import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../models/playlist.dart';
import '../../../models/track.dart';
import '../../../providers/music_provider.dart';
import '../../components/m3_buttons.dart';
import '../../components/m3_empty.dart';
import '../../components/m3_search_field.dart';
import '../../player/m3_mini_host.dart';
import '../m3_foot_fade.dart';
import '../m3_page.dart';
import '../m3_song_rows.dart';
import 'm3_collections.dart';
import 'm3_library_parts.dart';
import 'm3_playlist_actions.dart';
import 'm3_shifter.dart';

/// Looks through the listener's playlists and recently played songs.
class M3LibrarySearchPage extends StatefulWidget {
  const M3LibrarySearchPage({super.key});

  @override
  State<M3LibrarySearchPage> createState() => _M3LibrarySearchPageState();
}

class _M3LibrarySearchPageState extends State<M3LibrarySearchPage>
    with SingleTickerProviderStateMixin {
  final _words = TextEditingController();
  late final M3Shifter _shifter = M3Shifter(this);

  /// Kept while the page is open, as on the glass one.
  final _recents = <String>[];
  String _query = '';

  @override
  void dispose() {
    _words.dispose();
    _shifter.dispose();
    super.dispose();
  }

  void _remember(String query) {
    final q = query.trim();
    if (q.isEmpty || _recents.contains(q)) return;
    setState(() {
      _recents.insert(0, q);
      if (_recents.length > 5) _recents.removeLast();
    });
  }

  @override
  Widget build(BuildContext context) =>
      M3ClearOfMini(child: Builder(builder: _body));

  Widget _body(BuildContext context) {
    final music = context.watch<MusicProvider>();
    final q = _query.trim().toLowerCase();
    final playlists = <Playlist>[
      if (q.isNotEmpty)
        for (final p in music.userPlaylists)
          if (p.name.toLowerCase().contains(q)) p,
    ];
    final songs = <Track>[
      if (q.isNotEmpty)
        for (final t in music.recentlyPlayed)
          if (t.trackName.toLowerCase().contains(q) ||
              t.artistName.toLowerCase().contains(q))
            t,
    ];

    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surface,
      body: M3FootFade(child: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: M3SearchField(
                controller: _words,
                hint: 'Search your library',
                autofocus: true,
                onChanged: (v) => setState(() => _query = v),
                onSubmitted: _remember,
                onBack: () => Navigator.of(context).maybePop(),
              ),
            ),
            Expanded(
              child: q.isEmpty
                  ? _start()
                  : playlists.isEmpty && songs.isEmpty
                      ? const M3Empty(
                          icon: Icons.search_off_rounded,
                          title: 'Nothing in your library',
                          message: 'Try other words.',
                        )
                      : CustomScrollView(
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          slivers: [
                            if (playlists.isNotEmpty) ...[
                              const SliverToBoxAdapter(
                                  child: M3SectionHeading('Playlists')),
                              M3CollectionSliver(
                                grid: false,
                                shifter: _shifter,
                                items: [
                                  for (final p in playlists)
                                    M3Collection(
                                      id: p.id,
                                      title: p.name,
                                      subtitle: m3Count(p.tracks.length),
                                      art: (_) => m3PlaylistArt(p),
                                      page: (_) => m3PlaylistPage(p),
                                    ),
                                ],
                              ),
                            ],
                            if (songs.isNotEmpty) ...[
                              const SliverToBoxAdapter(
                                  child: M3SectionHeading('Songs',
                                      subtitle: 'Recently played')),
                              M3SongRows(
                                tracks: songs,
                                onPlay: (i) => music.playTrack(songs[i],
                                    playlistTracks: songs),
                              ),
                            ],
                            const M3PageEnd(),
                          ],
                        ),
            ),
          ],
        ),
      )),
    );
  }

  Widget _start() => _recents.isEmpty
      ? const M3Empty(
          icon: Icons.history_rounded,
          title: 'Search your playlists and songs',
        )
      : ListView(
          children: [
            for (final q in _recents)
              ListTile(
                leading: const Icon(Icons.history_rounded),
                title: Text(q),
                onTap: () => setState(() {
                  _words.text = q;
                  _query = q;
                }),
                trailing: M3IconButton(
                  icon: Icons.close_rounded,
                  semanticLabel: 'Remove $q',
                  onPressed: () => setState(() => _recents.remove(q)),
                ),
              ),
          ],
        );
}
