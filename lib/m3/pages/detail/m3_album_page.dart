import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/navigation/sheet_stack.dart';
import '../../../core/navigation/root_navigator.dart';
import '../../../models/bitchord_page_models.dart';
import '../../../models/track.dart';
import '../../../presentation/detail/album_page.dart';
import '../../../presentation/detail/detail_canvas.dart';
import '../../../presentation/detail/detail_page_loader.dart';
import '../../../presentation/detail/pending_play.dart';
import '../../../providers/music_provider.dart';
import '../../../services/innertube/track_artist_credit.dart';
import '../../../widgets/artist_picker_sheet.dart' show ArtistPickerSheet;
import '../../../widgets/bitchord_detail/release_header.dart'
    show releaseMetaLine;
import '../../../widgets/covered_gate.dart';
import '../../../widgets/song_sheet_plan.dart';
import '../../../widgets/themed_artist_detail_screen.dart';
import '../../components/m3_buttons.dart';
import '../../components/m3_empty.dart';
import '../../components/m3_snack.dart';
import '../../sheets/m3_artist_sheet.dart';
import '../../sheets/m3_song_sheets.dart';
import '../../tokens/m3_type.dart';
import '../m3_fade_in.dart';
import '../m3_page.dart';
import '../m3_song_rows.dart';
import 'm3_detail_art.dart';
import 'm3_detail_frame.dart';
import 'm3_detail_parts.dart';
import 'm3_shelves.dart';

/// How an album's songs are ordered. The same as the other theme's.
enum M3AlbumSort {
  albumOrder('Album order', Icons.format_list_numbered_rounded),
  title('Title', Icons.sort_by_alpha_rounded),
  duration('Longest first', Icons.timer_outlined);

  const M3AlbumSort(this.label, this.icon);

  final String label;
  final IconData icon;
}

/// The positions of [tracks] in [sort] order; ties keep album order.
List<int> m3AlbumPositions(List<Track> tracks, M3AlbumSort sort) {
  final positions = [for (var i = 0; i < tracks.length; i++) i];
  int tie(int c, int a, int b) => c != 0 ? c : a.compareTo(b);
  switch (sort) {
    case M3AlbumSort.albumOrder:
      break;
    case M3AlbumSort.title:
      positions.sort((a, b) => tie(
          tracks[a]
              .trackName
              .toLowerCase()
              .compareTo(tracks[b].trackName.toLowerCase()),
          a,
          b));
    case M3AlbumSort.duration:
      positions.sort((a, b) => tie(
          (tracks[b].durationMs ?? 0).compareTo(tracks[a].durationMs ?? 0),
          a,
          b));
  }
  return positions;
}

class M3AlbumPage extends StatefulWidget {
  const M3AlbumPage({
    super.key,
    required this.albumId,
    required this.albumName,
    this.artistName,
    this.albumImage,
    this.cachedTracks,
  });

  final String albumId;
  final String albumName;
  final String? artistName;
  final String? albumImage;
  final List<Track>? cachedTracks;

  @override
  State<M3AlbumPage> createState() => _M3AlbumPageState();
}

class _M3AlbumPageState extends State<M3AlbumPage> {
  bool _loading = true;
  Object? _failure;
  List<Track> _tracks = [];
  AlbumPage? _page;
  M3AlbumSort _sort = M3AlbumSort.albumOrder;
  bool _searching = false;
  final _search = TextEditingController();
  String _query = '';
  final _scroll = ScrollController();

  final RouteEntrance _entrance = RouteEntrance();
  late final DetailPageLoader<AlbumPage> _loader = DetailPageLoader<AlbumPage>(
    entrance: _entrance,
    request: () => loadAlbumPage(
      context.read<MusicProvider>(),
      albumId: widget.albumId,
      albumName: widget.albumName,
      artistName: widget.artistName,
    ),
    apply: _apply,
    fail: _fail,
  );
  late final ReconnectListener _reconnect;
  final DetailCanvas _canvas = DetailCanvas();
  final PendingPlay _pending = PendingPlay();

