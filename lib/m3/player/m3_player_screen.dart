import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/gestures.dart' show kTouchSlop;
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:provider/provider.dart';

import '../../core/navigation/root_navigator.dart';
import '../../models/lyrics_entry.dart';
import '../../models/track.dart';
import '../../providers/lyrics_hiding.dart';
import '../../providers/music_provider.dart';
import '../../services/audio_output_service.dart';
import '../../services/canvas_video_manager.dart';
import '../../services/lyrics/lyric_clock.dart';
import '../../services/lyrics/lyric_clock_feed.dart';
import '../../services/screen_reader.dart';
import '../../widgets/artist_picker_sheet.dart';
import '../../widgets/song_sheet_plan.dart';
import '../../widgets/themed_album_detail_screen.dart';
import '../components/m3_buttons.dart';
import '../components/m3_spring_value.dart';
import '../motion/m3_spring.dart';
import '../sheets/m3_song_sheets.dart';
import '../tokens/m3_motion.dart';
import 'm3_lyrics_view.dart';
import 'm3_player_cover.dart';
import 'm3_player_deck.dart';
import 'm3_player_header.dart';
import 'm3_player_layout.dart';
import 'm3_queue_view.dart';

/// What the open player shows above its controls.
enum M3PlayerView { song, lyrics, queue }

/// What of the player redraws the page. The position is not among it.
typedef _Shown = ({
  Track track,
  bool playing,
  bool loading,
  Duration duration,
  bool shuffle,
  RepeatMode repeat,
  bool liked,
  bool lofi,
  bool canvas,
  bool expanded,
  int? sleep,
  String source,
  List<LyricsEntry>? lyrics,
  bool quiet,
});

/// The open player. Lives in the player's own navigator, in the colours of the
/// `M3AlbumScope` around it.
///
/// The song, its words and what plays next are three views of this one page:
/// the cover, the names and the like button travel between their two places.
class M3PlayerScreen extends StatefulWidget {
  const M3PlayerScreen({super.key, required this.track, this.onMinimize});

  final Track track;
  final VoidCallback? onMinimize;

  @override
  State<M3PlayerScreen> createState() => _M3PlayerScreenState();
}

