import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:just_audio/just_audio.dart' show ProcessingState;
import 'package:provider/provider.dart';

import '../../../presentation/explore/explore_screen.dart'
    show bootstrapExploreController;
import '../../../providers/music_provider.dart';
import '../../../services/explore/explore_controller.dart';
import '../../../services/explore/explore_engine.dart';
import '../../../services/explore/explore_policy.dart';
import '../../../services/explore/explore_session.dart';
import '../../../utils/app_image_cache.dart';
import '../../../utils/image_quality_utils.dart';
import '../../../widgets/fallback_network_image.dart';
import '../../../widgets/song_sheet_plan.dart';
import '../../../widgets/themed_options_sheet.dart';
import '../../components/m3_buttons.dart';
import '../../components/m3_empty.dart';
import '../../components/m3_loading_indicator.dart';
import '../../motion/m3_spring_builder.dart';
import '../../player/m3_album_scope.dart';
import '../../sheets/m3_artist_sheet.dart';
import '../../tokens/m3_haptics.dart';
import '../../tokens/m3_motion.dart';
import '../../tokens/m3_type.dart';
import '../detail/m3_detail_art.dart' show m3CardImage;
import 'm3_discover_card.dart';

/// The feed behind the Discover card: a song to a page, playing as it lands,
/// in the colours of its cover.
///
/// A page of the shell's navigator, so that artists and albums open over it
/// and back returns to the same song. The mini player and the nav bar (see
/// [M3ClearForDiscover]) are away while it is on top.
class M3DiscoverPage extends StatefulWidget {
  const M3DiscoverPage({super.key, this.controller});

  /// A test's own; otherwise the page makes one over the app's services.
  final ExploreController? controller;

  @override
  State<M3DiscoverPage> createState() => _M3DiscoverPageState();
}

/// Slides the shell's bar off while the feed is the page on top of it.
class M3ClearForDiscover extends StatelessWidget {
  const M3ClearForDiscover({super.key, required this.child});

  final Widget child;

  static final ValueNotifier<bool> _covering = ValueNotifier(false);

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
        valueListenable: _covering,
        child: child,
        builder: (context, away, child) => IgnorePointer(
          ignoring: away,
          child: ExcludeSemantics(
            excluding: away,
            child: M3SpringBuilder(
              target: away ? 1 : 0,
              child: child,
              builder: (context, t, child) => FractionalTranslation(
                  translation: Offset(0, t), child: child),
            ),
          ),
        ),
      );
}

