import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../widgets/jelly_icon_button.dart';
import '../widgets/jelly_press.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lgw;
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../design/tokens/motion.dart';
import '../theme/app_font.dart';
import '../models/track.dart';
import '../presentation/detail/album_page.dart';
import '../presentation/detail/detail_canvas.dart';
import '../presentation/detail/detail_hero_photo.dart';
import '../widgets/picture_flight.dart';
import '../presentation/detail/detail_load_error.dart';
import '../presentation/detail/detail_motion.dart';
import '../presentation/detail/detail_page_loader.dart';
import '../presentation/detail/detail_palette.dart';
import '../presentation/detail/pending_play.dart';
import '../providers/music_provider.dart';
import '../models/bitchord_page_models.dart';
import '../utils/artwork_palette_resolver.dart';
import '../widgets/covered_gate.dart';
import '../widgets/animated_equalizer_icon.dart';
import '../widgets/bitchord_detail/bitchord_detail.dart';
import '../widgets/themed_options_sheet.dart';
import '../widgets/song_sheet_plan.dart';
import '../widgets/themed_artist_detail_screen.dart';
import '../widgets/artist_picker_sheet.dart';
import '../core/navigation/root_navigator.dart';
import '../services/innertube/track_artist_credit.dart';
import '../widgets/baked_shadow.dart';

/// Sleeve aspect ratio matching BitChord's SLEEVE_RATIO in DetailScreen.kt

/// BitChord 1:1 Parity Album Detail Screen (Screenshots 1 & 2)
class AlbumDetailScreen extends StatefulWidget {
  final String albumId;
  final String albumName;
  final String? artistName;
  final String? albumImage;
  final List<Track>? cachedTracks;
  final bool searchByName;

  const AlbumDetailScreen({
    super.key,
    required this.albumId,
    required this.albumName,
    this.artistName,
    this.albumImage,
    this.cachedTracks,
    this.searchByName = false,
  });

  @override
  State<AlbumDetailScreen> createState() => _AlbumDetailScreenState();
}

class _AlbumDetailScreenState extends State<AlbumDetailScreen> with TickerProviderStateMixin {
  bool _isLoading = true;
  List<Track> _tracks = [];

  /// Why there is no list: null while there is one, or one is on its way.
  Object? _failure;
  String? _resolvedArtist;
  String? _resolvedArtistId;
  String? _resolvedYear;
  String? _resolvedImageUrl;
  String? _resolvedDescription;

  /// The page's own title and release kind ("Album", "EP", "Single"): the
  /// name a search result passed can be shortened or decorated.
  String? _resolvedTitle;
  String? _resolvedKind;

  /// More by the artist / You might also like / Other versions.
  List<DetailShelf> _shelves = const [];

  /// How the list is ordered. Playing, the queue and Play all follow it.
  AlbumSort _sort = AlbumSort.albumOrder;

  // In-album search
  bool _isSearching = false;
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  // Scroll tracking for MergeBand & Canvas
  final ScrollController _scrollController = ScrollController();

  /// The height of the header, for telling when it is scrolled off.
  double _headerHeight = 0;

  /// Where the page rests with the top of the list under the bar.
  double _listTop = 0;

  /// The new order's arrival after a sort.
  late final AnimationController _resort =
      AnimationController(vsync: this, duration: Motion.normal, value: 1);
  late final Animation<double> _resortIn = _resort.drive(CurveTween(curve: Motion.enter));

  final RouteEntrance _entrance = RouteEntrance();
  late final DetailPalette _palette = DetailPalette(_entrance);

  /// The colours as painted, easing towards those of [_palette].
  late final DetailPaletteFade _colours;
  late final DetailPageLoader<AlbumPage> _loader = DetailPageLoader<AlbumPage>(
    entrance: _entrance,
    request: _request,
    apply: _apply,
    fail: _fail,
  );
  final DetailCanvas _canvas = DetailCanvas();
  late final ReconnectListener _reconnect;

  /// Play or Shuffle pressed while the songs were on their way.
  final PendingPlay _pending = PendingPlay();

  /// The skeleton's hand-over to the rows, once for the page.
  late final AnimationController _reveal =
      AnimationController(vsync: this, duration: Motion.entrance, value: 1);
  bool _revealed = false;

  /// One skeleton, carried from the wait into the hand-over.
  final GlobalKey _skeletonKey = GlobalKey();

  /// The list as ordered and filtered, worked out when one of the three
  /// changes rather than on every build.
  ({List<Track> tracks, AlbumSort sort, String query})? _listedFor;
  List<Track> _queue = const [];
  List<_Row> _rows = const [];
  int _seconds = 0;

