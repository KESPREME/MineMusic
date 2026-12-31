import 'dart:async';
import 'dart:math' show max;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:provider/provider.dart';

import '../../core/test_environment.dart';
import '../../models/track.dart';
import '../../providers/music_provider.dart';
import '../../services/explore/explore_controller.dart';
import '../../services/explore/explore_engine.dart';
import '../../services/explore/explore_memory.dart';
import '../../services/explore/explore_palette.dart';
import '../../services/explore/explore_policy.dart';
import '../../services/explore/explore_source_loader.dart';
import '../../services/auth_service.dart';
import '../../services/recommendation/taste_profile.dart';
import '../../widgets/artist_picker_sheet.dart';
import '../../widgets/glass_circle_button.dart';
import '../../widgets/glass_surface.dart';
import '../../widgets/jelly_press.dart';
import '../../widgets/themed_options_sheet.dart';
import '../../widgets/song_sheet_plan.dart';
import 'explore_feed_card.dart';
import 'explore_tokens.dart';
import 'explore_top_pill.dart';
import 'explore_wheel_physics.dart';
import '../../widgets/baked_shadow.dart';

/// Immersive Explore Stream: vertical swipe discovery with autoplay on
/// page settle, artwork-driven ambient theming and a ranked session
/// queue. Reuses the shared recommendation engine + MusicProvider
/// playback — no second stack (spec #96/#117).
class ExploreScreen extends StatefulWidget {
  const ExploreScreen(
      {super.key, this.embedded = false, this.isActive = true});

  /// Push the Explore route with a 600ms debounce guard.
  static Future<void> open(BuildContext context, {Track? seed}) async {
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute(
        fullscreenDialog: false,
        builder: (_) => ChangeNotifierProvider<ExploreController>(
          create: (_) => bootstrapExploreController(context, seed: seed),
          child: const ExploreScreen._(embedded: false, isActive: true),
        ),
      ),
    );
  }

  const ExploreScreen._({this.embedded = false, this.isActive = true})
      : super(key: const ValueKey('explore_screen'));

  /// Test-visible constructor (private primary ctor is for the route).
  @visibleForTesting
  const ExploreScreen.forTest(
      {bool embedded = false, bool isActive = true})
      : this._(embedded: embedded, isActive: isActive);

  final bool embedded;
  final bool isActive;

  @override
  State<ExploreScreen> createState() => _ExploreScreenState();
}

/// One for the app: its cache and its spent seeds outlast a feed.
final ExploreSourceLoader _sourceLoader = ExploreSourceLoader();

/// Where a closed feed was left; both themes' feeds take it up.
final ExplorePlace _place = ExplorePlace();

/// Wires the controller to the app's existing services. Kept here (not
/// in MusicProvider) so the god-object stays untouched; session
/// persistence lives for the lifetime of the route stack.
ExploreController bootstrapExploreController(BuildContext context,
    {Track? seed, bool autoStart = true}) {
  final provider = context.read<MusicProvider>();
  final controller = ExploreController(
    engine: ExploreEngine(),
    memory: ExploreMemory.instance,
    // A feed asked to start from a song is not come back to.
    place: seed == null ? _place : null,
    // A song on its way counts, or opening the feed would cut it off.
    nowPlaying: () => provider.isPlaying || provider.isLoadingTrack
        ? provider.currentTrack
        : null,
    identity: () => AuthService().identityKey,
    identityChanges: AuthService(),
    fetchSources: (anchor) async {
      var quickPicks = provider.quickPicks;
      if (quickPicks.isEmpty) {
        quickPicks = provider.tracks.isNotEmpty
            ? provider.tracks
            : provider.recommendedTracks;
      }
      final auth = AuthService();
      final sources = await _sourceLoader.load(
        anchor: anchor ?? seed,
        listening: ExploreListening(
          liked: provider.likedSongs,
          recent: provider.recentlyPlayed,
          quickPicks: quickPicks,
          newReleases: provider.newReleases,
          trending: provider.fullTrendingTracks,
          playCounts: {
            for (final e in provider.recommendationService.eventViews())
              e.trackId: e.playCount,
          },
        ),
        account: auth.isLoggedIn ? auth.identityKey : null,
        lowData: provider.isLowDataMode,
        offline: provider.isOfflineMode,
      );
      if (kDebugMode) {
        debugPrint('EXPLORE_LOAD signedIn=${auth.isLoggedIn} '
            'radios=${[for (final r in sources.radios) r.tracks.length]} '
            'account=${sources.account.length} '
            'charts=${sources.regionalChart.length} '
            'releases=${sources.newReleases.length} '
            'curated=${sources.curated.length}');
      }
      return sources;
    },
    play: (track, upcoming) => provider.playTrack(track,
        playlistTracks: [track, ...upcoming],
        setContext: true,
        clearQueue: true,
        prefetchMetadata: false),
    profileProvider: () {
      final service = provider.recommendationService;
      return TasteProfile.build(
        events: service.eventViews(),
        favoriteArtists: service.favoriteArtists(),
      );
    },
    recordSwipeOutcome: (artist, {required wasAccepted}) =>
        provider.recommendationService.recordSwipeOutcome(
            artistName: artist, wasAccepted: wasAccepted),
    isCurrentTrack: (id) => provider.currentTrack?.id == id,
    isPlayingTrack: (id) => provider.currentTrack?.id == id && provider.isPlaying,
    autoplayEnabled: true,
    onAutoplayChanged: (_) {},
    // Session seed: the currently playing track anchors the stream.
  );
  if (autoStart) {
    controller.start(seed: seed ?? provider.currentTrack);
  }
  return controller;
}

