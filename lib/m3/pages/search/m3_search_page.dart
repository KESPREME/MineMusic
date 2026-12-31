import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/navigation/root_navigator.dart';
import '../../../models/search_history_entry.dart';
import '../../../models/track.dart';
import '../../../presentation/home/home_collections.dart'
    show loadCollectionTracks;
import '../../../providers/music_provider.dart';
import '../../../services/search_history_store.dart';
import '../../../utils/read_signature.dart';
import '../../../widgets/song_sheet_plan.dart';
import '../../../widgets/themed_artist_detail_screen.dart';
import '../../../widgets/themed_playlist_detail_screen.dart';
import '../../../widgets/themed_settings_screen.dart';
import '../../components/m3_buttons.dart';
import '../../components/m3_chip.dart';
import '../../components/m3_connected_group.dart';
import '../../components/m3_empty.dart';
import '../../components/m3_loading_indicator.dart';
import '../../components/m3_press.dart';
import '../../components/m3_search_field.dart';
import '../../components/m3_track_row.dart';
import '../../sheets/m3_song_sheets.dart';
import '../../tokens/m3_corners.dart';
import '../../tokens/m3_motion.dart';
import '../../tokens/m3_type.dart';
import '../library/m3_collection_sheet.dart';
import '../library/m3_library_parts.dart';
import '../library/m3_playlist_actions.dart';
import '../m3_foot_fade.dart';
import '../m3_page.dart';
import '../m3_song_rows.dart';
import '../m3_art.dart';
import '../../player/m3_mini_host.dart';

const _kinds = {
  SearchKind.songs: 'Songs',
  SearchKind.videos: 'Videos',
  SearchKind.albums: 'Albums',
  SearchKind.artists: 'Artists',
  SearchKind.playlists: 'Playlists',
};

/// Search: recents, suggestions while waiting, and results of one kind at a
/// time with the best one large. The listener's own library is a second source.
class M3SearchPage extends StatefulWidget {
  const M3SearchPage({
    super.key,
    this.controller,
    this.initialQuery,
    this.onPushDetail,
  });

  final TextEditingController? controller;
  final String? initialQuery;

  /// Opens a page where the shell wants it.
  final void Function(Widget screen)? onPushDetail;

  @override
  State<M3SearchPage> createState() => _M3SearchPageState();
}

class _M3SearchPageState extends State<M3SearchPage> {
  late final TextEditingController _words =
      widget.controller ?? TextEditingController();
  final _focus = FocusNode();
  final _history = SearchHistoryStore();
  List<SearchHistoryEntry> _recents = const [];

  /// Until then it is not known that there are none.
  bool _recentsRead = false;
  Timer? _debounce;
  String _query = '';
  SearchKind _kind = SearchKind.songs;
  bool _library = false;