class _M3DiscoverPageState extends State<M3DiscoverPage>
    with WidgetsBindingObserver {
  late final ExploreController _feed;
  late final MusicProvider _music;
  StreamSubscription<ProcessingState>? _completed;
  StreamSubscription<void>? _skips;
  ModalRoute<Object?>? _route;

  /// One per session: a refresh starts again at its first page.
  PageController? _pages;
  int? _sessionId;

  /// The page last landed on, so that only a new one is felt.
  int _landed = 0;

  /// The session whose first cover is being read, and has been.
  int? _reading;
  int? _ready;

  /// How long a card waits for its cover before it shows without.
  static const Duration _coverWait = Duration(seconds: 2);

  /// The song the player had when last looked at.
  String? _playingId;
  bool _dragging = false;
  bool _resumed = true;

  /// The app was out of sight, and a page of ours was over this one.
  bool _wentAway = false;
  bool _covered = false;
  Listenable? _identityChanges;

  /// No page or screen of ours above this one. Sheets and the player are not
  /// routes of the shell, so the feed goes on under them.
  bool get _onTop => _route?.isCurrent ?? true;

  @override
  void initState() {
    super.initState();
    _music = context.read<MusicProvider>();
    _feed = widget.controller ?? bootstrapExploreController(context);
    _playingId = _music.currentTrack?.id;
    _identityChanges = _feed.identityChanges?..addListener(_onIdentityChanged);
    WidgetsBinding.instance.addObserver(this);
    _completed = _music.audioService.playerStateStream
        .map((s) => s.processingState)
        .distinct()
        .where((s) => s == ProcessingState.completed)
        .listen((_) => _ended());
    _skips = _music.audioService.onSkipToNext.listen((_) => _ended());
    _music.addListener(_onMusic);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
    final back = _covered && _onTop;
    _covered = !_onTop;
    _afterFrame(() {
      if (!mounted) return;
      M3ClearForDiscover._covering.value = _onTop;
      if (_onTop) _music.setHideMiniPlayer(true);
      if (back) _renew(returning: true);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _resumed = state == AppLifecycleState.resumed;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _wentAway = true;
    }
    if (_resumed) {
      _renew(returning: _wentAway, quietly: true);
      _wentAway = false;
    }
  }

  /// A new session if this one is another account's or, [returning], too old.
  /// Never under a finger, or behind another page.
  void _renew({bool returning = false, bool quietly = false}) {
    if (!mounted || !_onTop || _dragging) return;
    unawaited(_feed.renew(
        seed: _music.currentTrack, returning: returning, quietly: quietly));
  }

  void _onIdentityChanged() {
    if (_resumed) _renew();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _identityChanges?.removeListener(_onIdentityChanged);
    _completed?.cancel();
    _skips?.cancel();
    _music.removeListener(_onMusic);
    _pages?.dispose();
    // A load still on its way must not start a song once the page has gone.
    // The controller is left to the collector for the same reason: it may
    // still tell its (no) listeners.
    _feed.close();
    final music = _music;
    // After the frame: telling listeners while the tree is locked throws.
    _afterFrame(() {
      M3ClearForDiscover._covering.value = false;
      music.setHideMiniPlayer(false);
    });
    super.dispose();
  }

  static void _afterFrame(VoidCallback act) {
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => act())
      ..ensureVisualUpdate();
  }

  // --- The player ------------------------------------------------------------

  void _onMusic() {
    if (!mounted || !_onTop) return;
    // Closing the player brings the mini player back.
    if (!_music.hideMiniPlayer) {
      _afterFrame(() {
        if (mounted && _onTop) _music.setHideMiniPlayer(true);
      });
    }
    if (!_resumed || _dragging) return;
    final id = _music.currentTrack?.id;
    if (id == _playingId) return;
    _playingId = id;
    // The player went on to the next song of the feed by itself.
    final session = _feed.session;
    if (session == null) return;
    final next = session.currentIndex + 1;
    if (next < session.items.length && session.items[next].id == id) _advance();
  }

  /// The song ended, or was skipped: the feed moves on, if the song was its.
  void _ended() {
    if (mounted && _feed.leadsPlayback) _advance();
  }

  void _advance() {
    if (!mounted || !_onTop || _dragging) return;
    final session = _feed.session;
    if (session == null) return;
    final next = session.currentIndex + 1;
    if (next >= session.items.length) return;
    _turnTo(next);
    _settle(next);
  }

  void _settle(int index) {
    if (!mounted) return;
    _feed.settle(index);
    _preload(index);
  }

  void _togglePlay(ExploreItem item) {
    final track = item.track;
    if (_music.currentTrack?.id == track.id) {
      _music.isPlaying || _music.isLoadingTrack
          ? _music.pauseTrack()
          : _music.resumeTrack();
    } else if (_feed.startingId == track.id) {
      _music.pauseTrack(); // on its way to the player
    } else {
      _music.playTrack(
        track,
        playlistTracks: [track, ..._feed.upcomingTracks()],
        setContext: true,
        clearQueue: true,
      );
    }
  }

  void _options(ExploreItem item) => ThemedOptionsSheet.show(
        context,
        origin: SongSheetOrigin.explore,
        track: item.track,
        onDislike: () {
          if (!mounted) return;
          _feed.dislikeCurrent();
          final at = _feed.session?.currentIndex;
          if (at == null) return;
          _turnTo(at);
          _preload(at);
        },
      );

  void _artist(ExploreItem item) => openM3ArtistOrPicker(
        context,
        item.track.artistName,
        fallbackImage: item.track.albumArtUrl,
      );

  // --- Pages -----------------------------------------------------------------

  void _turnTo(int index) {
    final pages = _pages;
    if (pages == null || !pages.hasClients) return;
    final position = pages.position;
    final motion = M3Motion.of(context);
    if (motion.reduced || position is! ScrollPositionWithSingleContext) {
      pages.jumpToPage(index);
      return;
    }
    position.beginActivity(
      _Turn(
        position,
        ScrollSpringSimulation(
          motion.spatialDefault,
          position.pixels,
          index * position.viewportDimension,
          0,
        ),
        position.context.vsync,
        false,
      ),
    );
  }

  bool _onScroll(ScrollNotification n) {
    if (n is ScrollStartNotification) {
      _dragging = n.dragDetails != null;
    } else if (n is ScrollEndNotification) {
      _dragging = false;
      final page = n.metrics.pixels / n.metrics.viewportDimension;
      final index = page.round();
      // Caught between two pages is not landed.
      if ((page - index).abs() < 0.01 &&
          index >= 0 &&
          index < (_feed.session?.items.length ?? 0)) {
        if (index != _landed) M3Haptics.tap();
        _landed = index;
        // A relayout can end a scroll, and nothing may be told of it then.
        if (_feed.outdated) {
          // The account changed under the finger.
          _afterFrame(_renew);
        } else if (SchedulerBinding.instance.schedulerPhase ==
            SchedulerPhase.persistentCallbacks) {
          _afterFrame(() => _settle(index));
        } else {
          _settle(index);
        }
      }
    }
    // Not for the shell's bar to hide on.
    return true;
  }

  /// A page boundary went by under the finger.
  void _crossed(int index) {
    M3Haptics.step();
    final items = _feed.session?.items.length ?? 0;
    if (items - index <= 4 && !_feed.isRefilling && !_feed.exhausted) {
      _feed.maybeRefill();
    }
  }

  /// A cover as its card reads it, or null for a song without one.
  static ImageProvider? _picture(String url) {
    final urls = ImageQualityUtils.candidates(url);
    if (urls.isEmpty || !urls.first.contains('://')) {
      return m3CardImage(url, width: AppImageCache.heroMemCache);
    }
    return FallbackNetworkImage.providerFor(
      urls.first,
      memCacheWidth: AppImageCache.heroMemCache,
    );
  }

  /// The covers of this page and the next few, as the cards read them, so that
  /// a swipe lands on a finished one.
  void _preload(int index) {
    if (!mounted || !_resumed) return;
    final items = _feed.session?.items ?? const <ExploreItem>[];
    // The page takes its colours from the song that plays: the next one's are
    // read before it does.
    if (index + 1 < items.length) {
      unawaited(_music.paletteService.prepare(items[index + 1].track));
    }
    for (var i = math.max(0, index);
        i <= index + ExplorePolicy.prefetchAhead && i < items.length;
        i++) {
      final picture = _picture(items[i].track.albumArtUrl);
      if (picture == null) continue;
      precacheImage(picture, context, onError: (_, __) {});
    }
  }

  /// Whether the cards of [session] may show: the first one's cover has been
  /// read, so that it arrives complete.
  bool _coverRead(ExploreSession session) {
    final id = session.sessionId;
    if (_ready == id) return true;
    if (_reading == id) return false;
    _reading = id;
    final at = math.max(0, session.currentIndex);
    final picture = _picture(session.items[at].track.albumArtUrl);
    if (picture == null) {
      _ready = id;
      return true;
    }
    _afterFrame(() async {
      if (!mounted) return;
      _preload(at);
      await precacheImage(picture, context, onError: (_, __) {})
          .timeout(_coverWait, onTimeout: () {});
      // Another session may have come meanwhile, and waits for its own.
      if (mounted && _reading == id) setState(() => _ready = id);
    });
    return false;
  }

  /// How many cards there were when covers were last read ahead.
  int _seen = 0;

  PageController _pagesFor(ExploreSession session) {
    if (session.sessionId != _sessionId) {
      final old = _pages;
      if (old != null) _afterFrame(old.dispose);
      _sessionId = session.sessionId;
      // Back where the session was.
      final at = math.max(0, session.currentIndex);
      _landed = at;
      _pages = PageController(initialPage: at);
      _afterFrame(() => _preload(at));
    }
    return _pages!;
  }

  // --- Build -----------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    // The shell pads for its bar, which is away here: only the system's inset
    // counts at the foot.
    final foot = MediaQueryData.fromView(View.of(context)).padding.bottom;
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) M3ClearForDiscover._covering.value = false;
      },
      child: M3AlbumScope(
        child: Builder(
          builder: (context) => Scaffold(
            backgroundColor: Theme.of(context).colorScheme.surface,
            resizeToAvoidBottomInset: false,
            body: SafeArea(
              bottom: false,
              child: Padding(
                padding: EdgeInsets.only(bottom: foot),
                child: Column(
                  children: [
                    _topBar(context),
                    Expanded(
                      child: ListenableBuilder(
                        listenable: _feed,
                        builder: (context, _) => _body(context),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _topBar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final hasSong = context.select<MusicProvider, bool>(
      (p) => p.currentTrack != null,
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 64),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(
          children: [
            M3IconButton(
              icon: Icons.arrow_back_rounded,
              semanticLabel: 'Back',
              onPressed: () => Navigator.of(context).maybePop(),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  'Discover',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: type.emphasized.titleLarge!.copyWith(
                    color: scheme.onSurface,
                  ),
                ),
              ),
            ),
            M3IconButton(
              icon: Icons.refresh_rounded,
              semanticLabel: 'Refresh',
              onPressed: _feed.refresh,
            ),
            M3IconButton(
              icon: Icons.open_in_full_rounded,
              semanticLabel: 'Open player',
              onPressed: hasSong ? () => _music.setPlayerExpanded(true) : null,
            ),
          ],
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final session = _feed.session;
    final loading = _feed.isLoading ||
        (session == null && _feed.error == null) ||
        (session != null &&
            session.items.isNotEmpty &&
            !_coverRead(session));
    final Widget child;
    if (loading) {
      child = const SizedBox.shrink();
    } else if (session == null || session.items.isEmpty) {
      child = M3Empty(
        icon: Icons.explore_off_rounded,
        title: _feed.error ?? 'Nothing new right now',
        actionLabel: 'Try again',
        onAction: _feed.refresh,
      );
    } else {
      child = _feedView(context, session);
    }
    return M3LoadingGate(loading: loading, child: child);
  }

  Widget _feedView(BuildContext context, ExploreSession session) {
    final items = session.items;
    final pages = _pagesFor(session);
    // Songs that came after the page opened: the next covers are among them.
    if (items.length != _seen) {
      _seen = items.length;
      _afterFrame(() => _preload(math.max(0, session.currentIndex)));
    }
    final active = session.active;
    final now =
        context.select<MusicProvider, ({String? id, bool playing, bool liked})>(
      (p) => (
        id: p.currentTrack?.id,
        // A song on its way counts: the button does not turn to "play" and
        // back while it loads.
        playing: p.isPlaying || p.isLoadingTrack,
        liked: active != null && p.isSongLiked(active.id),
      ),
    );
    // From the landing on a card until the player has its song, too.
    bool playing(ExploreItem item) => now.id == item.id
        ? now.playing
        : active?.id == item.id && _feed.startingId == item.track.id;
    final spring = M3Motion.of(context).spatialDefault;

    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth > box.maxHeight;
        final height = box.maxHeight < 480 ? 64.0 : 96.0;
        final band = height + 16;
        return Stack(
          children: [
            Positioned.fill(
              bottom: wide ? 0 : band,
              child: NotificationListener<ScrollNotification>(
                onNotification: _onScroll,
                child: PageView.builder(
                  key: ValueKey(session.sessionId),
                  controller: pages,
                  scrollDirection: Axis.vertical,
                  // The landing is the physics' own (see [_Landing]).
                  pageSnapping: false,
                  physics: _Landing(spring, () => _landed),
                  // The neighbours are built, so that they are ready.
                  allowImplicitScrolling: true,
                  onPageChanged: _crossed,
                  itemCount: items.length,
                  itemBuilder: (context, i) {
                    final item = items[i];
                    return M3DiscoverCard(
                      key: ValueKey(item.id),
                      item: item,
                      pages: pages,
                      index: i,
                      playing: playing(item),
                      current: now.id == item.id,
                      wide: wide,
                      reserved: band,
                      onTogglePlay: () => _togglePlay(item),
                      onOptions: () => _options(item),
                      onOpenPlayer: () => _music.setPlayerExpanded(true),
                      onOpenArtist: () => _artist(item),
                      onNext:
                          i + 1 < items.length ? () => _turnTo(i + 1) : null,
                      onPrevious: i > 0 ? () => _turnTo(i - 1) : null,
                    );
                  },
                ),
              ),
            ),
            if (active != null)
              PositionedDirectional(
                start: wide ? box.maxWidth / 2 : 0,
                end: 0,
                bottom: 0,
                height: band,
                child: Center(
                  child: M3DiscoverActions(
                    height: height,
                    playing: playing(active),
                    liked: now.liked,
                    onLike: () => _music.toggleLike(active.track),
                    onTogglePlay: () => _togglePlay(active),
                    onMore: () => _options(active),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// A turn the feed makes itself. Songs added to the end meanwhile must not
/// send it back, as they would a fling that has no speed yet.
class _Turn extends BallisticScrollActivity {
  _Turn(
      super.delegate, super.simulation, super.vsync, super.shouldIgnorePointer);

  @override
  void applyNewDimensions() {}
}

/// Pages that land on the theme's spring.
class _Landing extends PageScrollPhysics {
  const _Landing(this.landing, this.settled, {super.parent});

  final SpringDescription landing;

  /// The page the feed rests on. A finger that stops before it lifts leaves no
  /// speed to go by; then having moved that page by [_turn] is enough to leave
  /// it, instead of half of it.
  final int Function() settled;

  static const double _turn = 0.2;

  @override
  Simulation? createBallisticSimulation(
      ScrollMetrics position, double velocity) {
    final tolerance = toleranceFor(position);
    final extent = position.viewportDimension;
    final moved = extent <= 0 ? 0.0 : position.pixels / extent - settled();
    if (velocity.abs() > tolerance.velocity ||
        moved.abs() < _turn - 1e-6 || // (a quotient is not exact)
        moved.abs() >= 0.5 ||
        position.outOfRange) {
      return super.createBallisticSimulation(position, velocity);
    }
    final target = ((settled() + moved.sign) * extent)
        .clamp(position.minScrollExtent, position.maxScrollExtent);
    return ScrollSpringSimulation(spring, position.pixels, target, velocity,
        tolerance: tolerance);
  }

  @override
  SpringDescription get spring => landing;

  @override
  _Landing applyTo(ScrollPhysics? ancestor) =>
      _Landing(landing, settled, parent: buildParent(ancestor));
}