  @override
  void initState() {
    super.initState();
    _resolvedArtist = widget.artistName;
    _resolvedImageUrl = widget.albumImage;

    final cached = widget.cachedTracks;
    _palette.show(widget.albumImage ?? (cached != null && cached.isNotEmpty ? cached.first.albumArtUrl : null));
    _colours = DetailPaletteFade(_palette, this);
    _palette.addListener(_onPalette);
    _scrollController.addListener(_onScroll);
    _reconnect = ReconnectListener(context.read<MusicProvider>(), _onReconnect);

    if (cached != null && cached.isNotEmpty) {
      // Songs handed over are on the page from its first frame.
      _tracks = cached;
      _isLoading = false;
      _adoptTrackMetadata();
      _startCanvas();
    } else {
      _loader.load();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _entrance.attach(context);
    _colours.still = MediaQuery.disableAnimationsOf(context);
    _canvas.playerCovers = CoveredScope.of(context);
    _canvas.watchPage(context);
  }

  @override
  void dispose() {
    _loader.dispose();
    _reconnect.dispose();
    _colours.dispose();
    _palette.dispose();
    _canvas.dispose();
    _entrance.dispose();
    _reveal.dispose();
    _resort.dispose();
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _onPalette() {
    if (mounted) setState(() {});
  }

  void _onScroll() {
    if (_headerHeight <= 0 || !_scrollController.hasClients) return;
    // Off once only the strip under the bar is left of it.
    _canvas.scrolledAway = _scrollController.offset > _headerHeight - MediaQuery.paddingOf(context).top - 56;
  }

  /// The moving cover, once the page has arrived. Asking twice starts it once.
  void _startCanvas() {
    _entrance.done.then((_) => _canvas.start(widget.albumName, _resolvedArtist ?? widget.artistName ?? ''));
  }

  Future<AlbumPage> _request() => loadAlbumPage(
        context.read<MusicProvider>(),
        albumId: widget.albumId,
        albumName: widget.albumName,
        artistName: widget.artistName,
      );

  void _apply(AlbumPage page) {
    if (!mounted) return;
    // Only over a skeleton that was seen: an answer that beat the page in needs
    // no entrance of its own.
    final handOver = !_revealed && _entrance.arrived && !MediaQuery.disableAnimationsOf(context);
    _revealed = true;
    if (handOver) _reveal.value = 0;
    setState(() {
      _tracks = page.tracks;
      if (page.artist != null) _resolvedArtist = page.artist;
      if (page.artistId != null) _resolvedArtistId = page.artistId;
      if (page.year != null) _resolvedYear = page.year;
      if (page.coverUrl != null) _resolvedImageUrl = page.coverUrl;
      if (page.description?.isNotEmpty ?? false) _resolvedDescription = page.description;
      _resolvedTitle = page.title ?? _resolvedTitle;
      _resolvedKind = page.kind ?? _resolvedKind;
      _shelves = page.shelves;
      _isLoading = false;
      _failure = null;
      _adoptTrackMetadata();
    });
    if (handOver) {
      // The clock starts once the rows have been laid out: building them can be
      // a slow frame, and that must not eat their arrival.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _reveal.forward();
      });
    }
    _startCanvas();
    final asked = _pending.take(context.read<MusicProvider>());
    if (asked != null) _play(asked);
  }

  void _fail(Object error) {
    if (!mounted) return;
    _pending.drop();
    setState(() {
      _failure = error;
      _isLoading = false;
    });
  }

  void _retry() {
    setState(() {
      _failure = null;
      _isLoading = true;
    });
    _loader.load();
  }

  void _onReconnect() {
    if (mounted && _failure != null) _retry();
  }

  /// What the songs say about the release, where the page did not.
  void _adoptTrackMetadata() {
    if (_tracks.isEmpty) return;
    final firstTrack = _tracks.first;
    if (_resolvedArtist == null || _resolvedArtist!.isEmpty) {
      // A page whose header names no artist must not be shown as though it did.
      // "Unknown Artist" is what a row falls back to when it says nothing, not a
      // name - adopting it here would print that literal in the header and offer
      // it as a tap target. The constructor argument is the last honest source:
      // it came from a search result that knew the artist.
      final fromTrack = firstTrack.artistName;
      final passed = (widget.artistName ?? '').trim();
      if (isUsableArtistName(fromTrack)) {
        _resolvedArtist = fromTrack;
      } else if (isUsableArtistName(passed)) {
        _resolvedArtist = passed;
      }
    }
    if (_resolvedImageUrl == null || _resolvedImageUrl!.isEmpty) {
      _resolvedImageUrl = firstTrack.albumArtUrl;
    }
    _palette.show(_resolvedImageUrl);
    if (firstTrack.albumName.isNotEmpty && _resolvedYear == null) {
      final match = RegExp(r'\b(19\d\d|20\d\d)\b').firstMatch(firstTrack.albumName);
      if (match != null) _resolvedYear = match.group(0);
    }
  }