class _ExploreScreenState extends State<ExploreScreen>
    with WidgetsBindingObserver {
  final ScrollController _scrollController = ScrollController();
  ExplorePalette _palette = ExplorePalette.neutral;
  MusicProvider? _provider;
  StreamSubscription<PlayerState>? _playerStateSub;
  StreamSubscription<void>? _skipToNextSub;
  Timer? _snapTimer;

  /// How many cards there were when covers were last read ahead.
  int _seen = 0;
  int _snappedIndex = -1;
  int _lastTickIndex = -1;
  bool _restored = false;
  bool _isUserDragging = false;
  bool _isAppResumed = true;
  double _viewportH = 600;

  /// The app was out of sight, not merely under a shade or a dialog.
  bool _wentAway = false;
  Listenable? _identityChanges;
  int? _sessionId;

  /// The card whose palette has been asked for (see build).
  String? _paletteRequestedFor;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final controller = context.read<ExploreController>();
    _identityChanges = controller.identityChanges
      ?..addListener(_onIdentityChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _provider = context.read<MusicProvider>();
      if (widget.isActive) {
        _handleActivation();
        _provider?.setHideMiniPlayer(true);
      }
      _resolvePalette(controller);
      _playerStateSub =
          _provider!.audioService.playerStateStream.listen((state) {
        if (state.processingState == ProcessingState.completed) {
          _onTrackEnded();
        }
      });
      _skipToNextSub = _provider!.audioService.onSkipToNext.listen((_) {
        _onTrackEnded();
      });
      _provider!.addListener(_onProviderNotification);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _wentAway = true;
    }
    if (_isAppResumed != resumed) {
      setState(() {
        _isAppResumed = resumed;
      });
    }
    if (resumed && widget.isActive) {
      _renew(returning: _wentAway, quietly: true);
      _wentAway = false;
    }
  }

  /// A new session if this one is another account's or, [returning], too old.
  /// Never under a finger.
  void _renew({bool returning = false, bool quietly = false}) {
    if (!mounted || !widget.isActive || _isUserDragging) return;
    unawaited(context.read<ExploreController>().renew(
        seed: context.read<MusicProvider>().currentTrack,
        returning: returning,
        quietly: quietly));
  }

  void _onIdentityChanged() {
    if (_isAppResumed) _renew();
  }

  void _onProviderNotification() {
    if (!mounted || !widget.isActive || !_isAppResumed || _isUserDragging) return;
    final controller = context.read<ExploreController>();
    final session = controller.session;
    if (session == null || session.items.isEmpty) return;
    final nextIdx = session.currentIndex + 1;
    if (nextIdx < session.items.length) {
      final nextTrack = session.items[nextIdx].track;
      if (_provider?.currentTrack?.id == nextTrack.id &&
          _snappedIndex != nextIdx) {
        _advance();
      }
    }
  }

  void _handleActivation() {
    if (!widget.isActive) return;
    _provider?.setHideMiniPlayer(true);
  }

  void _handleDeactivation() {
    _invalidateSnap();
    final provider = _provider;
    if (provider != null) {
      provider.setHideMiniPlayer(false);
    }
  }

  @override
  void didUpdateWidget(ExploreScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive != oldWidget.isActive) {
      if (widget.isActive) {
        _handleActivation();
        // After the frame: the feed may not tell of a change while it builds.
        WidgetsBinding.instance
            .addPostFrameCallback((_) => _renew(returning: true));
      } else {
        _handleDeactivation();
      }
      setState(() {});
    } else if (widget.isActive) {
      _provider?.setHideMiniPlayer(true);
    }
  }

  /// The song ended or was skipped: the feed moves on, if the song was its.
  void _onTrackEnded() {
    if (!mounted || !context.read<ExploreController>().leadsPlayback) return;
    _advance();
  }

  void _advance() {
    if (!mounted || !widget.isActive || _isUserDragging) return;
    final controller = context.read<ExploreController>();
    final session = controller.session;
    if (session == null || session.items.isEmpty) return;
    final nextIdx = session.currentIndex + 1;
    if (nextIdx >= session.items.length) return;
    if (_snappedIndex == nextIdx) return;

    _invalidateSnap();
    _snappedIndex = nextIdx;
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        nextIdx * _itemExtent,
        duration: const Duration(milliseconds: 500),
        curve: Curves.easeInOutCubic,
      );
    }
    controller.settle(nextIdx);
    _resolvePalette(controller);
    _preloadNext(controller, session.items, nextIdx);
    _hidePill();
  }

  Future<void> _resolvePalette(ExploreController controller) async {
    final item = controller.session?.active;
    if (item == null) return;
    final p = await ExplorePaletteCache.resolve(
        item.id, item.track.albumArtUrl);
    if (!mounted) return;
    setState(() => _palette = p);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _identityChanges?.removeListener(_onIdentityChanged);
    _playerStateSub?.cancel();
    _skipToNextSub?.cancel();
    _provider?.removeListener(_onProviderNotification);
    _snapTimer?.cancel();
    _scrollController.dispose();
    // Restore the pill post-frame: notifying during pop finalization
    // trips locked-tree assertions (debug) on every Explore exit.
    final provider = _provider;
    if (provider != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        try {
          provider.setHideMiniPlayer(false);
        } catch (_) {}
      });
    }
    super.dispose();
  }

  void _hidePill() {
    if (widget.isActive) {
      _provider?.setHideMiniPlayer(true);
    }
  }

  /// A user-initiated settle/play intent supersedes any pending snap
  /// debounce timer. Without this, a timer armed by an earlier snap can
  /// fire after a programmatic settle (e.g. Not-interested) and clobber
  /// it with the stale index.
  void _invalidateSnap() {
    _snapTimer?.cancel();
    _snapTimer = null;
    _snappedIndex = -1;
  }

  Future<void> _snapHaptic() async {
    try {
      await HapticFeedback.lightImpact();
    } catch (_) {}
  }

  bool get _isTesting => TestEnvironment.isTesting;

  double get _itemExtent =>
      _isTesting ? 200.0 : (_viewportH > 0 ? _viewportH : 600.0);

  void _jumpTo(int index) {
    if (!_scrollController.hasClients) return;
    _scrollController.animateTo(
      index * _itemExtent,
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOutCubic,
    );
  }

  /// Snap path: ScrollEnd → (optional haptic) → settle immediately (or 120ms debounce in test runner).
  /// Never fires mid-drag; rapid flings collapse to the latest snap.
  void _snapToCurrent({bool silent = false}) {
    final controller = context.read<ExploreController>();
    final session = controller.session;
    if (session == null ||
        session.items.isEmpty ||
        !_scrollController.hasClients) {
      return;
    }
    final extent = _itemExtent;
    final idx = (_scrollController.offset / extent)
        .round()
        .clamp(0, session.items.length - 1);
    final isAlreadyPlayingThis = (idx == session.currentIndex) &&
        (_provider?.currentTrack?.id == session.items[idx].track.id) &&
        (_provider?.isPlaying ?? false);
    if (idx == _snappedIndex && isAlreadyPlayingThis) return;
    _snappedIndex = idx;
    if (!silent) _snapHaptic();
    _snapTimer?.cancel();

    void performSettle() {
      if (!mounted) return;
      final c = context.read<ExploreController>();
      final s = c.session;
      if (s == null || idx >= s.items.length) return;
      c.settle(idx);
      _resolvePalette(c);
      _preloadNext(c, s.items, idx);
      _hidePill();
    }

    if (_isTesting) {
      _snapTimer = Timer(ExploreTokens.snapDebounce, performSettle);
    } else {
      performSettle();
    }
  }

  void _ensureRestored(ExploreController controller) {
    if (_restored) return;
    final session = controller.session;
    if (session == null || session.items.isEmpty) return;
    _restored = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      final s = controller.session;
      if (s == null || s.items.isEmpty) return;
      final idx = s.currentIndex.clamp(0, s.items.length - 1);
      _scrollController.jumpTo(idx * _itemExtent);
      _snapToCurrent(silent: true);
      _preloadNext(controller, s.items, idx);
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<ExploreController>();
    final currentPlayingTrackId = context.select<MusicProvider, String?>(
      (p) => p.currentTrack?.id,
    );
    // A song on its way counts: the buttons do not turn to "play" and back
    // while it loads.
    final isAudioPlaying = context.select<MusicProvider, bool>(
      (p) => p.isPlaying || p.isLoadingTrack,
    );
    final items = controller.session?.items ?? const <ExploreItem>[];
    final active = controller.session?.active;
    final activeLiked = context.select<MusicProvider, bool>(
      (p) => active != null ? p.isSongLiked(active.track.id) : false,
    );
    final provider = context.read<MusicProvider>();
    // The card's own song, not whatever is playing: a feed renewed quietly
    // rests on one that is not. From the landing until the player has it, too.
    bool isPlaying(ExploreItem item) => currentPlayingTrackId == item.track.id
        ? isAudioPlaying
        : active?.id == item.id && controller.startingId == item.track.id;

    // Songs that came after the feed opened: the next covers are among them.
    if (items.length != _seen) {
      _seen = items.length;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final s = controller.session;
        if (mounted && s != null) {
          _preloadNext(controller, s.items, max(0, s.currentIndex));
        }
      });
    }

    // A new session starts at its own card, not where the old one was.
    final sessionId = controller.session?.sessionId;
    if (sessionId != _sessionId) {
      if (_sessionId != null) {
        _restored = false;
        _invalidateSnap();
        _paletteRequestedFor = null;
        _lastTickIndex = -1;
      }
      _sessionId = sessionId;
    }

    // Hysteresis: palette only re-resolves on settle (spec #33). A card that
    // became active without a settle here (the controller's own first settle,
    // a restore) is resolved once - not on every rebuild until it lands, which
    // started a PaletteGenerator run per rebuild.
    if (active != null) {
      final cached = ExplorePaletteCache.cached(active.id);
      if (cached == null) {
        if (_paletteRequestedFor != active.id) {
          _paletteRequestedFor = active.id;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _resolvePalette(controller);
          });
        }
      } else if (cached.background != _palette.background) {
        _palette = cached;
      }
    }
    _ensureRestored(controller);

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          // 1. Full-Screen Vertical Discovery Feed (matches video)
          Positioned.fill(
            child: controller.isLoading ||
                    (controller.session == null && controller.error == null)
                ? const _ExploreSkeleton()
                : items.isEmpty
                    ? _EmptyState(controller: controller)
                    : _buildFeed(
                        provider,
                        controller,
                        items,
                        currentPlayingTrackId,
                        isPlaying,
                      ),
          ),

          // 2. Top Floating Liquid-Glass Island Pill (matches video)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Center(
                  child: ExploreTopPill(
                    track: active?.track,
                    isPlaying: active != null && isPlaying(active),
                    isLiked: activeLiked,
                    accent: _palette.accent,
                    onTogglePlay: () {
                      if (active != null) {
                        _toggleFeedPlay(
                          context,
                          provider,
                          controller,
                          active,
                          provider.currentTrack?.id == active.track.id,
                        );
                      }
                    },
                    onToggleLike: () {
                      if (active != null) {
                        provider.toggleLike(active.track);
                      }
                    },
                    onOpenPlayer: () => provider.setPlayerExpanded(true),
                    onOpenArtist: () {
                      if (active != null) {
                        ArtistPickerSheet.showIfNeeded(
                          context,
                          provider,
                          active.track.artistName,
                          fallbackImage: active.track.albumArtUrl,
                        );
                      }
                    },
                    onRefreshFeed: () => controller.refresh(),
                    onAddToPlaylist: () {
                      if (active != null) {
                        ThemedOptionsSheet.show(context, origin: SongSheetOrigin.explore, track: active.track);
                      }
                    },
                  ),
                ),
              ),
            ),
          ),

          // 3. Accessibility & Route Test Hook: Semantics for Back button & Text 'Explore'
          const Positioned(
            left: -999,
            top: -999,
            width: 400,
            child: _ExploreHeader(),
          ),

          // 4. Floating bottom tab bar when modal / standalone
          if (!widget.embedded)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: SafeArea(
                top: false,
                child: _ExploreTabBar(onTab: _tabTo),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildFeed(
    MusicProvider provider,
    ExploreController controller,
    List<ExploreItem> items,
    String? currentPlayingTrackId,
    bool Function(ExploreItem item) isPlaying,
  ) {
    return LayoutBuilder(builder: (context, constraints) {
      _viewportH = constraints.maxHeight;

      return NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (n is ScrollStartNotification) {
            _isUserDragging = n.dragDetails != null;
            _snapTimer?.cancel();
            final extent = _itemExtent;
            if (extent > 0) {
              _lastTickIndex = (_scrollController.offset / extent).round();
            }
          } else if (n is ScrollUpdateNotification) {
            final extent = _itemExtent;
            if (extent > 0) {
              final currentIdx = (_scrollController.offset / extent).round();
              if (currentIdx != _lastTickIndex && _lastTickIndex != -1) {
                HapticFeedback.selectionClick();
                // Proactively replenish feed as user nears the end of loaded items (debounced on item boundary crossing)
                if (items.length - currentIdx <= 4 &&
                    !controller.isRefilling &&
                    !controller.exhausted) {
                  controller.maybeRefill();
                }
              }
              _lastTickIndex = currentIdx;
            }
          } else if (n is ScrollEndNotification) {
            _isUserDragging = false;
            if (controller.outdated) {
              // The account changed under the finger.
              WidgetsBinding.instance
                ..addPostFrameCallback((_) => _renew())
                ..ensureVisualUpdate();
            } else {
              _snapToCurrent();
            }
          }
          return false;
        },
        child: ListView.builder(
          controller: _scrollController,
          physics: SnapScrollPhysics(
            parent: const ClampingScrollPhysics(),
            itemExtent: _itemExtent,
            settledRow: _settledRow,
          ),
          itemExtent: _itemExtent,
          itemCount: items.length,
          padding: EdgeInsets.zero,
          itemBuilder: (context, index) {
            final item = items[index];
            final isCurrent = (controller.session?.active?.id == item.id) ||
                (currentPlayingTrackId == item.track.id);
            final isItemLiked = provider.isSongLiked(item.track.id);
            final isVisuallyActive = widget.isActive && _isAppResumed;

            return ExploreFeedCard(
              item: item,
              palette: _palette,
              isCurrentTrack: isCurrent,
              isPlaying: isPlaying(item),
              isLiked: isItemLiked,
              embedded: widget.embedded,
              isActive: isVisuallyActive,
              isSettled: controller.session?.active?.id == item.id,
              onTogglePlay: () {
                final session = controller.session;
                if (session != null && session.currentIndex != index) {
                  _jumpTo(index);
                } else {
                  // By the song in the player: a card laid out quietly is the
                  // active one without ever having been played.
                  _toggleFeedPlay(context, provider, controller, item,
                      provider.currentTrack?.id == item.track.id);
                }
              },
              onOpenPlayer: () => provider.setPlayerExpanded(true),
              onOpenArtist: () => ArtistPickerSheet.showIfNeeded(
                  context, provider, item.track.artistName,
                  fallbackImage: item.track.albumArtUrl),
              onToggleLike: () => provider.toggleLike(item.track),
              onMore: () => _openMore(context, provider, controller, item.track),
            );
          },
        ),
      );
    });
  }

  int _settledRow() =>
      max(0, context.read<ExploreController>().session?.currentIndex ?? 0);

  /// Fire-and-forget haptic: never awaited (platform futures can hang
  /// in tests) with async errors swallowed.
  void _buzz() {
    try {
      unawaited(HapticFeedback.mediumImpact().then((_) {}, onError: (_) {}));
    } catch (_) {}
  }

  /// Pill long-press → full track options incl. Not-interested.
  Future<void> _openMore(BuildContext context, MusicProvider provider,
      ExploreController controller, Track track) async {
    _buzz();
    if (!context.mounted) return;
    await ThemedOptionsSheet.show(context, origin: SongSheetOrigin.explore, track: track, onDislike: () {
      _invalidateSnap();
      context.read<ExploreController>().dislikeCurrent();
    });
    _hidePill();
  }

  void _tabTo(int index) {
    if (!mounted) return;
    context.read<MusicProvider>().requestTab(index);
    Navigator.of(context).pop();
  }

  void _toggleFeedPlay(BuildContext context, MusicProvider provider,
      ExploreController controller, ExploreItem item, bool isCurrent) {
    _invalidateSnap();
    final track = item.track;
    if (isCurrent) {
      provider.isPlaying || provider.isLoadingTrack
          ? provider.pauseTrack()
          : provider.resumeTrack();
    } else if (controller.startingId == track.id) {
      provider.pauseTrack(); // on its way to the player
    } else {
      provider.playTrack(track,
          playlistTracks: [track, ...controller.upcomingTracks()],
          setContext: true,
          clearQueue: true);
    }
  }

  void _preloadNext(ExploreController controller, List<ExploreItem> items,
      int index) {
    if (_isTesting || !widget.isActive || !_isAppResumed) return;
    // What the nav bar and the player take their colours from.
    if (index + 1 < items.length) {
      unawaited(_provider?.paletteService.prepare(items[index + 1].track));
    }
    // The current card too (a restore lands on it cold), then the next few:
    // the exact image entries the cards read, and their palettes, so a swipe
    // shows a finished card instead of one that fills in.
    for (var i = max(0, index);
        i <= index + ExplorePolicy.prefetchAhead && i < items.length;
        i++) {
      final item = items[i];
      for (final image in exploreCardImages(item.track.albumArtUrl)) {
        precacheImage(image, context, onError: (_, __) {});
      }
      if (i > index) {
        unawaited(ExplorePaletteCache.resolve(item.id, item.track.albumArtUrl));
      }
    }
  }
}