  @override
  void initState() {
    super.initState();
    // The shell takes this page away while a result is open; the provider
    // still holds the search.
    final music = context.read<MusicProvider>();
    final initial = widget.initialQuery ?? '';
    if (initial.isNotEmpty) {
      _words.text = initial;
      WidgetsBinding.instance
          .addPostFrameCallback((_) => mounted ? _commit(initial) : null);
    } else if (music.activeSearchQuery.isNotEmpty) {
      _words.text = music.activeSearchQuery;
      _kind = music.activeSearchKind;
    }
    _query = _words.text;
    _words.addListener(_changed);
    _history.load().then((_) {
      if (!mounted) return;
      setState(() {
        _recents = _history.entries;
        _recentsRead = true;
      });
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _words.removeListener(_changed);
    if (widget.controller == null) _words.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _changed() {
    _debounce?.cancel();
    if (_words.text == _query) return;
    _debounce = Timer(M3Motion.typingRest, () {
      if (!mounted) return;
      setState(() => _query = _words.text);
      if (_query.trim().isEmpty) {
        context.read<MusicProvider>().clearSearchResults();
      } else {
        _search(_query);
      }
    });
  }

  void _search(String query, {bool fresh = false}) {
    if (query.trim().isEmpty || _library) return;
    final music = context.read<MusicProvider>();
    music.commitSearch(query, _kind, forceRefresh: fresh);
    music.fetchSearchSuggestions(query);
  }

  /// A search the listener asked for by name: it is remembered.
  void _commit(String query, {bool fresh = false}) {
    final q = query.trim();
    if (q.isEmpty) return;
    _debounce?.cancel();
    setState(() => _query = q);
    if (_words.text != q) _words.text = q;
    _remember(q);
    _search(q, fresh: fresh);
  }

  void _remember(String query) {
    final q = query.trim();
    if (q.isEmpty) return;
    context.read<MusicProvider>().rememberSearchQuery(q);
    _history.addQuery(q).then((_) {
      if (mounted) setState(() => _recents = _history.entries);
    });
  }

  void _rememberSong(Track t) {
    _history
        .addTrack(
            id: t.id,
            title: t.trackName,
            artist: t.artistName,
            artworkUrl: t.albumArtUrl)
        .then((_) {
      if (mounted) setState(() => _recents = _history.entries);
    });
  }

  void _pushDetail(Widget screen) {
    _focus.unfocus();
    final push = widget.onPushDetail;
    if (push != null) return push(screen);
    // A page of its own, opened by a link: what it leads to goes on top of it.
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
  }

  /// Closes the keyboard first, then search.
  void _back() {
    if (View.of(context).viewInsets.bottom > 0) {
      _focus.unfocus();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  void _setKind(SearchKind kind) {
    setState(() => _kind = kind);
    _search(_query);
  }

  void _setSource(bool library) {
    setState(() => _library = library);
    _search(_query);
  }

  @override
  Widget build(BuildContext context) =>
      M3ClearOfMini(child: Builder(builder: _body));

  Widget _body(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: scheme.surface,
      resizeToAvoidBottomInset: false,
      body: M3FootFade(child: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: M3SearchField(
                controller: _words,
                focusNode: _focus,
                autofocus: true,
                hint: 'Search songs, artists and albums',
                onSubmitted: _commit,
                onBack: _back,
                trailing: M3IconButton(
                  icon: Icons.account_circle_rounded,
                  semanticLabel: 'Account and settings',
                  onPressed: () => pushAboveShell<void>(
                      context, const ThemedSettingsScreen()),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: M3ConnectedGroup<bool>(
                segments: const [
                  M3Segment(value: false, label: 'Mine Music'),
                  M3Segment(value: true, label: 'Your library'),
                ],
                selected: {_library},
                onChanged: (s) => _setSource(s.first),
              ),
            ),
            if (!_library)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(
                  children: [
                    for (final MapEntry(:key, :value) in _kinds.entries)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(end: 8),
                        child: M3Chip(
                          label: value,
                          selected: _kind == key,
                          onSelected: (_) => _setKind(key),
                        ),
                      ),
                  ],
                ),
              ),
            Expanded(
              child: Selector<MusicProvider, ReadSignature>(
                selector: (_, p) => ReadSignature([
                  p.searchedTracks,
                  p.videoSearchResults,
                  p.albumSearchResults,
                  p.artistTracks,
                  p.playlistSearchResults,
                  p.searchSuggestions,
                  p.searchPhase,
                  p.activeSearchKind,
                  p.activeSearchQuery,
                  p.errorMessage,
                  p.isOfflineMode,
                  p.localTracks,
                  p.userPlaylists,
                  p.currentTrack?.id,
                  p.isPlaying,
                ]),
                builder: (context, _, __) => CustomScrollView(
                  // Each search keeps its own place.
                  key: PageStorageKey('search:$_library:${_kind.name}:$_query'),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  slivers: [
                    ..._slivers(context.read<MusicProvider>()),
                    const M3PageEnd(),
                    SliverToBoxAdapter(
                      child: SizedBox(
                          height: MediaQuery.viewInsetsOf(context).bottom),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      )),
    );
  }

  Widget _fill(Widget child) =>
      SliverFillRemaining(hasScrollBody: false, child: child);

  List<Widget> _slivers(MusicProvider music) {
    final q = _query.trim();
    if (_library) return _librarySlivers(music, q);
    if (q.isEmpty) return _start(music);

    final results = switch (_kind) {
      SearchKind.songs => music.searchedTracks,
      SearchKind.videos => music.videoSearchResults,
      SearchKind.albums => music.albumSearchResults,
      SearchKind.artists => music.artistTracks,
      SearchKind.playlists => music.playlistSearchResults,
    };
    final mine = music.activeSearchKind == _kind;
    final phase = music.searchPhase;

    if (mine && phase == SearchPhase.loading) return _waiting(music, q);
    if (mine && phase == SearchPhase.error) {
      return [
        _fill(music.isOfflineMode
            ? M3Empty.error(
                icon: Icons.wifi_off_rounded,
                title: 'You are offline',
                message: 'Your library can still be searched.',
                actionLabel: 'Go online',
                onAction: () {
                  music.goOnline();
                  _commit(q, fresh: true);
                },
              )
            : M3Empty.error(
                title: 'Could not complete the search',
                message: music.errorMessage,
                actionLabel: 'Try again',
                onAction: () => _commit(q, fresh: true),
              )),
      ];
    }
    if (results.isEmpty) {
      // Still waiting for the pause in typing.
      if (!mine || phase == SearchPhase.idle) return _waiting(music, q);
      return [
        _fill(M3Empty(
          icon: Icons.search_off_rounded,
          title: 'No ${_kinds[_kind]!.toLowerCase()} found',
          message: 'Try a different search.',
        )),
      ];
    }
    return _results(music, results);
  }

  List<Widget> _waiting(MusicProvider music, String q) {
    final suggestions = music.searchSuggestions;
    if (suggestions.isEmpty) {
      return [
        _fill(const M3LoadingGate(
            loading: true, child: SizedBox.expand())),
      ];
    }
    final terms = [q, ...suggestions];
    return [
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: kM3PageSide),
        sliver: M3RowGroup.sliver(
          itemCount: terms.length,
          itemBuilder: (context, i) => M3TrackRow(
            title: i == 0 ? 'Search "${terms[i]}"' : terms[i],
            cover: Icon(
                i == 0 ? Icons.search_rounded : Icons.north_west_rounded),
            onTap: () {
              _focus.unfocus();
              _commit(terms[i]);
            },
          ),
        ),
      ),
    ];
  }

  List<Widget> _start(MusicProvider music) {
    if (_recents.isEmpty) {
      if (!_recentsRead) return const [];
      return [
        _fill(const M3Empty(
          icon: Icons.search_rounded,
          title: 'Search songs, artists and albums',
        )),
      ];
    }
    final recents = _recents;
    return [
      SliverToBoxAdapter(
        child: M3SectionHeading(
          'Recent searches',
          actionLabel: 'Clear all',
          onAction: () {
            setState(() => _recents = const []);
            _history.clear();
          },
        ),
      ),
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: kM3PageSide),
        sliver: M3RowGroup.sliver(
          itemCount: recents.length,
          itemBuilder: (context, i) {
            final e = recents[i];
            final song = e.kind == SearchHistoryKind.track;
            return M3TrackRow(
              key: ValueKey('recent:${e.id}'),
              title: e.title,
              subtitle: e.subtitle.isEmpty ? null : e.subtitle,
              cover: e.hasArtwork
                  ? M3Art(e.artworkUrl)
                  : const Icon(Icons.history_rounded),
              onTap: () {
                _focus.unfocus();
                if (!song) return _commit(e.title);
                music.playTrack(Track(
                  id: e.id,
                  trackName: e.title,
                  artistName: e.subtitle,
                  albumName: '',
                  previewUrl: '',
                  albumArtUrl: e.artworkUrl,
                ));
              },
              trailing: M3IconButton(
                icon: Icons.close_rounded,
                semanticLabel: 'Remove ${e.title}',
                onPressed: () {
                  setState(() => _recents = [
                        for (final r in _recents)
                          if (r.id != e.id) r,
                      ]);
                  _history.remove(e.id);
                },
              ),
            );
          },
        ),
      ),
    ];
  }

  // --- Results --------------------------------------------------------------

  void _open(Track r) {
    _remember(_query);
    switch (_kind) {
      case SearchKind.artists:
        _pushDetail(ThemedArtistDetailScreen(
          artistId: r.id,
          artistName: r.trackName,
          artistImage: r.albumArtUrl,
        ));
      case SearchKind.albums:
        final id = r.id;
        final album = id.startsWith('MPREb_') || id.startsWith('OLAK');
        if (album ||
            id.startsWith('VL') ||
            id.startsWith('PL') ||
            id.startsWith('RDCLAK')) {
          _pushDetail(ThemedPlaylistDetailScreen(
            playlistId: id,
            playlistName: r.trackName,
            playlistImage: r.albumArtUrl,
            artistNameHint: album ? r.artistName : null,
          ));
        } else {
          showM3SongSheet(context,
              track: r, origin: SongSheetOrigin.search);
        }
      case SearchKind.playlists:
        _pushDetail(ThemedPlaylistDetailScreen(
          playlistId: r.id,
          playlistName: r.trackName,
          playlistImage: r.albumArtUrl,
        ));
      case SearchKind.songs:
      case SearchKind.videos:
        break;
    }
  }

  bool get _playable =>
      _kind == SearchKind.songs || _kind == SearchKind.videos;

  String _line(Track r) => switch (_kind) {
        SearchKind.artists => 'Artist',
        SearchKind.playlists => 'Playlist',
        SearchKind.albums => r.artistName.isEmpty ? 'Album' : r.artistName,
        _ => r.artistName,
      };

  void _play(MusicProvider music, List<Track> list, int i) {
    final track = list[i];
    _kind == SearchKind.songs ? _rememberSong(track) : _remember(_query);
    if (music.currentTrack?.id == track.id) {
      music.isPlaying ? music.pauseTrack() : music.resumeTrack();
    } else {
      music.playTrack(track, playlistTracks: list);
    }
  }

  /// The sheet of an album or playlist result, or of a song.
  VoidCallback? _more(MusicProvider music, Track r) {
    if (_playable) {
      return () => showM3SongSheet(context,
          track: r, origin: SongSheetOrigin.search);
    }
    if (_kind == SearchKind.artists) return null;
    final album = _kind == SearchKind.albums;
    final artist = r.artistName.trim();
    return () => showM3CollectionSheet(
          context,
          title: r.trackName,
          subtitle: album
              ? (artist.isEmpty ? 'Album' : 'Album by $artist')
              : 'Playlist',
          collectionId: r.id,
          artistName: album && artist.isNotEmpty ? artist : null,
          cover: m3MenuCover(r.albumArtUrl),
          loadTracks: () => loadCollectionTracks(music, r.id),
        );
  }

  List<Widget> _results(MusicProvider music, List<Track> list) {
    final top = list.first;
    final rest = list.sublist(1);
    final current = _playable && music.currentTrack?.id == top.id;
    return [
      SliverToBoxAdapter(
        child: _TopResult(
          title: top.trackName,
          subtitle: _line(top),
          image: top.albumArtUrl,
          round: _kind == SearchKind.artists,
          current: current,
          playing: current && music.isPlaying,
          play: _playable,
          onTap: () {
            _focus.unfocus();
            _playable ? _play(music, list, 0) : _open(top);
          },
          onMore: _more(music, top),
        ),
      ),
      if (rest.isNotEmpty)
        if (_playable)
          M3SongRows(
            tracks: rest,
            origin: SongSheetOrigin.search,
            onPlay: (i) => _play(music, list, i + 1),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: kM3PageSide),
            sliver: M3RowGroup.sliver(
              itemCount: rest.length,
              itemBuilder: (context, i) {
                final r = rest[i];
                final more = _more(music, r);
                final art = M3Art(r.albumArtUrl,
                    icon: _kind == SearchKind.artists
                        ? Icons.person_rounded
                        : Icons.album_rounded);
                return M3TrackRow(
                  key: ValueKey(r.id),
                  title: r.trackName,
                  subtitle: _line(r),
                  cover: _kind == SearchKind.artists
                      ? ClipOval(child: art)
                      : art,
                  onTap: () => _open(r),
                  onLongPress: more,
                  trailing: more == null
                      ? null
                      : M3IconButton(
                          icon: Icons.more_vert_rounded,
                          semanticLabel: 'More for ${r.trackName}',
                          onPressed: more,
                        ),
                );
              },
            ),
          ),
    ];
  }

  // --- The listener's own ---------------------------------------------------

  List<Widget> _librarySlivers(MusicProvider music, String query) {
    final q = query.toLowerCase();
    if (q.isEmpty) {
      return [
        _fill(const M3Empty(
          icon: Icons.library_music_rounded,
          title: 'Search your downloads and playlists',
        )),
      ];
    }
    final songs = [
      for (final t in music.localTracks)
        if (t.trackName.toLowerCase().contains(q) ||
            t.artistName.toLowerCase().contains(q) ||
            t.albumName.toLowerCase().contains(q))
          t,
    ];
    final playlists = [
      for (final p in music.userPlaylists)
        if (p.name.toLowerCase().contains(q)) p,
    ];
    if (songs.isEmpty && playlists.isEmpty) {
      return [
        _fill(const M3Empty(
          icon: Icons.search_off_rounded,
          title: 'Nothing in your library',
          message: 'Try a different search.',
        )),
      ];
    }
    return [
      if (playlists.isNotEmpty) ...[
        const SliverToBoxAdapter(child: M3SectionHeading('Playlists')),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: kM3PageSide),
          sliver: M3RowGroup.sliver(
            itemCount: playlists.length,
            itemBuilder: (context, i) {
              final p = playlists[i];
              return M3TrackRow(
                key: ValueKey(p.id),
                title: p.name,
                subtitle: 'Playlist · ${m3Count(p.tracks.length)}',
                cover: m3PlaylistArt(p),
                onTap: () => _pushDetail(m3PlaylistPage(p)),
              );
            },
          ),
        ),
      ],
      if (songs.isNotEmpty) ...[
        const SliverToBoxAdapter(child: M3SectionHeading('Songs')),
        M3SongRows(
          tracks: songs,
          origin: SongSheetOrigin.liked,
          onPlay: (i) => music.playTrack(songs[i], playlistTracks: songs),
        ),
      ],
    ];
  }
}