  static String _normalize(String input) {
    return input
        .toLowerCase()
        .replaceAll(RegExp(r"['’]"), '')
        .replaceAll('ã', 'a')
        .replaceAll('á', 'a')
        .replaceAll('à', 'a')
        .replaceAll('é', 'e')
        .replaceAll('ê', 'e')
        .replaceAll('í', 'i')
        .replaceAll('ó', 'o')
        .replaceAll('õ', 'o')
        .replaceAll('ô', 'o')
        .replaceAll('ú', 'u')
        .replaceAll('ç', 'c');
  }

  /// The album in the chosen order: what Play, the queue and the rows follow.
  List<Track> _sortedTracks() {
    _list();
    return _queue;
  }

  void _list() {
    final wanted = (tracks: _tracks, sort: _sort, query: _searchQuery.trim());
    if (wanted == _listedFor) return;
    if (!identical(_listedFor?.tracks, _tracks)) {
      _seconds = 0;
      for (final t in _tracks) {
        final ms = t.durationMs;
        if (ms != null && ms > 0) _seconds += (ms / 1000).round();
      }
    }
    _listedFor = wanted;
    // By position, not by song: a track listed twice keeps both its numbers.
    final positions = sortAlbumPositions(_tracks, _sort);
    _queue = _sort == AlbumSort.albumOrder ? _tracks : [for (final p in positions) _tracks[p]];
    final q = _normalize(wanted.query);
    _rows = [
      for (var i = 0; i < positions.length; i++)
        if (q.isEmpty ||
            _normalize(_queue[i].trackName).contains(q) ||
            _normalize(_queue[i].artistName).contains(q))
          (track: _queue[i], number: positions[i] + 1, queueIndex: i),
    ];
  }

  ReleaseDownloadState _downloadState(MusicProvider mp) {
    final ids = [for (final t in _tracks) if (t.source != 'local') t.id];
    if (ids.isEmpty) return ReleaseDownloadState.none;
    final active = {
      for (final t in mp.currentlyDownloadingTracks) t.id,
      for (final t in mp.downloadQueue) t.id,
    };
    if (ids.any(active.contains)) return ReleaseDownloadState.downloading;
    final done = ids.where(mp.isTrackDownloadedSync).length;
    if (done == ids.length) return ReleaseDownloadState.done;
    return done > 0 ? ReleaseDownloadState.partial : ReleaseDownloadState.none;
  }