  String? get _artist {
    final named = _page?.artist ?? widget.artistName;
    if (isUsableArtistName(named)) return named;
    final first = _tracks.firstOrNull?.artistName;
    return isUsableArtistName(first) ? first : null;
  }

  /// The artist there is a page for: a compilation has none.
  String? get _linkable {
    final artist = _artist;
    return artist?.trim().toLowerCase() == 'various artists' ? null : artist;
  }

  String get _cover {
    final tapped = widget.albumImage ??
        widget.cachedTracks?.firstOrNull?.albumArtUrl ??
        '';
    if (tapped.isNotEmpty) return tapped;
    return _page?.coverUrl ?? _tracks.firstOrNull?.albumArtUrl ?? '';
  }

  String get _title => _page?.title ?? widget.albumName;

  @override
  void initState() {
    super.initState();
    _reconnect = ReconnectListener(context.read<MusicProvider>(), () {
      if (mounted && _failure != null) _retry();
    });
    final cached = widget.cachedTracks;
    if (cached != null && cached.isNotEmpty) {
      _tracks = cached;
      _loading = false;
      _startCanvas();
    } else {
      _loader.load();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _entrance.attach(context);
    _canvas.playerCovers = CoveredScope.of(context);
    _canvas.watchPage(context);
  }

  @override
  void dispose() {
    _loader.dispose();
    _reconnect.dispose();
    _canvas.dispose();
    _entrance.dispose();
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _startCanvas() {
    _entrance.done.then((_) {
      if (mounted && !MediaQuery.disableAnimationsOf(context)) {
        _canvas.start(widget.albumName, _artist ?? '');
      }
    });
  }

  void _apply(AlbumPage page) {
    if (!mounted) return;
    setState(() {
      _page = page;
      _tracks = page.tracks;
      _loading = false;
      _failure = null;
    });
    _startCanvas();
    final asked = _pending.take(context.read<MusicProvider>());
    if (asked != null) _play(asked);
  }

  void _fail(Object error) {
    if (!mounted) return;
    _pending.drop();
    setState(() {
      _failure = error;
      _loading = false;
    });
  }

  void _retry() {
    setState(() {
      _failure = null;
      _loading = true;
    });
    _loader.load();
  }

  // ── Playing ──────────────────────────────────────────────────────────────

  List<Track> get _ordered => _sort == M3AlbumSort.albumOrder
      ? _tracks
      : [for (final p in m3AlbumPositions(_tracks, _sort)) _tracks[p]];

  void _play(DetailPlay play) {
    final music = context.read<MusicProvider>();
    if (_loading) {
      setState(() => _pending.remember(play, music));
    } else if (_tracks.isEmpty) {
      showM3Snack(context, message: 'Nothing to play yet');
    } else {
      music.playTrackList(
          play == DetailPlay.shuffled
              ? (List<Track>.of(_tracks)..shuffle())
              : _ordered,
          initialIndex: 0,
          playlistId: MusicProvider.contextNamed(_title));
    }
  }

  // ── Actions ──────────────────────────────────────────────────────────────

  Future<void> _save(BuildContext context) async {
    if (_tracks.isEmpty) return;
    final title = _title;
    final made = await context.read<MusicProvider>().createPlaylistWith(
          name: title,
          tracks: _tracks,
          imageUrl: _cover,
        );
    if (!context.mounted) return;
    showM3Snack(context,
        message: made == null
            ? "Couldn't save the playlist"
            : 'Saved "$title" to your playlists');
  }

  void _share() {
    final id = widget.albumId;
    final link = (id.startsWith('MPREb_') || id.startsWith('OLAK'))
        ? '\nhttps://music.youtube.com/browse/$id'
        : '';
    final artist = _artist;
    final by = artist == null ? '' : ' by $artist';
    SharePlus.instance.share(ShareParams(text: '$_title$by$link'));
  }

  void _openArtist(BuildContext context) {
    final artist = _linkable;
    if (artist == null) return;
    if (ArtistPickerSheet.parseArtists(artist).length > 1) {
      openM3ArtistOrPicker(context, artist);
      return;
    }
    (mainNavigatorKey.currentState ?? Navigator.of(context))
        .push(MaterialPageRoute<void>(
      builder: (_) => ThemedArtistDetailScreen(
        artistId: _page?.artistId ?? 'artist_${widget.albumName}',
        artistName: artist,
        artistImage: _cover,
      ),
    ));
  }

  void _more(BuildContext context) {
    m3ShowChoices(context, title: _title, choices: [
      M3Choice(Icons.queue_play_next_rounded, 'Play next',
          () => m3PlayNext(context, _ordered)),
      M3Choice(Icons.queue_music_rounded, 'Add to queue',
          () => m3Queue(context, _ordered)),
      M3Choice.over(
          Icons.playlist_add_rounded,
          'Add to a playlist',
          () async => await showM3AddToPlaylistSheet(context, _tracks)
              ? sheetDone
              : null),
      M3Choice(Icons.library_add_rounded, 'Save as playlist',
          () => _save(context)),
      if (m3CanDownload(_tracks))
        M3Choice(Icons.download_rounded, 'Download album',
            () => m3Download(context, _tracks)),
      M3Choice(Icons.ios_share_rounded, 'Share', _share),
      if (_linkable case final artist?)
        // Several to pick from: that is a choice, made over the menu.
        if (ArtistPickerSheet.parseArtists(artist).length > 1)
          M3Choice.over(Icons.person_rounded, 'Go to artist', () async {
            final picked = await pickM3Artist(context, artist);
            return picked == null
                ? null
                : () => openM3ArtistOrPicker(context, picked);
          })
        else
          M3Choice(Icons.person_rounded, 'Go to artist',
              () => _openArtist(context)),
    ]);
  }

  void _sortSheet(BuildContext context) {
    m3ShowChoices(context, title: 'Sort by', choices: [
      for (final s in M3AlbumSort.values)
        M3Choice(s.icon, s.label, () => setState(() => _sort = s),
            active: s == _sort),
    ]);
  }

  void _closeSearch() => setState(() {
        _searching = false;
        _query = '';
        _search.clear();
      });

  // ── Build ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) => M3CoverScope(
        url: _cover,
        child: PopScope(
          canPop: !_searching,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && _searching) _closeSearch();
          },
          child: Builder(builder: _body),
        ),
      );

  Widget _body(BuildContext context) {
    final music = context.read<MusicProvider>();
    final ids = [for (final t in _tracks) t.id];
    final now = m3PlayingHere(context, ids, null);
    var seconds = 0;
    for (final t in _tracks) {
      seconds += ((t.durationMs ?? 0) / 1000).round();
    }
    // The line is there from the start: nothing moves when it is known.
    final facts = _loading
        ? ' '
        : releaseMetaLine(
            kind: _page?.kind ?? 'Album',
            year: _page?.year,
            trackCount: _tracks.length,
            totalSeconds: seconds,
          );
    void play() {
      if (now.here) {
        now.playing ? music.pauseTrack() : music.resumeTrack();
      } else {
        _play(DetailPlay.inOrder);
      }
    }

    final empty = !_loading && _failure == null && _tracks.isEmpty;
    return M3DetailFrame(
      controller: _scroll,
      title: _title,
      byline: _artist,
      onByline: _linkable == null ? null : () => _openArtist(context),
      facts: facts,
      cover: Stack(
        fit: StackFit.expand,
        children: [
          M3CoverImage(_cover, large: true, under: m3Tapped(context)),
          DetailCanvasLayer(canvas: _canvas),
        ],
      ),
      coverSharp: m3SharpImage(_cover),
      playing: now.playing,
      onPlay: _tracks.isEmpty ? null : play,
      buttons: m3HeaderButtons(
        here: now.here,
        playing: now.playing,
        waiting: _pending.asked != null,
        onPlay: play,
        onShuffle: () => _play(DetailPlay.shuffled),
        shuffle: _loading || _tracks.length > 1,
        rest: [
          if (_loading || m3CanDownload(_tracks)) M3DownloadButton(_tracks),
          M3IconButton(
            icon: Icons.more_vert_rounded,
            semanticLabel: 'More',
            onPressed: () => _more(context),
          ),
        ],
      ),
      slivers: _loading
          ? const [M3WaitSliver()]
          : _tracks.isEmpty
              ? [M3EmptySliver(_problem(music, empty))]
              : _songs(context),
    );
  }

  M3Empty _problem(MusicProvider music, bool empty) {
    if (music.isOfflineMode) {
      return M3Empty.error(
        icon: Icons.wifi_off_rounded,
        title: "You're offline",
        message: 'This page loads when you are back online.',
        actionLabel: 'Try again',
        onAction: _retry,
      );
    }
    return empty || _failure is AlbumEmpty
        ? M3Empty(
            icon: Icons.music_off_rounded,
            title: 'No songs here',
            message: 'The album came back empty.',
            actionLabel: 'Try again',
            onAction: _retry,
          )
        : M3Empty.error(
            title: "Couldn't load this album",
            message: 'Check your connection and try again.',
            actionLabel: 'Try again',
            onAction: _retry,
          );
  }

  List<Widget> _songs(BuildContext context) {
    final positions = m3AlbumPositions(_tracks, _sort);
    final ordered = [for (final p in positions) _tracks[p]];
    final q = _query.trim().toLowerCase();
    final shown = [
      for (var i = 0; i < ordered.length; i++)
        if (q.isEmpty ||
            ordered[i].trackName.toLowerCase().contains(q) ||
            ordered[i].artistName.toLowerCase().contains(q))
          i,
    ];
    final artist = (_artist ?? '').trim().toLowerCase();
    final description = _page?.description;
    final year = _page?.year;
    final List<DetailShelf> shelves = _page?.shelves ?? const [];

    return [
      SliverToBoxAdapter(
        child: M3ListTools(
          title: 'Songs',
          subtitle:
              _sort == M3AlbumSort.albumOrder ? null : _sort.label,
          searching: _searching,
          controller: _search,
          hint: 'Search in album',
          onSearch: _tracks.length < 2
              ? null
              : () => setState(() => _searching = true),
          onClose: _closeSearch,
          onChanged: (v) => setState(() => _query = v),
          onSort: _tracks.length < 2 ? null : () => _sortSheet(context),
        ),
      ),
      if (shown.isEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('No songs match "$_query"',
                textAlign: TextAlign.center,
                style: M3Type.of(context).baseline.bodyLarge),
          ),
        )
      else
        M3FadeIn.sliver(
          child: M3SongRows(
            tracks: [for (final i in shown) ordered[i]],
            origin: SongSheetOrigin.album,
            // The queue is the whole album in the order shown.
            onPlay: (i) => context
                .read<MusicProvider>()
                .playTrackList(ordered,
                    initialIndex: shown[i],
                    playlistId: MusicProvider.contextNamed(_title)),
            // The number is the album's, whatever the order.
            leading: (context, track, i) => _Number(positions[shown[i]] + 1),
            // A name only where it says something: a feature, a compilation.
            subtitle: (track, _) {
              final name = track.artistName;
              final other = isUsableArtistName(name) &&
                  name.trim().toLowerCase() != artist;
              final length = track.durationText;
              return [if (other) name, if (length.isNotEmpty) length]
                  .join(' · ');
            },
          ),
        ),
      if (description != null && description.isNotEmpty && q.isEmpty)
        SliverToBoxAdapter(
            child: M3About(title: 'About the album', text: description)),
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(kM3PageSide, 16, kM3PageSide, 0),
          child: Text(
            '℗ ${year == null ? '' : '$year '}${_artist ?? _title}',
            style: M3Type.of(context).baseline.bodySmall!.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
        ),
      ),
      SliverList.builder(
        itemCount: shelves.length,
        itemBuilder: (context, i) => M3Shelf(
          key: PageStorageKey('shelf:$i:${shelves[i].title}'),
          shelf: shelves[i],
          artistName: _artist,
        ),
      ),
    ];
  }
}

class _Number extends StatelessWidget {
  const _Number(this.number);

  final int number;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ColoredBox(
      color: scheme.surfaceContainerHighest,
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            '$number',
            style: M3Type.tabular(M3Type.of(context).emphasized.titleMedium!)
                .copyWith(color: scheme.onSurfaceVariant),
          ),
        ),
      ),
    );
  }
}
