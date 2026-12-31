import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/navigation/sheet_stack.dart';
import '../../../models/bitchord_page_models.dart' show PlaylistDetailData;
import '../../../models/track.dart';
import '../../../presentation/detail/detail_page_loader.dart';
import '../../../presentation/detail/pending_play.dart';
import '../../../presentation/liked/liked_songs_query.dart';
import '../../../providers/music_provider.dart';
import '../../../utils/last_result.dart';
import '../../../widgets/bitchord_detail/release_header.dart'
    show releaseMetaLine;
import '../../../widgets/song_sheet_plan.dart';
import '../../components/m3_buttons.dart';
import '../../components/m3_empty.dart';
import '../../components/m3_snack.dart';
import '../../components/m3_track_row.dart';
import '../m3_song_cover.dart';
import '../../sheets/m3_song_sheets.dart';
import '../../tokens/m3_type.dart';
import '../m3_fade_in.dart';
import '../m3_page.dart';
import '../m3_song_rows.dart';
import 'm3_detail_art.dart';
import 'm3_detail_frame.dart';
import 'm3_detail_parts.dart';
import 'm3_selection.dart';

/// Someone else's playlist, read from the service.
class M3PlaylistPage extends StatefulWidget {
  const M3PlaylistPage({
    super.key,
    required this.playlistId,
    required this.playlistName,
    this.playlistImage,
    this.cachedTracks,
    this.curatorHint,
  });

  final String playlistId;
  final String playlistName;
  final String? playlistImage;
  final List<Track>? cachedTracks;
  final String? curatorHint;

  @override
  State<M3PlaylistPage> createState() => _M3PlaylistPageState();
}

class _M3PlaylistPageState extends State<M3PlaylistPage> {
  bool _loading = true;
  bool _failed = false;
  List<Track> _tracks = [];
  List<Track> _suggested = [];
  List<String>? _collage;
  String? _curator;
  String? _views;
  String? _image;
  String? _description;
  bool _searching = false;
  final _search = TextEditingController();
  String _query = '';
  final Set<String> _selected = {};
  late final ReconnectListener _reconnect;
  final PendingPlay _pending = PendingPlay();

  /// What the page shows lands once it has arrived, not in mid-slide.
  final _entrance = RouteEntrance();
  late final DetailPageLoader<({PlaylistDetailData? page, List<Track> loaded})>
      _loader = DetailPageLoader(
    entrance: _entrance,
    request: _request,
    apply: _apply,
    fail: _fail,
  );

  // Worked out once per list of songs (and search).
  final _four = LastResult<List<String>>();
  final _ids = LastResult<List<String>>();
  final _seconds = LastResult<int>();
  final _shown = LastResult<List<Track>>();

  String get _cover {
    final tapped = widget.playlistImage ?? '';
    if (tapped.isNotEmpty) return tapped;
    return _image ??
        _collage?.firstOrNull ??
        _tracks.firstOrNull?.albumArtUrl ??
        '';
  }

  /// Four covers when there is no picture of its own.
  List<String> get _mosaic {
    if (_image != null || (widget.playlistImage ?? '').isNotEmpty) {
      return const [];
    }
    final four = _collage ??
        _four.of(
            [_tracks],
            const [],
            () => _tracks
                .map((t) => t.albumArtUrl)
                .where((u) => u.isNotEmpty)
                .toSet()
                .take(4)
                .toList());
    return four.length >= 4 ? four : const [];
  }