class _M3PlayerScreenState extends State<M3PlayerScreen>
    with TickerProviderStateMixin {
  /// The corner of a paused cover, and of the small one in the header.
  static const double _pausedCorner = 28;
  static const double _smallCorner = 12;

  /// How round a playing cover grows: the Material square, which cuts nothing
  /// out of a picture.
  static const double _playingCorner = 0.3;

  MusicProvider? _provider;
  late M3Motion _motion;

  M3PlayerView _view = M3PlayerView.song;

  /// Views built so far; they are kept.
  final Set<M3PlayerView> _opened = {};

  /// So that back returns to the song before it closes the player.
  LocalHistoryEntry? _history;
  ModalRoute<Object?>? _route;

  /// 0 in the song view, 1 with the header: the travel and the fade.
  late final M3Spring _travel = M3Spring(vsync: this);
  late final M3Spring _fade = M3Spring(vsync: this);
  late final M3Spring _lyricsIn = M3Spring(vsync: this);
  late final M3Spring _queueIn = M3Spring(vsync: this);

  /// The header and the small controls stepping away from the words.
  late final M3Spring _away = M3Spring(vsync: this);
  late final M3Spring _awayFade = M3Spring(vsync: this);
  bool _isAway = false;
  Timer? _idle;
  int _fingers = 0;
  Offset _downAt = Offset.zero;
  bool _talkBack = false;

  /// A sheet, menu or dialog is over the player.
  bool _covered = false;

  /// 1 while the song sounds: the cover's shape and size.
  late final M3Spring _play = M3Spring(vsync: this);

  /// 1 while the sung line has its row, 0 while the cover and names have it.
  late final M3Spring _room = M3Spring(vsync: this);

  /// The names are on the header's side of the way there.
  final ValueNotifier<bool> _inHeader = ValueNotifier(false);

  late final LyricClock _clock = LyricClock(vsync: this);
  LyricClockFeed? _feed;
  final ValueNotifier<Duration> _position = ValueNotifier(Duration.zero);
  StreamSubscription<Duration>? _positions;
  StreamSubscription<Duration>? _seeks;

  String? _trackId;
  int _index = 0;
  bool _playing = false;
  bool _expanded = false;

  /// +1 when the song on screen came after the one before, -1 when before it.
  int _direction = 1;

  /// The way a skip that is under way was asked to go.
  int? _intent;

  Object? _handover;

  @override
  void initState() {
    super.initState();
    _travel.addListener(() => _inHeader.value = _travel.value >= .5);
    ScreenReader.instance.changes.addListener(_onReader);
    ModalRouteTracker.anyModalOpen.addListener(_onCovered);
    LyricsHiding.instance.addListener(_onHidingSetting);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motion = M3Motion.of(context);
    if (_provider == null) _bind(context.read<MusicProvider>());
    _onReader();
    _onCovered();
  }

  void _onCovered() {
    // A sheet of the player's own navigator, or one over the whole app.
    final covered = ModalRoute.of(context)?.isCurrent == false ||
        ModalRouteTracker.anyModalOpen.value;
    if (covered != _covered) {
      _covered = covered;
      _syncIdle();
    }
  }

  /// A new setting counts at once, and from the start.
  void _onHidingSetting() {
    _setAway(false);
    _syncIdle();
  }

  void _onReader() {
    final talkBack = ScreenReader.instance.isOn(context);
    if (talkBack != _talkBack) {
      _talkBack = talkBack;
      _syncIdle();
    }
  }

  void _bind(MusicProvider provider) {
    _provider = provider;
    _trackId = provider.currentTrack?.id;
    _index = provider.currentIndex;
    _playing = _sounding(provider);
    _expanded = provider.isPlayerExpanded;
    _position.value = provider.position;
    _play.jumpTo(_sounding(provider) ? 1 : 0);
    _room.jumpTo(_quiet(provider) ? 0 : 1);
    _feed = LyricClockFeed(clock: _clock, provider: provider)..start();
    _positions = provider.positionStream.listen((at) => _position.value = at);
    _seeks = provider.seekEvents.listen((at) => _position.value = at);
    provider.addListener(_onProvider);
  }

  static bool _sounding(MusicProvider p) => p.isPlaying || p.isLoadingTrack;

  /// Nothing to say under the names, as for a restored song that was never
  /// played: no words were asked for, and nothing is about to ask.
  static bool _quiet(MusicProvider p) =>
      !_sounding(p) &&
      !p.isLoadingLyrics &&
      p.lyricsTrackId != p.currentTrack?.id;

  void _onProvider() {
    final provider = _provider!;
    final id = provider.currentTrack?.id;
    if (id != _trackId) {
      _trackId = id;
      _direction = _intent ?? (provider.currentIndex < _index ? -1 : 1);
      _position.value = provider.position;
    } else if (!provider.isPlaying) {
      _position.value = provider.position;
    }
    _index = provider.currentIndex;

    _play.drive(_sounding(provider) ? 1 : 0, _motion.spatialDefault, _motion);
    _room.drive(_quiet(provider) ? 0 : 1, _motion.spatialDefault, _motion);
    if (_sounding(provider) != _playing) {
      _playing = _sounding(provider);
      _syncIdle();
    }

    final expanded = provider.isPlayerExpanded;
    if (expanded != _expanded) {
      _expanded = expanded;
      // The view stays: this may be turned round yet. Closed for good, the page
      // goes, and the next one starts with the song.
      if (!expanded) CanvasVideoManager.instance.pause();
    }
  }

  @override
  void dispose() {
    ScreenReader.instance.changes.removeListener(_onReader);
    ModalRouteTracker.anyModalOpen.removeListener(_onCovered);
    LyricsHiding.instance.removeListener(_onHidingSetting);
    _idle?.cancel();
    _provider?.removeListener(_onProvider);
    _positions?.cancel();
    _seeks?.cancel();
    _feed?.dispose();
    _clock.dispose();
    _position.dispose();
    for (final spring in [
      _travel,
      _fade,
      _lyricsIn,
      _queueIn,
      _away,
      _awayFade,
      _play,
      _room,
    ]) {
      spring.dispose();
    }
    _inHeader.dispose();
    // The route may outlive this page: take the entry back, after the frame.
    final history = _history, route = _route;
    if (history != null) {
      _history = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (route?.isActive ?? false) history.remove();
      });
    }
    CanvasVideoManager.instance.pause();
    super.dispose();
  }

  // --- Views -----------------------------------------------------------------

  void _show(M3PlayerView view, {bool animate = true}) {
    final changed = view != _view;
    if (changed) {
      setState(() {
        _view = view;
        if (view != M3PlayerView.song) _opened.add(view);
      });
    }
    if (view == M3PlayerView.song) {
      final history = _history;
      _history = null;
      history?.remove();
    } else if (_history == null) {
      final route = _route = ModalRoute.of(context);
      if (route != null) {
        _history = LocalHistoryEntry(onRemove: _popped);
        route.addLocalHistoryEntry(_history!);
      }
      CanvasVideoManager.instance.pause();
    }
    _drive(animate);
    _syncIdle();
  }

  /// Back took the history entry: return to the song.
  void _popped() {
    if (_history == null || !mounted) return;
    _history = null;
    _show(M3PlayerView.song);
  }

  void _drive(bool animate) {
    final compact = _view == M3PlayerView.song ? 0.0 : 1.0;
    void to(M3Spring spring, double target, bool spatial) {
      if (!animate) {
        spring.jumpTo(target);
      } else {
        spring.drive(target,
            spatial ? _motion.spatialDefault : _motion.effectsDefault, _motion);
      }
    }

    to(_travel, compact, true);
    to(_fade, compact, false);
    to(_lyricsIn, _view == M3PlayerView.lyrics ? 1 : 0, false);
    to(_queueIn, _view == M3PlayerView.queue ? 1 : 0, false);
    if (!animate) {
      _away.jumpTo(0);
      _awayFade.jumpTo(0);
      _isAway = false;
    }
  }

  // --- Stepping away from the words ------------------------------------------

  /// Only the words are ever left alone: never while paused, under a screen
  /// reader, or behind a sheet.
  bool get _mayStepAway =>
      _view == M3PlayerView.lyrics && _playing && !_talkBack && !_covered;

  void _setAway(bool away) {
    if (away && !_mayStepAway) return;
    if (away == _isAway) return;
    setState(() => _isAway = away);
    _away.drive(away ? 1 : 0, _motion.spatialDefault, _motion);
    _awayFade.drive(away ? 1 : 0, _motion.effectsDefault, _motion);
  }

  /// Starts the wait over.
  void _syncIdle() {
    _idle?.cancel();
    _idle = null;
    if (!_mayStepAway) {
      _setAway(false);
    } else if (!_isAway && _fingers == 0) {
      final after = LyricsHiding.instance.after;
      if (after != null) _idle = Timer(after, () => _setAway(true));
    }
  }

  void _fingerDown(PointerDownEvent event) {
    _fingers++;
    _downAt = event.position;
    _idle?.cancel();
  }

  void _fingerUp(PointerEvent event) {
    _fingers = math.max(0, _fingers - 1);
    if (event is PointerUpEvent &&
        (event.position - _downAt).distance < kTouchSlop) {
      _setAway(false);
    }
    _syncIdle();
  }

  /// The words were moved: away from the start hides, towards it brings back.
  void _userScroll(bool forward) {
    if (forward && !LyricsHiding.instance.onScroll) return;
    _setAway(forward);
  }

  // --- Actions ---------------------------------------------------------------

  Future<void> _skip(int direction) async {
    final provider = _provider!;
    _intent = direction;
    try {
      await (direction > 0 ? provider.skipToNext() : provider.skipToPrevious());
    } finally {
      _intent = null;
    }
  }

  void _next() => _skip(1);
  void _previous() => _skip(-1);

  void _playPause() {
    final provider = _provider!;
    _sounding(provider) ? provider.pauseTrack() : provider.resumeTrack();
  }

  void _seek(Duration to) {
    _position.value = to;
    _provider!.seekTo(to);
  }

  void _openAlbum(Track track) {
    final navigator = mainNavigatorKey.currentState ??
        rootNavigatorKey.currentState ??
        Navigator.of(context);
    _provider!
      ..setHideMiniPlayer(false)
      ..setPlayerExpanded(false);
    navigator.push(MaterialPageRoute<void>(
      builder: (_) => ThemedAlbumDetailScreen(
        albumId: track.albumId?.isNotEmpty == true
            ? track.albumId!
            : 'album_${track.albumName}',
        albumName: track.albumName,
        artistName: ArtistPickerSheet.getPrimaryArtist(track.artistName),
        albumImage: track.albumArtUrl,
        searchByName: true,
      ),
    ));
  }

  void _openArtist(Track track) => ArtistPickerSheet.showIfNeeded(
        context,
        _provider!,
        track.artistName,
        fallbackImage: track.albumArtUrl,
      );

  // --- Build -----------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final shown = context.select<MusicProvider, _Shown>((p) {
      final track = p.currentTrack ?? widget.track;
      return (
        track: track,
        playing: p.isPlaying,
        loading: !p.isPlaying && p.isLoadingTrack,
        // A song still loading has the length it came with.
        duration: p.duration > Duration.zero
            ? p.duration
            : track.length ?? Duration.zero,
        shuffle: p.shuffleEnabled,
        repeat: p.repeatMode,
        liked: p.isSongLiked(track.id),
        lofi: p.isLofiEnabled,
        canvas: p.animatedCanvasEnabled,
        expanded: p.isPlayerExpanded,
        sleep: p.sleepTimerChoice,
        source: p.queueSourceLabel,
        lyrics: p.lyricsTrackId == track.id && p.hasSyncedLyrics
            ? p.currentLyrics
            : null,
        quiet: _quiet(p),
      );
    });
    final hasVolume =
        context.select<AudioOutputService?, bool>((a) => a != null);
    final handover = _provider!.sessionHandover.value;
    if (handover != null && handover.toId == shown.track.id) {
      _handover = handover.serial;
    }

    // Its own scaffold, so that short notices show on the player and not under
    // it.
    final theme = Theme.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    return Theme(
      data: theme.copyWith(
        snackBarTheme: theme.snackBarTheme.copyWith(
          // Clear of what a thumb is likely to want next.
          insetPadding: EdgeInsets.fromLTRB(
              12,
              0,
              12,
              M3PlayerLayout.viewsHeight(scaler) +
                  (_view == M3PlayerView.song
                      ? 0
                      : M3PlayerLayout.deckHeight(scaler)) +
                  8),
        ),
      ),
      child: Scaffold(
        resizeToAvoidBottomInset: false,
        backgroundColor: Theme.of(context).colorScheme.surface,
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, box) => _page(
              context,
              shown,
              M3PlayerLayout(
                size: box.biggest,
                scaler: MediaQuery.textScalerOf(context),
                hasVolume: hasVolume,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _page(BuildContext context, _Shown shown, M3PlayerLayout full) {
    // Laid out as it will be; what differs is painted over from the other.
    final bare = full.withoutStrip();
    final layout = shown.quiet ? bare : full;
    Rect moving(Rect Function(M3PlayerLayout) of) =>
        Rect.lerp(of(bare), of(full), _room.value)!;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final song = _view == M3PlayerView.song;
    final sounding = shown.playing || shown.loading;

    Widget at(Rect rect, Widget child, {Key? key}) => Positioned.directional(
          key: key,
          textDirection: Directionality.of(context),
          start: rect.left,
          top: rect.top,
          width: rect.width,
          height: rect.height,
          child: child,
        );

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _fingerDown,
      onPointerUp: _fingerUp,
      onPointerCancel: _fingerUp,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (final view in const [M3PlayerView.lyrics, M3PlayerView.queue])
            if (_opened.contains(view))
              Positioned(
                key: ValueKey(view),
                left: 0,
                right: 0,
                top: 0,
                // The words go on behind the views, which leave them alone too.
                bottom: view == M3PlayerView.lyrics ? 0 : _foot(layout),
                child: _Faded(
                  opacity: view == M3PlayerView.lyrics ? _lyricsIn : _queueIn,
                  // The two cross, so that the page is never empty between
                  // them; neither is there while the cover and the seek bar
                  // pass over it.
                  clear: _travel,
                  active: _view == view,
                  child: _viewOf(view, layout),
                ),
              ),
          if (_opened.isNotEmpty) ...[
            at(
              layout.header,
              key: const ValueKey('header'),
              _Faded(
                opacity: _fade,
                active: !song,
                child: _stepsAway(
                  -layout.header.height,
                  _SurfaceFill(
                    child: Stack(
                      children: [
                        at(
                          layout.back,
                          // In turn with the button that closes the player.
                          _during(
                            (travel) => (travel - .5) / .4,
                            M3IconButton(
                              icon: Icons.arrow_back_rounded,
                              semanticLabel: 'Back to song',
                              onPressed: () => _show(M3PlayerView.song),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            at(
              layout.deck,
              key: const ValueKey('deck'),
              _Faded(
                opacity: _fade,
                active: !song,
                child: _stepsAway(
                  layout.deck.height + _foot(layout),
                  _SurfaceFill(child: _smallDeck(shown, layout)),
                ),
              ),
            ),
          ],
          Positioned.fill(
            key: const ValueKey('song'),
            child: _Faded(
              opacity: _fade,
              reverse: true,
              active: song,
              child: Stack(
                children: [
                  at(
                    layout.top,
                    // Its place is the header's too.
                    _during(
                      (travel) => 1 - travel.abs() * 2,
                      M3PlayerTopBar(
                        source: shown.source,
                        onMinimize: widget.onMinimize,
                        onMore: () => showM3SongSheet(context,
                            track: shown.track,
                            origin: SongSheetOrigin.nowPlaying),
                      ),
                    ),
                  ),
                  if (layout.strip case final rect?)
                    at(
                      rect,
                      _during(
                        (travel) => 1 - travel.abs() * 2,
                        // Once the names are off it.
                        AnimatedBuilder(
                          animation: _room,
                          builder: (context, child) => Opacity(
                            opacity: ((_room.value - .7) / .3).clamp(0.0, 1.0),
                            child: child,
                          ),
                          child: M3PlayerStrip(
                            clock: _clock,
                            lyrics: shown.lyrics,
                            compact: layout.compact,
                            onTap: () => _show(M3PlayerView.lyrics),
                          ),
                        ),
                      ),
                      key: const ValueKey('strip'),
                    ),
                  at(
                    layout.seek,
                    _carried(layout.seekShift, 1, _seekBar(shown, layout)),
                    key: const ValueKey('seek'),
                  ),
                  at(
                    layout.transport,
                    _carried(
                      layout.transportShift,
                      M3PlayerLayout.deckTransport /
                          _transportHeight(layout.transport),
                      Center(
                        child: M3PlayerTransport(
                          height: _transportHeight(layout.transport),
                          playing: sounding,
                          loading: shown.loading,
                          compact: false,
                          travel: _travel,
                          other: M3PlayerLayout.deckTransport,
                          onPrevious: _previous,
                          onPlayPause: _playPause,
                          onNext: _next,
                        ),
                      ),
                    ),
                    key: const ValueKey('transport'),
                  ),
                  if (layout.toggles case final rect?)
                    at(
                      rect,
                      _clearOfControls(M3PlayerToggles(
                        provider: _provider!,
                        shuffle: shown.shuffle,
                        repeat: shown.repeat,
                        sleep: shown.sleep,
                        lofi: shown.lofi,
                        canvas: shown.canvas,
                      )),
                      key: const ValueKey('toggles'),
                    ),
                  if (layout.volume case final rect?)
                    at(rect, _clearOfControls(const M3PlayerVolume()),
                        key: const ValueKey('volume')),
                ],
              ),
            ),
          ),
          at(
            layout.views,
            key: const ValueKey('views'),
            _stepsAway(
              _foot(layout),
              Center(
                child: M3PlayerViews(view: _view, onChanged: _show),
              ),
            ),
          ),
          at(
            layout.cover,
            key: const ValueKey('cover'),
            _travellingCover(
                shown, layout, rtl, () => moving((l) => l.cover)),
          ),
          at(
            Rect.fromLTWH(
              layout.names.left,
              layout.names.top,
              layout.names.width,
              layout.names.height,
            ),
            key: const ValueKey('names'),
            _travelling(
              layout,
              by: layout.miniNames - layout.names.topLeft,
              scale: M3PlayerLayout.namesScale,
              smallWidth: layout.miniNamesWidth,
              down: () => moving((l) => l.names).top - layout.names.top,
              rtl: rtl,
              child: M3PlayerNames(
                track: shown.track,
                titleHeight: layout.titleHeight,
                artistHeight: layout.artistHeight,
                titleLine: layout.titleLine,
                artistLine: layout.artistLine,
                titleLines: layout.titleLines,
                compact: layout.compact,
                header: _inHeader,
                onTitle: shown.track.albumName.isEmpty ||
                        shown.track.albumName == 'Unknown Album'
                    ? null
                    : () => _openAlbum(shown.track),
                onArtist: shown.track.artistName.isEmpty ||
                        shown.track.artistName == 'Unknown Artist'
                    ? null
                    : () => _openArtist(shown.track),
                onBack: song ? null : () => _show(M3PlayerView.song),
              ),
            ),
          ),
          at(
            layout.like,
            key: const ValueKey('like'),
            _travelling(
              layout,
              by: layout.miniLike.topLeft - layout.like.topLeft,
              down: () => moving((l) => l.like).top - layout.like.top,
              rtl: rtl,
              child: M3IconButton(
                icon: Icons.favorite_border_rounded,
                selectedIcon: Icons.favorite_rounded,
                selected: shown.liked,
                semanticLabel: 'Like',
                onPressed: () => _provider!.toggleLike(shown.track),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// The row's height, but no wider than the row.
  static double _transportHeight(Rect row) =>
      math.max(48, math.min(row.height, (row.width - 32) * 3 / 8));

  /// From the views to the bottom.
  static double _foot(M3PlayerLayout layout) =>
      layout.size.height - layout.views.top;

  Widget _viewOf(M3PlayerView view, M3PlayerLayout layout) {
    final padding =
        EdgeInsets.only(top: layout.header.height, bottom: layout.deck.height);
    if (view == M3PlayerView.queue) return M3QueueView(padding: padding);
    return M3LyricsView(
        clock: _clock,
        padding: padding + EdgeInsets.only(bottom: _foot(layout)),
        onUserScroll: _userScroll,
        away: _away,
        awayFade: _awayFade);
  }

  Widget _seekBar(_Shown shown, M3PlayerLayout layout) => M3PlayerSeek(
        provider: _provider!,
        position: _position,
        trackId: shown.track.id,
        duration: shown.duration,
        playing: shown.playing,
        handover: _handover,
        timeLine: layout.timeLine,
        onSeek: _seek,
      );

  Widget _smallDeck(_Shown shown, M3PlayerLayout layout) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: SizedBox(
              height: layout.seek.height,
              child: _carried(layout.seekShift, 1, _seekBar(shown, layout),
                  small: true),
            ),
          ),
          SizedBox(
            height: M3PlayerLayout.deckTransport,
            child: _carried(
              layout.transportShift,
              M3PlayerLayout.deckTransport / _transportHeight(layout.transport),
              small: true,
              M3PlayerTransport(
                height: M3PlayerLayout.deckTransport,
                playing: shown.playing || shown.loading,
                loading: shown.loading,
                compact: true,
                travel: _travel,
                other: _transportHeight(layout.transport),
                onPrevious: _previous,
                onPlayPause: _playPause,
                onNext: _next,
              ),
            ),
          ),
        ],
      );

  /// What the transport passes over on its way: gone as it leaves its place,
  /// back as it lands.
  Widget _clearOfControls(Widget child) =>
      _during((travel) => 1 - travel.abs() * 8, child);

  /// [child], as much of it as [shown] says for where the travel is.
  Widget _during(double Function(double travel) shown, Widget child) =>
      AnimatedBuilder(
        animation: _travel,
        child: child,
        builder: (context, child) => Opacity(
          opacity: shown(_travel.value).clamp(0.0, 1.0),
          child: child,
        ),
      );

  /// A control that is on the song and, [small], in the deck under the words:
  /// both go the way between the two places, [by] and to [scale], so that one
  /// is seen to move while they change over.
  Widget _carried(Offset by, double scale, Widget child,
      {bool small = false}) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final way = Offset(rtl ? -by.dx : by.dx, by.dy) * (small ? -1 : 1);
    return AnimatedBuilder(
      animation: _travel,
      child: child,
      builder: (context, child) {
        final t = small ? 1 - _travel.value : _travel.value;
        return Transform.translate(
          offset: way * t,
          child: Transform.scale(
            scale: lerpDouble(1, small ? 1 / scale : scale, t),
            child: child,
          ),
        );
      },
    );
  }

  /// [child] slid [by] out of sight while the words are left alone.
  Widget _stepsAway(double by, Widget child) => IgnorePointer(
        ignoring: _isAway,
        child: AnimatedBuilder(
          animation: Listenable.merge([_away, _awayFade]),
          child: child,
          builder: (context, child) => Transform.translate(
            offset: Offset(0, by * _away.value),
            child: Opacity(
              opacity: (1 - _awayFade.value).clamp(0.0, 1.0),
              child: child,
            ),
          ),
        ),
      );

  /// [child], laid out at its song place, and [by] from there in the header:
  /// it leaves the one with the cover's edge and comes up in the other, so that
  /// it never passes over the cover or the words. With a [smallWidth] it is
  /// text that starts at the cover's edge, and stays clear of that while the
  /// cover is still larger. Goes away with the header. [down] is how far from
  /// its song place it is painted while the lyric row comes or goes.
  Widget _travelling(
    M3PlayerLayout layout, {
    required Offset by,
    required bool rtl,
    double scale = 1,
    double? smallWidth,
    required double Function() down,
    required Widget child,
  }) =>
      AnimatedBuilder(
        animation: Listenable.merge([_travel, _away, _awayFade, _room]),
        child: child,
        builder: (context, child) {
          final t = _travel.value;
          final small = t >= .5;
          final away = -layout.header.height * _away.value * t;
          final rise = layout.wide
              ? 0.0
              : (layout.miniCover.bottom - layout.cover.bottom) * t;
          final offset = small
              ? Offset(rtl ? -by.dx : by.dx, by.dy + away)
              : Offset(0, rise + down() * (1 - t));
          final shown = small ? (t - .6) / .35 : 1 - t / .35;
          final push = small && t < 1
              ? math.max(
                  0.0,
                  (layout.cover.right - layout.miniCover.right) *
                      (1 - t) /
                      scale)
              : 0.0;
          return Transform.translate(
            offset: offset,
            child: Transform.scale(
              scale: small ? scale : 1,
              alignment: AlignmentDirectional.topStart,
              child: Opacity(
                opacity: (shown.clamp(0.0, 1.0) * (1 - _awayFade.value * t))
                    .clamp(0.0, 1.0),
                child: smallWidth == null
                    ? child
                    : Align(
                        alignment: AlignmentDirectional.topStart,
                        child: SizedBox(
                          width: small ? smallWidth : null,
                          child: ClipRect(
                            clipBehavior:
                                push == 0 ? Clip.none : Clip.hardEdge,
                            child: Stack(
                              fit: StackFit.passthrough,
                              children: [
                                Transform.translate(
                                  offset: Offset(rtl ? -push : push, 0),
                                  child: child,
                                ),
                                if (push > 0) const _EndFade(),
                              ],
                            ),
                          ),
                        ),
                      ),
              ),
            ),
          );
        },
      );

  Widget _travellingCover(_Shown shown, M3PlayerLayout layout, bool rtl,
      Rect Function() now) {
    final side = math.max(1.0, layout.cover.width);
    final small = layout.miniCover.width / side;
    final by = layout.miniCover.center - layout.cover.center;
    double scale() => lerpDouble(
        (0.92 + 0.08 * _play.value) * now().width / side,
        small,
        _travel.value)!;
    double corner() => lerpDouble(
          lerpDouble(_pausedCorner, side * _playingCorner, _play.value),
          _smallCorner / small,
          _travel.value,
        )!
            .clamp(0.0, side / 2);
    final song = _view == M3PlayerView.song;

    return AnimatedBuilder(
      animation:
          Listenable.merge([_travel, _play, _away, _awayFade, _room]),
      child: M3PlayerCover(
        provider: _provider!,
        track: shown.track,
        side: side,
        corner: corner,
        scale: scale,
        shaping: Listenable.merge([_travel, _play, _room]),
        from: (rtl ? -_direction : _direction) * layout.size.width,
        playing: shown.playing,
        canvas: shown.canvas && shown.expanded && song,
        compact: !song,
        onTap: () => _show(song ? M3PlayerView.lyrics : M3PlayerView.song),
        onNext: _next,
        onPrevious: _previous,
      ),
      builder: (context, child) {
        final t = _travel.value;
        final away = -layout.header.height * _away.value * t;
        final off = (now().center - layout.cover.center) * (1 - t);
        return Transform.translate(
          offset: Offset(
              (rtl ? -by.dx : by.dx) * t + off.dx, by.dy * t + off.dy + away),
          child: Transform.scale(
            scale: scale(),
            child: Opacity(
              opacity: (1 - _awayFade.value * t).clamp(0.0, 1.0),
              child: child,
            ),
          ),
        );
      },
    );
  }
}

/// A part of the page that fades in and out on [opacity]. Gone it is kept, but
/// takes no touches, says nothing and ticks nothing.
class _Faded extends StatelessWidget {
  const _Faded({
    required this.opacity,
    required this.active,
    this.reverse = false,
    this.clear,
    required this.child,
  });

  final M3Spring opacity;
  final bool reverse;

  /// The way of what passes over it: it shows only near the end of that.
  final M3Spring? clear;

  /// Where the cover is past the header's lower edge.
  static const double _landing = .88;

  /// It is on its way in or in.
  final bool active;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: Listenable.merge([opacity, clear]),
        child: TickerMode(enabled: active, child: child),
        builder: (context, child) {
          final way = ((clear?.value ?? 1) - _landing) / (1 - _landing);
          final own = reverse ? 1 - opacity.value : opacity.value;
          final shown = math.min(own, way).clamp(0.0, 1.0);
          return Offstage(
            offstage: !active && shown == 0,
            child: IgnorePointer(
              ignoring: !active,
              child: ExcludeSemantics(
                excluding: !active,
                child: Opacity(opacity: shown, child: child),
              ),
            ),
          );
        },
      );
}

/// Melts what goes past the end of a [Stack] into the page, instead of a cut
/// through a letter.
class _EndFade extends StatelessWidget {
  const _EndFade();

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.surface;
    return PositionedDirectional(
      end: 0,
      top: 0,
      bottom: 0,
      width: 20,
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: AlignmentDirectional.centerStart,
              end: AlignmentDirectional.centerEnd,
              colors: [color.withValues(alpha: 0), color],
            ),
          ),
        ),
      ),
    );
  }
}

/// Hides what scrolls under the header and the small controls.
class _SurfaceFill extends StatelessWidget {
  const _SurfaceFill({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: Theme.of(context).colorScheme.surface,
        child: child,
      );
}