  void _onDownloadTap(ReleaseDownloadState state) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    switch (state) {
      case ReleaseDownloadState.downloading:
        messenger?.showSnackBar(const SnackBar(content: Text('Downloading this album…')));
        return;
      case ReleaseDownloadState.done:
        messenger?.showSnackBar(const SnackBar(content: Text('Every song is downloaded')));
        return;
      case ReleaseDownloadState.none:
      case ReleaseDownloadState.partial:
        final mp = context.read<MusicProvider>();
        final missing = _tracks
            .where((t) => t.source != 'local' && !mp.isTrackDownloadedSync(t.id))
            .toList();
        if (missing.isEmpty) return;
        mp.downloadTracks(missing);
        messenger?.showSnackBar(SnackBar(
          content: Text('Downloading ${missing.length} ${missing.length == 1 ? 'song' : 'songs'}'),
        ));
    }
  }

  void _openArtist(MusicProvider musicProvider) {
    final artist = _resolvedArtist;
    if (artist == null || artist.isEmpty) return;
    if (ArtistPickerSheet.hasMultipleArtists(artist)) {
      ArtistPickerSheet.showIfNeeded(context, musicProvider, artist);
      return;
    }
    final nav = mainNavigatorKey.currentState ?? Navigator.of(context);
    nav.push(
      MaterialPageRoute(
        builder: (_) => ThemedArtistDetailScreen(
          artistId: _resolvedArtistId ?? 'artist_${widget.albumName}',
          artistName: artist,
          artistImage: _resolvedImageUrl,
        ),
      ),
    );
  }

  String _formatTotalDuration() {
    final totalSec = _seconds;
    final songs = '${_tracks.length} ${_tracks.length == 1 ? 'song' : 'songs'}';
    if (totalSec <= 0) return songs;
    final mins = (totalSec / 60).round();
    if (mins < 60) {
      return '$songs, $mins min';
    } else {
      final hrs = mins ~/ 60;
      final remMins = mins % 60;
      return '$songs, $hrs hr $remMins min';
    }
  }

  // ── Search and sort ────────────────────────────────────────────────────────

  void _openSearch() {
    setState(() => _isSearching = true);
    // After the frame that adds the field: only then can the page rest there.
    WidgetsBinding.instance.addPostFrameCallback((_) => _bringFieldIntoView());
  }

  void _closeSearch() {
    setState(() {
      _isSearching = false;
      _searchQuery = '';
      _searchController.clear();
    });
  }

  /// The field under the bar, with the matches below it and above the keyboard.
  void _bringFieldIntoView() {
    if (!mounted || !_isSearching || !_scrollController.hasClients) return;
    final position = _scrollController.position;
    final to = math.min(_listTop, position.maxScrollExtent);
    if (MediaQuery.disableAnimationsOf(context)) {
      position.jumpTo(to);
      return;
    }
    // From below, only a last short stretch is travelled: gliding over every
    // row would build each of them on the way. It also keeps the field on the
    // screen when it takes focus, which would otherwise move the page itself.
    if (position.pixels > to) position.jumpTo(math.max(0, to - 48));
    position.animateTo(to, duration: Motion.emphasized, curve: Motion.standard);
  }

  /// A new order is read from its start, and fades in rather than cutting.
  void _setSort(AlbumSort sort) {
    if (sort == _sort) return;
    setState(() => _sort = sort);
    if (_scrollController.hasClients && _scrollController.offset > _listTop) {
      _scrollController.jumpTo(_listTop);
    }
    if (!MediaQuery.disableAnimationsOf(context)) _resort.forward(from: 0);
  }

  // ── Actions ────────────────────────────────────────────────────────────────

  void _toast(String message) =>
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(message)));

  void _playNextAll() {
    if (_tracks.isEmpty) return;
    final mp = context.read<MusicProvider>();
    // playNext inserts at the front, so go backwards to keep album order.
    for (final t in _sortedTracks().reversed) {
      mp.playNext(t);
    }
    _toast('Playing next: ${_tracks.length} ${_tracks.length == 1 ? 'song' : 'songs'}');
  }

  void _queueAll() {
    if (_tracks.isEmpty) return;
    context.read<MusicProvider>().addListToQueue(_sortedTracks());
    _toast('Added ${_tracks.length} ${_tracks.length == 1 ? 'song' : 'songs'} to the queue');
  }

  Future<void> _saveAsPlaylist(String title) async {
    if (_tracks.isEmpty) return;
    final mp = context.read<MusicProvider>();
    final pl = await mp.createPlaylistWith(
      name: title,
      tracks: _tracks,
      imageUrl: _resolvedImageUrl,
    );
    if (!mounted) return;
    _toast(pl == null ? "Couldn't save the playlist" : 'Saved "$title" to your playlists');
  }

  void _shareAlbum(String title) {
    final artist = _resolvedArtist;
    final id = widget.albumId;
    final link = (id.startsWith('MPREb_') || id.startsWith('OLAK'))
        ? '\nhttps://music.youtube.com/browse/$id'
        : '';
    final who = (artist == null || artist.isEmpty) ? '' : ' by $artist';
    SharePlus.instance.share(ShareParams(text: '$title$who$link'));
  }

  /// Play and Shuffle: at once when the songs are here, else when they land.
  void _play(DetailPlay play) {
    final provider = context.read<MusicProvider>();
    if (_isLoading) {
      setState(() => _pending.remember(play, provider));
    } else if (_tracks.isEmpty) {
      _toast('Nothing to play yet');
    } else if (play == DetailPlay.shuffled) {
      _playFrom(List<Track>.from(_tracks)..shuffle(), 0);
    } else {
      _playFrom(_sortedTracks(), 0);
    }
  }

  void _playFrom(List<Track> order, int index) {
    if (order.isEmpty) return;
    context.read<MusicProvider>().playTrackList(order, initialIndex: index.clamp(0, order.length - 1));
  }

  List<Widget> _moreItems(String title, ReleaseDownloadState dl) => [
        lgw.GlassMenuItem(
          title: 'Play next',
          icon: const Icon(Icons.queue_play_next_rounded),
          onTap: _playNextAll,
        ),
        lgw.GlassMenuItem(
          title: 'Add to queue',
          icon: const Icon(Icons.playlist_add_rounded),
          onTap: _queueAll,
        ),
        lgw.GlassMenuItem(
          title: 'Save as playlist',
          icon: const Icon(Icons.library_add_rounded),
          onTap: () => _saveAsPlaylist(title),
        ),
        lgw.GlassMenuItem(
          title: dl == ReleaseDownloadState.done ? 'Downloaded' : 'Download album',
          icon: Icon(dl == ReleaseDownloadState.done ? Icons.download_done_rounded : Icons.download_rounded),
          onTap: () => _onDownloadTap(dl),
        ),
        const lgw.GlassMenuDivider(),
        lgw.GlassMenuItem(
          title: 'Share',
          icon: const Icon(Icons.ios_share_rounded),
          onTap: () => _shareAlbum(title),
        ),
        if (_resolvedArtist != null && _resolvedArtist!.isNotEmpty)
          lgw.GlassMenuItem(
            title: 'Go to artist',
            icon: const Icon(Icons.person_rounded),
            onTap: () => _openArtist(context.read<MusicProvider>()),
          ),
      ];

  List<Widget> _sortItems() => [
        for (final s in AlbumSort.values)
          lgw.GlassMenuItem(
            title: s.label,
            icon: Icon(s.icon),
            isSelected: s == _sort,
            trailing: s == _sort ? const Icon(Icons.check_rounded, size: 18) : null,
            onTap: () => _setSort(s),
          ),
      ];

  // ── Build ──────────────────────────────────────────────────────────────────

  Widget _skeleton() =>
      BitchordTracklistSkeleton(key: _skeletonKey, itemCount: 8, hasLeadingThumb: false);

  Widget _cover(Size box) {
    final cached = widget.cachedTracks;
    final tapped = widget.albumImage ?? (cached != null && cached.isNotEmpty ? cached.first.albumArtUrl : null);
    return DetailHeroPhoto(
      box: box,
      tapped: tapped,
      url: _resolvedImageUrl ?? tapped,
      alignment: Alignment.topCenter,
    );
  }

  /// Title, artist, one meta line and the action row, over the fade.
  Widget _titleBlock({
    required String title,
    required String metadataLine,
    required ArtworkPalette pal,
    required MusicProvider musicProvider,
  }) {
    final accent = pal.accent;
    final hasArtist = _resolvedArtist?.isNotEmpty ?? false;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28),
            child: Semantics(
              header: true,
              child: BakedShadowText(
                title,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppFont.style(
                  color: Colors.white,
                  fontSize: 30,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.7,
                  height: 1.1,
                  shadows: const [Shadow(color: Color(0x66000000), blurRadius: 14)],
                ),
              ),
            ),
          ),
          // A full-sized target that gives under the finger, round the words.
          Semantics(
            button: hasArtist,
            child: JellyPress(
              onTap: hasArtist ? () => _openArtist(musicProvider) : null,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                child: Center(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 28),
                    // Text only, so it can ease with the colours without the
                    // page being rebuilt.
                    child: ListenableBuilder(
                      listenable: _colours,
                      builder: (context, _) => DetailLateLine(
                        text: _resolvedArtist,
                        style: AppFont.style(
                          color: Color.lerp(_colours.value.accent, Colors.white, 0.35),
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.2,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28),
            child: DetailLateLine(
              text: _isLoading ? null : metadataLine,
              textKey: const ValueKey('album_meta'),
              style: AppFont.style(
                color: Colors.white.withValues(alpha: 0.66),
                fontSize: 14,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(height: 10),
          DetailActionRow(
            accent: accent,
            playLabel: _pending.asked == DetailPlay.inOrder ? 'Starting…' : 'Play',
            onPlay: () => _play(DetailPlay.inOrder),
            leading: DetailGlassCircle(
              icon: Icons.shuffle_rounded,
              label: 'Shuffle',
              size: DetailGlass.actionSize,
              accent: accent,
              onTap: () => _play(DetailPlay.shuffled),
              child: _pending.asked == DetailPlay.shuffled
                  ? SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.2, color: accent),
                    )
                  : null,
            ),
            trailing: Selector<MusicProvider, ReleaseDownloadState>(
              selector: (_, mp) => _downloadState(mp),
              builder: (context, state, _) {
                final busy = state == ReleaseDownloadState.downloading;
                final done = state == ReleaseDownloadState.done;
                return DetailGlassCircle(
                  label: busy ? 'Downloading' : (done ? 'Downloaded' : 'Download'),
                  size: DetailGlass.actionSize,
                  accent: accent,
                  icon: done ? Icons.download_done_rounded : Icons.download_rounded,
                  iconColor: done ? accent : Colors.white,
                  onTap: () => _onDownloadTap(state),
                  child: busy
                      ? SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2.2, color: accent),
                        )
                      : null,
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  void _openRowSheet(Track track) =>
      ThemedOptionsSheet.show(context, origin: SongSheetOrigin.album, track: track);

  /// The artist under a song only where it says something: a feature, a
  /// compilation. The album's own artist on every row says nothing.
  bool _namesAnother(String artist) =>
      isUsableArtistName(artist) &&
      _normalize(artist.trim()) != _normalize((_resolvedArtist ?? '').trim());

  Widget _trackRow({required _Row row, required ArtworkPalette pal}) {
    final accent = pal.accent;
    final track = row.track;
    final number = row.number;
    final order = _queue;
    return RepaintBoundary(
      child: Selector<MusicProvider, ({bool isCurrent, bool isPlaying})>(
        // Play and pause concern the current row only; the others do not move.
        selector: (_, mp) {
          final current = track.isSameTrackAs(mp.currentTrack);
          return (isCurrent: current, isPlaying: current && mp.isPlaying);
        },
        builder: (context, st, _) {
          final current = st.isCurrent;
          final duration = track.durationText;
          return BitchordSwipeableTrackRow(
            track: track,
            palette: pal,
            child: Material(
              color: current ? accent.withValues(alpha: 0.12) : Colors.transparent,
              child: Semantics(
                button: true,
                child: InkWell(
                // The queue is the album in the order SHOWN, from this row.
                onTap: () => _playFrom(order, row.queueIndex),
                // The same sheet as the dots.
                onLongPress: () => _openRowSheet(track),
                splashColor: Colors.white.withValues(alpha: 0.08),
                highlightColor: Colors.white.withValues(alpha: 0.04),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 11, 8, 11),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 30,
                        child: current && st.isPlaying
                            ? AnimatedEqualizerIcon(isPlaying: true, color: accent, size: 18)
                            : current
                                ? Icon(Icons.play_arrow_rounded, color: accent, size: 20)
                                : Text(
                                    '$number',
                                    maxLines: 1,
                                    softWrap: false,
                                    style: AppFont.style(
                                      color: Colors.white.withValues(alpha: 0.45),
                                      fontSize: 16,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    track.trackName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppFont.style(
                                      color: current ? accent : Colors.white,
                                      fontSize: 16,
                                      fontWeight: current ? FontWeight.w700 : FontWeight.w600,
                                    ),
                                  ),
                                ),
                                if (track.isExplicit) ...[
                                  const SizedBox(width: 6),
                                  const BitchordExplicitBadge(),
                                ],
                              ],
                            ),
                            if (_namesAnother(track.artistName)) ...[
                              const SizedBox(height: 3),
                              Text(
                                track.artistName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppFont.style(
                                  color: Colors.white.withValues(alpha: 0.55),
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w400,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (duration.isNotEmpty) ...[
                        const SizedBox(width: 10),
                        Text(
                          duration,
                          key: ValueKey('duration_${track.id}'),
                          style: AppFont.style(
                            color: Colors.white.withValues(alpha: 0.5),
                            fontSize: 13.5,
                            fontWeight: FontWeight.w500,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                      JellyIconButton(
                        tooltip: 'More',
                        icon: Icon(Icons.more_vert_rounded, color: Colors.white.withValues(alpha: 0.5), size: 20),
                        onPressed: () => _openRowSheet(track),
                      ),
                    ],
                  ),
                ),
              ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _errorView(MusicProvider musicProvider, Color accent) {
    final offline = musicProvider.isOfflineMode;
    final empty = _failure is AlbumEmpty;
    return DetailLoadError(
      icon: offline
          ? Icons.wifi_off_rounded
          : (empty ? Icons.music_off_rounded : Icons.error_outline_rounded),
      title: offline ? "You're offline." : (empty ? 'No songs here' : "Couldn't load this album"),
      message: offline
          ? 'This page loads when you are back online.'
          : (empty ? 'The album came back empty.' : 'Check your connection and try again.'),
      accent: accent,
      onRetry: _retry,
    );
  }

  @override
  Widget build(BuildContext context) {
    final musicProvider = Provider.of<MusicProvider>(context, listen: false);
    final pal = _palette.value;

    final media = MediaQuery.of(context);
    // FULL BLEED: the cover is the page's header, edge to edge, and dissolves
    // into the page colour (see ImmersiveHeader). Tall enough that the title
    // block always sits over the fade and never over the picture's subject.
    final heroH = (media.size.width / 0.92).clamp(media.padding.top + 56 + 262, 560.0);
    _headerHeight = heroH;
    _listTop = math.max(0, heroH - media.padding.top - 60);
    _list();
    final rows = _rows;
    final title = _resolvedTitle ?? widget.albumName;
    // Out of the way while a query is typed: the matches sit under the field.
    final hasAbout = (_resolvedDescription?.isNotEmpty ?? false) && _searchQuery.trim().isEmpty;
    // Where each block stands among those arriving after the skeleton.
    final firstRow = hasAbout ? 1 : 0;

    final metadataLine = releaseMetaLine(
      kind: _resolvedKind ?? 'Album',
      year: _resolvedYear,
      trackCount: _tracks.length,
      totalSeconds: _seconds,
    );

    final dl = _downloadState(musicProvider);
    final flight = PictureFlightScope.maybeOf(context);

    return PopScope<Object?>(
      canPop: !_isSearching,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _isSearching) _closeSearch();
      },
      child: Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          // A tile's picture flying here: the list behind dims to the page's
          // ground, the ground takes the colour, then the rest follows.
          if (flight != null)
            Positioned.fill(
                child: FlightGround(
                    () => flight.ground(_colours.value.background))),

          Positioned.fill(
            child: PictureStage(
              index: kStageGround,
              child: RepaintBoundary(
                child: ArtworkWash.following(
                  palette: _colours,
                  tint: () => _colours.tint,
                  washFraction: (heroH / media.size.height).clamp(0.30, 0.80),
                  seamOverhang: 160,
                  meshInset: 120,
                ),
              ),
            ),
          ),

          if (flight != null) Positioned.fill(child: FlyingPicture(flight)),

          CustomScrollView(
            controller: _scrollController,
            physics: const BouncingScrollPhysics(),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            slivers: [
              SliverToBoxAdapter(
                child: ImmersiveHeader(
                  height: heroH,
                  washColor: pal.wash,
                  palette: _colours,
                  scrollController: _scrollController,
                  photo: PictureTarget(
                    alignment: Alignment.topCenter,
                    child: _cover(Size(media.size.width, heroH)),
                  ),
                  overlay: DetailCanvasLayer(canvas: _canvas),
                  child: PictureStage(
                    index: kStageTitle,
                    child: _titleBlock(
                      title: title,
                      metadataLine: metadataLine,
                      pal: pal,
                      musicProvider: musicProvider,
                    ),
                  ),
                ),
              ),

              ...PictureStage.slivers(context, [

              if (_isSearching)
                SliverToBoxAdapter(
                  key: const ValueKey('search'),
                  child: DetailSearchField(
                    controller: _searchController,
                    onChanged: (val) => setState(() => _searchQuery = val),
                    onClose: _closeSearch,
                    accentColor: pal.accent,
                    // Focusing must not leave the field under the bar.
                    scrollPadding: EdgeInsets.fromLTRB(20, media.padding.top + 68, 20, 20),
                  ),
                ),

              if (_isLoading)
                SliverToBoxAdapter(child: _skeleton())
              else if (_failure != null && _tracks.isEmpty)
                SliverToBoxAdapter(child: _errorView(musicProvider, pal.accent))
              else ...[
                DetailSkeletonExit(reveal: _reveal, child: _skeleton()),
                if (hasAbout)
                  SliverToBoxAdapter(
                    child: DetailReveal(
                      animation: _reveal,
                      index: 0,
                      child: AboutSection(
                        title: 'About the album',
                        text: _resolvedDescription!,
                        accentColor: pal.accent,
                      ),
                    ),
                  ),

                if (_isSearching && rows.isEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 28),
                      child: Center(
                        child: Text(
                          'No songs match "$_searchQuery"',
                          style: AppFont.style(color: Colors.white.withValues(alpha: 0.6), fontSize: 15),
                        ),
                      ),
                    ),
                  ),

                SliverFadeTransition(
                  opacity: _resortIn,
                  sliver: SliverPadding(
                    padding: const EdgeInsets.only(top: 8, bottom: 8),
                    sliver: SliverList(
                      delegate: SliverChildBuilderDelegate(
                        (context, index) => DetailReveal(
                          key: ValueKey('row:${rows[index].number}'),
                          animation: _reveal,
                          index: firstRow + index,
                          child: _trackRow(row: rows[index], pal: pal),
                        ),
                        childCount: rows.length,
                        addRepaintBoundaries: true,
                        addAutomaticKeepAlives: false,
                      ),
                    ),
                  ),
                ),

                // Runtime summary and the (p) line
                SliverToBoxAdapter(
                  child: DetailReveal(
                    animation: _reveal,
                    index: firstRow + rows.length,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 12.0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _formatTotalDuration(),
                            style: AppFont.style(
                              color: Colors.white.withValues(alpha: 0.5),
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            // The year only when the page said it.
                            _resolvedYear != null
                                ? '℗ $_resolvedYear ${_resolvedArtist ?? title}'
                                : '℗ ${_resolvedArtist ?? title}',
                            style: AppFont.style(
                              color: Colors.white.withValues(alpha: 0.35),
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

                // More by the artist / You might also like / Other versions.
                // Lazy, and each keyed so it keeps its place sideways.
                SliverList.builder(
                  itemCount: _shelves.length,
                  itemBuilder: (context, i) => DetailReveal(
                    key: PageStorageKey('shelf:$i:${_shelves[i].title}'),
                    animation: _reveal,
                    index: firstRow + rows.length + 1 + i,
                    child: ShelfCarousel(shelf: _shelves[i], artistNameHint: _resolvedArtist),
                  ),
                ),
              ],

              // Room for the mini player and nav bar; while searching, enough
              // that the field stays under the bar however few songs match.
              SliverLayoutBuilder(
                builder: (context, constraints) {
                  final clearance = math.max(120.0, media.padding.bottom + 24);
                  final hold = _isSearching
                      ? _listTop + constraints.viewportMainAxisExtent - constraints.precedingScrollExtent
                      : 0.0;
                  return SliverToBoxAdapter(child: SizedBox(height: math.max(clearance, hold)));
                },
              ),
              ]),
            ],
          ),

          // The glass chrome floats ABOVE the scroll view.
          DetailTopBar(
            controller: _scrollController,
            title: title,
            background: pal.background,
            accent: pal.accent,
            titleAppearsAt: heroH - media.padding.top - 120,
            slots: [
              DetailGlassSlot(
                icon: _isSearching ? Icons.search_off_rounded : Icons.search_rounded,
                label: _isSearching ? 'Close search' : 'Search in album',
                onTap: _isSearching ? _closeSearch : _openSearch,
              ),
              DetailGlassSlot(
                icon: Icons.sort_rounded,
                label: 'Sort',
                menuItems: _sortItems(),
                menuWidth: 220,
              ),
              DetailGlassSlot(
                icon: Icons.more_horiz_rounded,
                label: 'More',
                menuItems: _moreItems(title, dl),
                menuWidth: 232,
              ),
            ],
          ),
        ],
      ),
    ),
    );
  }
}

/// How an album's songs are ordered.
enum AlbumSort {
  albumOrder('Album order', Icons.format_list_numbered_rounded),
  title('Title', Icons.sort_by_alpha_rounded),
  duration('Longest first', Icons.timer_outlined);

  const AlbumSort(this.label, this.icon);

  final String label;
  final IconData icon;
}

/// One line of the list: the song, its number on the album, and its place in
/// the queue as ordered.
typedef _Row = ({Track track, int number, int queueIndex});

/// The positions of [tracks] in [sort] order. Stable: ties keep album order.
List<int> sortAlbumPositions(List<Track> tracks, AlbumSort sort) {
  final positions = [for (var i = 0; i < tracks.length; i++) i];
  int tie(int c, int a, int b) => c != 0 ? c : a.compareTo(b);
  switch (sort) {
    case AlbumSort.albumOrder:
      break;
    case AlbumSort.title:
      positions.sort((a, b) =>
          tie(tracks[a].trackName.toLowerCase().compareTo(tracks[b].trackName.toLowerCase()), a, b));
    case AlbumSort.duration:
      positions.sort((a, b) => tie((tracks[b].durationMs ?? 0).compareTo(tracks[a].durationMs ?? 0), a, b));
  }
  return positions;
}

/// [tracks] in [sort] order. Never mutates its input.
List<Track> sortAlbumTracks(List<Track> tracks, AlbumSort sort) => sort == AlbumSort.albumOrder
    ? tracks
    : [for (final p in sortAlbumPositions(tracks, sort)) tracks[p]];