/// The best match, large.
class _TopResult extends StatelessWidget {
  const _TopResult({
    required this.title,
    required this.subtitle,
    required this.image,
    required this.round,
    required this.current,
    required this.playing,
    required this.play,
    required this.onTap,
    required this.onMore,
  });

  final String title;
  final String subtitle;
  final String image;
  final bool round;
  final bool current;
  final bool playing;

  /// A tap plays it.
  final bool play;
  final VoidCallback onTap;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final fill =
        current ? scheme.primaryContainer : scheme.surfaceContainerHigh;
    final ink = current ? scheme.onPrimaryContainer : scheme.onSurface;
    final quiet =
        current ? scheme.onPrimaryContainer : scheme.onSurfaceVariant;
    final radius = BorderRadius.circular(M3Corners.extraLarge);
    final art = M3Art(image,
        icon: round ? Icons.person_rounded : Icons.music_note_rounded);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: DecoratedBox(
        decoration: BoxDecoration(color: fill, borderRadius: radius),
        child: Row(
          children: [
            Expanded(
              child: M3Press(
                onTap: onTap,
                onLongPress: onMore,
                semanticLabel: 'Top result, $title, $subtitle'
                    '${current ? (playing ? ', now playing' : ', paused') : ''}',
                stateLayerColor: ink,
                stateLayerShape: (_) =>
                    RoundedRectangleBorder(borderRadius: radius),
                builder: (context, pressed, states) => Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      Transform.scale(
                        scale: 1 - .05 * pressed,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(
                              round ? 48 : M3Corners.large),
                          child: SizedBox.square(dimension: 96, child: art),
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: type.emphasized.titleLarge!
                                  .copyWith(color: ink),
                            ),
                            Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: type.baseline.bodyMedium!
                                  .copyWith(color: quiet),
                            ),
                            if (play) ...[
                              const SizedBox(height: 4),
                              Icon(
                                playing
                                    ? Icons.pause_circle_filled_rounded
                                    : Icons.play_circle_fill_rounded,
                                size: 32,
                                color: current ? ink : scheme.primary,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (onMore != null)
              M3IconButton(
                icon: Icons.more_vert_rounded,
                semanticLabel: 'More for $title',
                onPressed: onMore,
              ),
          ],
        ),
      ),
    );
  }
}