  @override
  void initState() {
    super.initState();
    _reconnect = ReconnectListener(context.read<MusicProvider>(), () {
      if (mounted && _failed) _retry();
    });
    final cached = widget.cachedTracks;
    if (cached != null && cached.isNotEmpty) {
      _tracks = cached;
      _loading = false;
    } else {
      _loader.load();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _entrance.attach(context);
  }

  @override
  void dispose() {
    _loader.dispose();
    _entrance.dispose();
    _reconnect.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<({PlaylistDetailData? page, List<Track> loaded})> _request() async {
    final music = context.read<MusicProvider>();
    if (widget.playlistId.isEmpty) throw StateError('No playlist');
    final data = await music.fetchPlaylistPageData(widget.playlistId);
    if (data.tracks.isNotEmpty) {
      return (page: data, loaded: const <Track>[]);
    }
    return (
      page: null,
      loaded: await music.fetchPlaylistDetails(widget.playlistId),
    );
  }

  void _apply(({PlaylistDetailData? page, List<Track> loaded}) answer) {
    if (!mounted) return;
    final music = context.read<MusicProvider>();
    final data = answer.page;
    setState(() {
      _loading = false;
      if (data == null) {
        _tracks = answer.loaded;
        return;
      }
      _tracks = data.tracks;
      _suggested = data.suggestedTracks;
      _curator = data.curatorName.isEmpty ? null : data.curatorName;
      _views = data.viewsText;
      if (data.coverUrl.isNotEmpty) _image = data.coverUrl;
      _collage = data.collageThumbnails;
      _description = data.description;
    });
    final asked = _pending.take(music);
    if (asked != null) _play(asked);
  }

  void _fail(Object error) {
    if (!mounted) return;
    _pending.drop();
    setState(() {
      _loading = false;
      _failed = true;
    });
  }

  void _retry() {
    setState(() {
      _loading = true;
      _failed = false;
    });
    _loader.load();
  }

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
              : _tracks,
          initialIndex: 0,
          playlistId: MusicProvider.contextNamed(widget.playlistName));
    }
  }

  Future<void> _save(BuildContext context) async {
    if (_tracks.isEmpty) return;
    final made = await context.read<MusicProvider>().createPlaylistWith(
          name: widget.playlistName,
          tracks: _tracks,
          imageUrl: _cover,
        );
    if (!context.mounted) return;
    showM3Snack(context,
        message: made == null
            ? "Couldn't save the playlist"
            : 'Saved "${widget.playlistName}" to your playlists');
  }

  void _more(BuildContext context) {
    m3ShowChoices(context, title: widget.playlistName, choices: [
      M3Choice(Icons.queue_play_next_rounded, 'Play next',
          () => m3PlayNext(context, _tracks)),
      M3Choice(Icons.queue_music_rounded, 'Add to queue',
          () => m3Queue(context, _tracks)),
      M3Choice.over(
          Icons.playlist_add_rounded,
          'Add to a playlist',
          () async => await showM3AddToPlaylistSheet(context, _tracks)
              ? sheetDone
              : null),
      M3Choice(Icons.library_add_rounded, 'Save as playlist',
          () => _save(context)),
      if (m3CanDownload(_tracks))
        M3Choice(Icons.download_rounded, 'Download playlist',
            () => m3Download(context, _tracks)),
      if (_tracks.isNotEmpty)
        M3Choice(Icons.checklist_rounded, 'Select songs',
            () => setState(() => _selected.add(_tracks.first.id))),
    ]);
  }

  void _closeSearch() => setState(() {
        _searching = false;
        _query = '';
        _search.clear();
      });

  @override
  Widget build(BuildContext context) => M3CoverScope(
        url: _cover,
        child: PopScope(
          canPop: !_searching && _selected.isEmpty,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) return;
            if (_selected.isNotEmpty) {
              setState(_selected.clear);
            } else if (_searching) {
              _closeSearch();
            }
          },
          child: Builder(builder: _body),
        ),
      );

  Widget _body(BuildContext context) {
    final music = context.read<MusicProvider>();
    final ids = _ids.of([_tracks], const [], () => [for (final t in _tracks) t.id]);
    final now = m3PlayingHere(context, ids, null);
    final seconds = _seconds.of([_tracks], const [], () {
      var total = 0;
      for (final t in _tracks) {
        total += ((t.durationMs ?? 0) / 1000).round();
      }
      return total;
    });
    void play() {
      if (now.here) {
        now.playing ? music.pauseTrack() : music.resumeTrack();
      } else {
        _play(DetailPlay.inOrder);
      }
    }

    final curator = _curator ?? widget.curatorHint ?? 'YouTube Music';
    final views = _views;
    final mosaic = _mosaic;
    final picking = _selected.isNotEmpty;
    final all = _tracks.every((t) => _selected.contains(t.id));
    void done(void Function(List<Track>) act) {
      final list = [
        for (final t in _tracks)
          if (_selected.contains(t.id)) t
      ];
      setState(_selected.clear);
      act(list);
    }

    return M3DetailFrame(
      title: widget.playlistName,
      cover: mosaic.isEmpty
          ? M3CoverImage(_cover,
              large: true,
              icon: Icons.queue_music_rounded,
              under: m3Tapped(context))
          : M3Mosaic(mosaic, large: true, under: m3Tapped(context)),
      coverSharp: mosaic.isEmpty ? m3SharpImage(_cover) : null,
      byline:
          views == null || views.isEmpty ? curator : '$curator, $views',
      facts: _loading
          ? ' '
          : releaseMetaLine(
              kind: 'Playlist',
              trackCount: _tracks.length,
              totalSeconds: seconds),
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
      bar: picking
          ? M3SelectionBar(
              count: _selected.length,
              all: all,
              onClose: () => setState(_selected.clear),
              onAll: () => setState(() => all
                  ? _selected.clear()
                  : _selected.addAll(_tracks.map((t) => t.id))),
            )
          : null,
      floating: picking
          ? m3SelectionToolbar(
              onPlay: () => done((l) =>
                  context.read<MusicProvider>().playTrackList(l)),
              onQueue: () => done((l) => m3Queue(context, l)),
              onDownload: () => done((l) => m3Download(context, l)),
              onAddTo: () =>
                  done((l) => showM3AddToPlaylistSheet(context, l)),
            )
          : null,
      slivers: _loading
          ? const [M3WaitSliver()]
          : _tracks.isEmpty
              ? [M3EmptySliver(_problem(music))]
              : _songs(context),
    );
  }

  M3Empty _problem(MusicProvider music) {
    if (music.isOfflineMode) {
      return M3Empty.error(
        icon: Icons.wifi_off_rounded,
        title: "You're offline",
        message: 'This page loads when you are back online.',
        actionLabel: 'Try again',
        onAction: _retry,
      );
    }
    return _failed
        ? M3Empty.error(
            title: "Couldn't load this playlist",
            message: 'Check your connection and try again.',
            actionLabel: 'Try again',
            onAction: _retry,
          )
        : M3Empty(
            icon: Icons.queue_music_rounded,
            title: 'No songs found in this playlist',
            actionLabel: 'Try again',
            onAction: _retry,
          );
  }

  List<Widget> _songs(BuildContext context) {
    final q = normalizeForSearch(_query);
    final shown = q.isEmpty
        ? _tracks
        : _shown.of(
            [_tracks],
            [q],
            () => [
                  for (final t in _tracks)
                    if (normalizeForSearch('${t.trackName} ${t.artistName}')
                        .contains(q))
                      t,
                ]);
    final description = _description;
    return [
      if (description != null && description.isNotEmpty && q.isEmpty)
        SliverToBoxAdapter(
            child: M3About(title: 'About', text: description)),
      SliverToBoxAdapter(
        child: M3ListTools(
          title: 'Songs',
          searching: _searching,
          controller: _search,
          hint: 'Search in playlist',
          onSearch: _tracks.length < 2
              ? null
              : () => setState(() => _searching = true),
          onClose: _closeSearch,
          onChanged: (v) => setState(() => _query = v),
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
            tracks: shown,
            origin: SongSheetOrigin.remotePlaylist,
            // The whole playlist is the queue, whatever is searched for.
            onPlay: (i) => context.read<MusicProvider>().playTrackList(
                _tracks,
                initialIndex: _tracks.indexOf(shown[i]),
                playlistId: MusicProvider.contextNamed(widget.playlistName)),
            selected: _selected.isEmpty ? null : _selected,
            // Only while picking: a hold otherwise opens the song's sheet.
            onSelect: _selected.isEmpty
                ? null
                : (t) => setState(() => _selected.contains(t.id)
                    ? _selected.remove(t.id)
                    : _selected.add(t.id)),
          ),
        ),
      if (_suggested.isNotEmpty) ...[
        const SliverToBoxAdapter(child: M3SectionHeading('Suggested')),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: kM3PageSide),
          sliver: M3RowGroup.sliver(
            itemCount: _suggested.length,
            itemBuilder: (context, i) => _suggestedRow(context, _suggested[i]),
          ),
        ),
      ],
    ];
  }

  Widget _suggestedRow(BuildContext context, Track song) => M3TrackRow(
        title: song.trackName,
        subtitle: song.artistName,
        cover: m3SongCover(song),
        explicit: song.isExplicit,
        onTap: () => context.read<MusicProvider>().playTrackList([song]),
        onLongPress: () => showM3SongSheet(context, track: song),
        trailing: M3IconButton(
          icon: Icons.add_rounded,
          semanticLabel: 'Add ${song.trackName} to a playlist',
          onPressed: () => showM3AddToPlaylistSheet(context, [song]),
        ),
      );
}