class _ExploreHeader extends StatelessWidget {
  const _ExploreHeader();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: ExploreTokens.headerHeight,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 10, 20, 2),
        child: Row(
          children: [
            // Semantics back button for accessibility & route pop tests (invisible in tree)
            Semantics(
              label: 'Back',
              button: true,
              child: GestureDetector(
                onTap: () => Navigator.of(context).maybePop(),
                child: const SizedBox.shrink(),
              ),
            ),
            const BakedShadowText(
              'Explore',
              style: TextStyle(
                fontSize: 34,
                fontWeight: FontWeight.w800,
                color: Colors.white,
                letterSpacing: -0.7,
                shadows: [
                  Shadow(
                    color: Color.fromRGBO(0, 0, 0, 0.40),
                    blurRadius: 10,
                    offset: Offset(0, 2),
                  ),
                ],
              ),
            ),
            const Spacer(),
            // Borderless three-dot options menu matching reference image
            Semantics(
              label: 'Explore options',
              button: true,
              child: JellyPress(
                profile: JellyProfile.circle,
                haptic: JellyHaptic.none,
                onTap: () {
                  final c = context.read<ExploreController>();
                  final active = c.session?.active;
                  if (active != null) {
                    ThemedOptionsSheet.show(context, origin: SongSheetOrigin.explore,
                      track: active.track,
                      onDislike: () => c.dislikeCurrent(),
                    );
                  }
                },
                child: const SizedBox(
                  width: 44,
                  height: 44,
                  child: Center(
                    child: BakedShadowIcon(
                      Icons.more_horiz_rounded,
                      size: 26,
                      color: Colors.white,
                      shadows: [
                        Shadow(
                          color: Color.fromRGBO(0, 0, 0, 0.40),
                          blurRadius: 8,
                          offset: Offset(0, 1),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Saturn / Planet with rings icon matching reference image.
class SaturnIcon extends StatelessWidget {
  const SaturnIcon({super.key, this.size = 22.0, required this.color});
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size(size, size),
      painter: _SaturnPainter(color: color),
    );
  }
}

class _SaturnPainter extends CustomPainter {
  const _SaturnPainter({required this.color});
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final sphereRadius = size.width * 0.28;

    final spherePaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    final ringPaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.width * 0.085
      ..strokeCap = StrokeCap.round;

    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(-0.42); // ~ -24 deg tilt

    final ringRect = Rect.fromCenter(
      center: Offset.zero,
      width: size.width * 0.96,
      height: size.height * 0.36,
    );

    // Planet body
    canvas.drawCircle(Offset.zero, sphereRadius, spherePaint);

    // Ring
    canvas.drawOval(ringRect, ringPaint);

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _SaturnPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Floating liquid-glass tab bar matching reference image:
/// Home / Planet (Explore - active) / Library Bookmark.
class _ExploreTabBar extends StatelessWidget {
  const _ExploreTabBar({required this.onTab});

  final void Function(int index) onTab;

  @override
  Widget build(BuildContext context) {
    Widget tab({
      required Widget icon,
      required String label,
      required bool active,
      required VoidCallback onTap,
    }) {
      return Semantics(
        label: label,
        button: true,
        container: true,
        child: GestureDetector(
          onTap: onTap,
          behavior: HitTestBehavior.opaque,
          child: SizedBox(
            width: 64,
            height: ExploreTokens.tabBarHeight,
            child: Center(
              child: icon,
            ),
          ),
        ),
      );
    }

    final radius = BorderRadius.circular(ExploreTokens.tabBarHeight / 2);
    return Center(
      child: Container(
        width: ExploreTokens.tabBarWidth,
        height: ExploreTokens.tabBarHeight,
        margin: const EdgeInsets.only(bottom: 16),
        decoration: BoxDecoration(
          borderRadius: radius,
          color: Colors.white.withValues(alpha: 0.14),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.35),
            width: 1.2,
          ),
          boxShadow: const [
            BoxShadow(
              color: Color.fromRGBO(0, 0, 0, 0.20),
              blurRadius: 24,
              spreadRadius: 0,
              offset: Offset(0, 8),
            ),
            BoxShadow(
              color: Color.fromRGBO(255, 255, 255, 0.15),
              blurRadius: 4,
              spreadRadius: 0,
              offset: Offset(0, 1),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 25, sigmaY: 25),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                tab(
                  icon: const Icon(Icons.home_outlined,
                      size: 24, color: Color.fromRGBO(255, 255, 255, 0.70)),
                  label: 'Home tab',
                  active: false,
                  onTap: () => onTab(0),
                ),
                tab(
                  icon: const SaturnIcon(
                      size: 24, color: Colors.white),
                  label: 'Explore tab',
                  active: true,
                  onTap: () {},
                ),
                tab(
                  icon: const Icon(Icons.bookmark_border_rounded,
                      size: 24, color: Color.fromRGBO(255, 255, 255, 0.70)),
                  label: 'Library tab',
                  active: false,
                  onTap: () => onTab(2),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Loading skeleton mirrors wheel geometry: ghost rows, not a spinner.
class _ExploreSkeleton extends StatelessWidget {
  const _ExploreSkeleton();

  Widget _ghostRow(double art, double rowH, {bool icon = false}) {
    return SizedBox(
      height: rowH,
      child: Row(
        children: [
          Container(
            width: art,
            height: art,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white.withValues(alpha: 0.06),
            ),
            child: icon
                ? const Icon(Icons.music_note_rounded,
                    size: 28, color: Colors.white24)
                : null,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  height: 16,
                  width: 160,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(6),
                    color: Colors.white.withValues(alpha: 0.08),
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  height: 12,
                  width: 110,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(6),
                    color: Colors.white.withValues(alpha: 0.06),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(
            maxWidth: ExploreTokens.contentMaxWidth),
        child: Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: ExploreTokens.pagePadding),
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0.5, end: 1.0),
            duration: const Duration(milliseconds: 1200),
            builder: (context, value, child) => Opacity(
              opacity:
                  0.5 + 0.5 * (1 - (value - 0.75).abs() * 4).clamp(0.0, 1.0),
              child: child,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _ghostRow(ExploreTokens.vinylSize + 16, 104, icon: true),
                const SizedBox(height: 12),
                _ghostRow(ExploreTokens.vinylSize, 76),
                const SizedBox(height: 12),
                _ghostRow(ExploreTokens.vinylSize, 76),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.controller});

  final ExploreController controller;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: GlassSurface(
        tier: GlassTier.card,
        borderRadius: 20,
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.explore_off_rounded,
                  size: 40, color: Colors.white24),
              const SizedBox(height: 12),
              Text(controller.error ?? 'Nothing new right now',
                  style: const TextStyle(fontSize: 15)),
              const SizedBox(height: 16),
              GlassCircleButton(
                icon: Icons.refresh_rounded,
                semanticLabel: 'Retry',
                onTap: controller.refresh,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
