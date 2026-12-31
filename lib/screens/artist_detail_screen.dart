import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lgw;
import '../theme/app_font.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../models/bitchord_page_models.dart';
import '../models/track.dart';
import '../presentation/detail/artist_art_view.dart';
import '../presentation/detail/artist_page.dart';
import '../presentation/detail/detail_hero_photo.dart';
import '../widgets/picture_flight.dart';
import '../presentation/detail/detail_load_error.dart';
import '../presentation/detail/detail_motion.dart';
import '../presentation/detail/detail_page_loader.dart';
import '../presentation/detail/detail_palette.dart';
import '../presentation/detail/fitted_name.dart';
import '../presentation/detail/pending_play.dart';
import '../providers/music_provider.dart';
import '../design/tokens/motion.dart';
import '../services/auth_service.dart';
import '../widgets/account_button.dart';
import 'account_screen.dart';
import 'account_switcher_sheet.dart';
import 'login_screen.dart';
import '../utils/artwork_palette_resolver.dart';
import '../widgets/bitchord_detail/bitchord_detail.dart';
import '../widgets/baked_shadow.dart';

/// Aspect ratio for artist hero photography matching BitChord ARTIST_PHOTO_RATIO in DetailScreen.kt
const double _kArtistPhotoRatio = 0.95;

/// BitChord 1:1 Parity Artist Detail Screen (Screenshots 4, 5, 6, 7, 8)
class ArtistDetailScreen extends StatefulWidget {
  final String artistId;
  final String artistName;
  final String? artistImage;
  final bool searchByName;

  /// A picture to fall back on when the page finds no photo of the artist - the
  /// cover of the song the listener came from. Artists reached by NAME (Now
  /// Playing, Explore) arrive with no image, and the lookup can fail or return
  /// nothing; a blank hero is worse than the song's own cover.
  final String? fallbackImage;

  const ArtistDetailScreen({
    super.key,
    required this.artistId,
    required this.artistName,
    this.artistImage,
    this.searchByName = false,
    this.fallbackImage,
  });

  @override
  State<ArtistDetailScreen> createState() => _ArtistDetailScreenState();
}

class _ArtistDetailScreenState extends State<ArtistDetailScreen> with TickerProviderStateMixin {
  bool _isLoading = true;

  /// Why there is no page: null while there is one, or one is on its way.
  ArtistFailure? _failure;

  String _resolvedArtistName = '';
  String? _resolvedArtistImage;
  String? _subscriberCountText;
  String? _monthlyListenerCount;
  String? _description;

  List<Track> _topSongs = [];
  List<DetailShelf> _shelves = [];

  /// The YouTube channel behind the page, for Share.
  String? _channelId;

  /// Apple's photo and name logo, once they are ready to draw.
  ArtistHeaderArt? _art;
  int _artAsk = 0;

  /// Top songs shown: BitChord's page lists 20 at most.
  static const int _topSongsCap = 20;

  /// The first item of the first Albums / Singles shelf: YouTube Music orders
  /// those newest first.
  ({DetailShelfItem item, String kind})? get _latestRelease {
    for (final shelf in _shelves) {
      final t = shelf.title.toLowerCase();
      final isReleases = t.contains('album') || t.contains('single') || t.contains(' ep');
      if (!isReleases || shelf.items.isEmpty) continue;
      final item = shelf.items.first;
      if (item.type == 'artist' || item.type == 'playlist') continue;
      final kind = item.type == 'single' || t.startsWith('single') ? 'Single' : 'Album';
      return (item: item, kind: kind);
    }
    return null;
  }

  /// "Single · 2023": the kind, and the year when the card's subtitle has one.
  static String _releaseEyebrow(String kind, String subtitle) {
    final year = RegExp(r'\b(19|20)\d{2}\b').firstMatch(subtitle)?.group(0);
    return year == null ? kind : '$kind · $year';
  }

  void _share() {
    final id = _channelId;
    final text = id != null
        ? '$_resolvedArtistName on YouTube Music\nhttps://music.youtube.com/channel/$id'
        : '$_resolvedArtistName on YouTube Music';
    SharePlus.instance.share(ShareParams(text: text));
  }

  // Isolated scroll controller for 120 FPS sliver interpolation
  final ScrollController _scrollController = ScrollController();

  final RouteEntrance _entrance = RouteEntrance();
  late final DetailPalette _palette = DetailPalette(_entrance);

  /// The colours as painted, easing towards those of [_palette].
  late final DetailPaletteFade _colours;
  late final DetailPageLoader<ArtistPage> _loader = DetailPageLoader<ArtistPage>(
    entrance: _entrance,
    request: _request,
    apply: _apply,
    fail: _fail,
  );
  late final ReconnectListener _reconnect;

  /// Play or Shuffle pressed while the songs were on their way.
  final PendingPlay _pending = PendingPlay();

  /// The skeleton's hand-over to the content, once for the page.
  late final AnimationController _reveal =
      AnimationController(vsync: this, duration: Motion.entrance, value: 1);
  bool _revealed = false;

  /// One skeleton, carried from the wait into the hand-over.
  final GlobalKey _skeletonKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _resolvedArtistName = widget.artistName;
    _resolvedArtistImage = widget.artistImage;
    _palette.show(widget.artistImage);
    _colours = DetailPaletteFade(_palette, this);
    _palette.built(_onPalette);
    _reconnect = ReconnectListener(context.read<MusicProvider>(), _onReconnect);
    _loader.load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _entrance.attach(context);
    _colours.still = MediaQuery.disableAnimationsOf(context);
  }

  @override
  void dispose() {
    _loader.dispose();
    _reconnect.dispose();
    _colours.dispose();
    _palette.dispose();
    _entrance.dispose();
    _reveal.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _onPalette() {
    if (mounted) setState(() {});
  }

  Future<ArtistPage> _request() => loadArtistPage(
        context.read<MusicProvider>(),
        artistId: widget.artistId,
        artistName: widget.artistName,
        artistImage: widget.artistImage,
        searchByName: widget.searchByName,
      );

  void _apply(ArtistPage page) {
    if (!mounted) return;
    var image = page.image;
    // No photo of the artist was found: the song's cover rather than a blank
    // header, and the page takes its colours.
    if (image == null || image.isEmpty) image = widget.fallbackImage;
    // Only over a skeleton that was seen: an answer that beat the page in needs
    // no entrance of its own.
    final handOver = page.failure == null &&
        !_revealed &&
        _entrance.arrived &&
        !MediaQuery.disableAnimationsOf(context);
    if (page.failure == null) _revealed = true;
    if (handOver) _reveal.value = 0;
    setState(() {
      _resolvedArtistName = page.name ?? _resolvedArtistName;
      if (image != null && image.isNotEmpty) _resolvedArtistImage = image;
      _channelId = page.channelId;
      _subscriberCountText = page.subscriberCountText;
      _monthlyListenerCount = page.monthlyListenerCount;
      _description = page.description;
      _topSongs = page.topSongs;
      _shelves = page.shelves;
      _failure = page.failure;
      _isLoading = false;
    });
    // Apple's colours are on screen already: YouTube's picture is under them.
    if (_art?.photoUrl == null) _palette.show(_resolvedArtistImage);
    _loadArt(page);
    if (handOver) {
      // The clock starts once the rows have been laid out: building them can be
      // a slow frame, and that must not eat their arrival.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _reveal.forward();
      });
    }
    final asked = _pending.take(context.read<MusicProvider>());
    if (asked != null && _topSongs.isNotEmpty) _play(asked);
  }

  /// Asked for once the page is up, which never waits for it.
  Future<void> _loadArt(ArtistPage page) async {
    final ask = ++_artAsk;
    final media = MediaQuery.of(context);
    final pixels = (math.max(media.size.width, _heroHeight(media)) *
            media.devicePixelRatio)
        .round();
    final art = await loadArtistHeaderArt(
      context.read<MusicProvider>(),
      page,
      _resolvedArtistName,
      photoPixels: pixels,
      darkPage: true,
    );
    if (art == null || !mounted || ask != _artAsk) return;
    // The colours first, so that picture and colours change together.
    final url = art.photoUrl;
    if (url != null) await ArtworkPaletteResolver.resolve(url);
    await _entrance.done;
    if (!mounted || ask != _artAsk) return;
    setState(() => _art = art);
    _palette.show(url);
    if (art.background case final color?) _palette.seed(color);
  }

  static double _heroHeight(MediaQueryData media) =>
      (media.size.width / _kArtistPhotoRatio)
          .clamp(media.padding.top + 56 + 290, 620.0);

  /// Play and Shuffle: at once when the songs are here, else when they land.
  void _play(DetailPlay play) {
    final provider = context.read<MusicProvider>();
    if (_isLoading) {
      setState(() => _pending.remember(play, provider));
    } else if (_topSongs.isEmpty) {
      _toast('Nothing to play yet');
    } else {
      final songs = play == DetailPlay.shuffled ? (List<Track>.from(_topSongs)..shuffle()) : _topSongs;
      provider.playTrackList(songs, initialIndex: 0);
    }
  }

  void _fail(Object error) => _apply(const ArtistPage(failure: ArtistFailure.failed));

  void _retry() {
    _artAsk++;
    setState(() {
      _art = null;
      _failure = null;
      _isLoading = true;
    });
    _loader.load();
  }

  void _onReconnect() {
    if (mounted && _failure != null) _retry();
  }

  // ── Actions ────────────────────────────────────────────────────────────────

  void _toast(String message) =>
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(message)));

  List<Track> get _shownSongs =>
      _topSongs.length > _topSongsCap ? _topSongs.sublist(0, _topSongsCap) : _topSongs;

  void _playNextAll() {
    final songs = _shownSongs;
    if (songs.isEmpty) return;
    final mp = context.read<MusicProvider>();
    // playNext inserts at the front, so go backwards to keep the order.
    for (final t in songs.reversed) {
      mp.playNext(t);
    }
    _toast('Playing next: ${songs.length} songs');
  }

  void _queueAll() {
    final songs = _shownSongs;
    if (songs.isEmpty) return;
    context.read<MusicProvider>().addListToQueue(songs);
    _toast('Added ${songs.length} songs to the queue');
  }

  Future<void> _saveAsPlaylist() async {
    final songs = _shownSongs;
    if (songs.isEmpty) return;
    final name = '$_resolvedArtistName: top songs';
    final pl = await context.read<MusicProvider>().createPlaylistWith(
          name: name,
          tracks: songs,
          imageUrl: _resolvedArtistImage,
        );
    if (!mounted) return;
    _toast(pl == null ? "Couldn't save the playlist" : 'Saved "$name" to your playlists');
  }

  void _onDownloadTap(ReleaseDownloadState state) {
    switch (state) {
      case ReleaseDownloadState.downloading:
        _toast('Downloading their top songs…');
        return;
      case ReleaseDownloadState.done:
        _toast('Every top song is downloaded');
        return;
      case ReleaseDownloadState.none:
      case ReleaseDownloadState.partial:
        final mp = context.read<MusicProvider>();
        final missing = _shownSongs
            .where((t) => t.source != 'local' && !mp.isTrackDownloadedSync(t.id))
            .toList();
        if (missing.isEmpty) return;
        mp.downloadTracks(missing);
        _toast('Downloading ${missing.length} ${missing.length == 1 ? 'song' : 'songs'}');
    }
  }

  /// Signed in: the account switcher. Signed out: straight to signing in, by
  /// the same door as Settings.
  void _openAccount(AuthService? auth) {
    if (auth == null) {
      LoginScreen.open(context);
    } else if (auth.isLoggedIn) {
      AccountSwitcherSheet.show(context);
    } else {
      AccountScreen.open(context);
    }
  }

  List<Widget> _moreItems(ReleaseDownloadState dl) => [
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
          title: 'Save top songs as playlist',
          icon: const Icon(Icons.library_add_rounded),
          onTap: _saveAsPlaylist,
        ),
        lgw.GlassMenuItem(
          title: dl == ReleaseDownloadState.done ? 'Top songs downloaded' : 'Download top songs',
          icon: Icon(dl == ReleaseDownloadState.done ? Icons.download_done_rounded : Icons.download_rounded),
          onTap: () => _onDownloadTap(dl),
        ),
        const lgw.GlassMenuDivider(),
        lgw.GlassMenuItem(
          title: 'Share',
          icon: const Icon(Icons.ios_share_rounded),
          onTap: _share,
        ),
      ];

  // ── Build ──────────────────────────────────────────────────────────────────

  Widget _skeleton() =>
      BitchordTracklistSkeleton(key: _skeletonKey, itemCount: 8, hasLeadingThumb: true);

  // Faces sit in the upper third of a portrait: crop the foot, not the head.
  static const Alignment _crop = Alignment(0, -0.6);

  Widget _photo(Size box) {
    final apple = _art?.photo;
    return Stack(
      fit: StackFit.expand,
      children: [
        DetailHeroPhoto(
          box: box,
          crop: true,
          tapped: widget.artistImage,
          url: _resolvedArtistImage,
          // The upgraded link, then the one the source gave, then - only if the
          // page has nothing else - the song's cover, then the plain colour.
          fallbackUrl: widget.fallbackImage,
          alignment: _crop,
        ),
        // Apple's, coming in over it.
        if (apple != null)
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: Motion.resolve(context, Motion.emphasized),
            // Not the picture's own opacity: that repaints only by itself
            // while it is one and the same animation.
            builder: (context, t, child) => Opacity(opacity: t, child: child),
            child: Image(
              key: const ValueKey('artist_art_photo'),
              image: apple,
              fit: BoxFit.cover,
              alignment: _crop,
              gaplessPlayback: true,
              excludeFromSemantics: true,
            ),
          ),
      ],
    );
  }

  /// The artist's own logo where there is one, else large lettering.
  Widget _nameBlock() {
    final logo = _art?.logo;
    final aspect = _art?.logoAspect ?? 1;
    return Semantics(
      container: true,
      header: true,
      label: _resolvedArtistName,
      child: ExcludeSemantics(
        child: LayoutBuilder(builder: (context, box) {
          final styles = [
            for (final size in const [48.0, 44.0, 38.0, 32.0])
              AppFont.style(
                color: Colors.white,
                fontSize: size,
                fontWeight: FontWeight.w800,
                letterSpacing: -1.0,
                height: 1.05,
                shadows: const [
                  Shadow(color: Color(0x66000000), blurRadius: 16)
                ],
              ),
          ];
          // One line while one will do at today's size or more: a second
          // line climbs up the face. Two after that.
          final name = _resolvedArtistName;
          final style = fittedNameStyle(
                  context, name, box.maxWidth, styles.sublist(0, 3),
                  lines: 1) ??
              fittedNameStyle(
                  context, name, box.maxWidth, styles.sublist(2)) ??
              styles.last;
          final lettering = BakedShadowText(
            _resolvedArtistName,
            key: const ValueKey('artist_name'),
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: style,
          );
          if (logo == null) return lettering;
          final height = artistLogoHeight(aspect, box.maxWidth);
          return TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: Motion.resolve(context, Motion.emphasized),
            builder: (context, t, _) => Stack(
              alignment: Alignment.bottomCenter,
              children: [
                if (t < 1) Opacity(opacity: 1 - t, child: lettering),
                Opacity(
                  opacity: t,
                  child: Image(
                    key: const ValueKey('artist_logo'),
                    image: logo,
                    width: height * aspect,
                    height: height,
                    fit: BoxFit.contain,
                    color: _art!.logoInLight ? Colors.white : null,
                    gaplessPlayback: true,
                    excludeFromSemantics: true,
                  ),
                ),
              ],
            ),
          );
        }),
      ),
    );
  }

  /// "239M monthly listeners" from YouTube's "239M monthly audience".
  String? get _listenersCaption {
    final raw = _monthlyListenerCount?.trim();
    if (raw == null || raw.isEmpty) return null;
    return '${raw.split(' ').first} monthly listeners';
  }

  Widget _titleBlock({
    required ArtworkPalette pal,
    required MusicProvider musicProvider,
  }) {
    final accent = pal.accent;
    final caption = _listenersCaption;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: _nameBlock(),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
            child: DetailLateLine(
              text: caption,
              textKey: const ValueKey('artist_listeners'),
              style: AppFont.style(
                color: Colors.white.withValues(alpha: 0.72),
                fontSize: 14.5,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(height: 14),
          // There from the first frame, so the name never moves. A page that
          // turns out to have no songs keeps the room and hides the buttons.
          Visibility(
            visible: _isLoading || _failure != null || _topSongs.isNotEmpty,
            maintainSize: true,
            maintainAnimation: true,
            maintainState: true,
            child: DetailGlassScope(
              accent: accent,
              child: Padding(
                // Room for the press to inflate without being clipped.
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    DetailGlassCircle(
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
                    const SizedBox(width: 26),
                    DetailBusyRing(
                      busy: _pending.asked == DetailPlay.inOrder,
                      color: accent,
                      child: DetailGlassPill.disc(
                        label: _pending.asked == DetailPlay.inOrder ? 'Starting…' : 'Play',
                        onTap: () => _play(DetailPlay.inOrder),
                      ),
                    ),
                    const SizedBox(width: 26),
                    Selector<MusicProvider, ReleaseDownloadState>(
                      selector: (_, mp) => releaseDownloadStateFor(mp, _shownSongs),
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
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _errorView(MusicProvider musicProvider, Color accent) {
    final offline = musicProvider.isOfflineMode;
    final (icon, title, message) = switch (_failure) {
      _ when offline => (Icons.wifi_off_rounded, "You're offline.", 'This page loads when you are back online.'),
      ArtistFailure.notFound => (
          Icons.person_off_rounded,
          'Could not find artist: ${widget.artistName}',
          'No page matches that name.'
        ),
      ArtistFailure.empty => (Icons.music_off_rounded, 'Nothing here yet', 'The artist page came back empty.'),
      _ => (Icons.error_outline_rounded, "Couldn't load this artist", 'Check your connection and try again.'),
    };
    return DetailLoadError(
      icon: icon,
      title: title,
      message: message,
      accent: accent,
      onRetry: _retry,
    );
  }

  @override
  Widget build(BuildContext context) {
    final musicProvider = Provider.of<MusicProvider>(context, listen: false);
    final artPalette = _palette.value;
    final accentColor = artPalette.accent;

    // The signed-in picture for the capsule. Absent in isolated tests.
    AuthService? auth;
    try {
      auth = context.watch<AuthService>();
    } catch (_) {
      auth = null;
    }

    final media = MediaQuery.of(context);
    // FULL BLEED, ONE SURFACE: the portrait is the page's header and dissolves
    // into the page colour (ImmersiveHeader). Tall enough that name, caption
    // and the action row always sit over the fade.
    final heroH = _heroHeight(media);
    final dl = releaseDownloadStateFor(musicProvider, _shownSongs);
    final flight = PictureFlightScope.maybeOf(context);

    return Scaffold(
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
            slivers: [
              SliverToBoxAdapter(
                child: ImmersiveHeader(
                  height: heroH,
                  washColor: artPalette.wash,
                  palette: _colours,
                  scrollController: _scrollController,
                  photo: PictureTarget(
                    alignment: _crop,
                    another: _art?.photo,
                    child: _photo(Size(media.size.width, heroH)),
                  ),
                  // A logo gets as much more shade as its picture asks for.
                  titleScrim: _art?.logo == null
                      ? 0.2
                      : _art!.logoShade,
                  child: PictureStage(
                    index: kStageTitle,
                    child: _titleBlock(pal: artPalette, musicProvider: musicProvider),
                  ),
                ),
              ),

              ...PictureStage.slivers(context, [

              if (_isLoading)
                SliverToBoxAdapter(child: _skeleton())
              else if (_failure != null && _topSongs.isEmpty && _shelves.isEmpty)
                SliverToBoxAdapter(child: _errorView(musicProvider, accentColor))
              else ...[
                DetailSkeletonExit(reveal: _reveal, child: _skeleton()),
                // Latest release
                if (_latestRelease case final latest?)
                  SliverToBoxAdapter(
                    child: DetailReveal(
                      animation: _reveal,
                      index: 0,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 8.0),
                        child: LatestReleaseCard(
                          key: const ValueKey('artist_latest_release'),
                          title: latest.item.title,
                          imageUrl: latest.item.imageUrl,
                          eyebrow: _releaseEyebrow(latest.kind, latest.item.subtitle),
                          caption: 'Latest release',
                          palette: artPalette,
                          onTap: () => openDetailShelfItem(
                            context,
                            latest.item,
                            artistNameHint: _resolvedArtistName,
                          ),
                        ),
                      ),
                    ),
                  ),

                // "Top songs" horizontal 4-row pager grid, 20 at most
                if (_topSongs.isNotEmpty)
                  SliverToBoxAdapter(
                    child: DetailReveal(
                      key: const PageStorageKey('top-songs'),
                      animation: _reveal,
                      index: 1,
                      // The grid's rows are a fixed 60dp: past this the two
                      // lines of a song no longer fit in one.
                      child: MediaQuery.withClampedTextScaling(
                        maxScaleFactor: 1.15,
                        child: Selector<MusicProvider, ({Track? currentTrack, bool isPlaying})>(
                          // Nothing to the grid unless the song is one of its own.
                          selector: (_, mp) {
                            final current = mp.currentTrack;
                            final here = current != null && _shownSongs.any((s) => s.isSameTrackAs(current));
                            return (currentTrack: here ? current : null, isPlaying: here && mp.isPlaying);
                          },
                          builder: (context, playbackState, _) => TopSongsPagerGrid(
                            songs: _shownSongs,
                            onSongTap: (queue, index) {
                              context.read<MusicProvider>().playTrackList(queue, initialIndex: index);
                            },
                            currentTrack: playbackState.currentTrack,
                            isPlaying: playbackState.isPlaying,
                            accentColor: accentColor,
                            palette: artPalette,
                          ),
                        ),
                      ),
                    ),
                  ),

                // Albums, Singles & EPs, Featured on, Playlists, Fans might
                // also like - each with Show all past five items. Lazy, and
                // each keyed so it keeps its place sideways.
                SliverList.builder(
                  itemCount: _shelves.length,
                  itemBuilder: (context, i) => DetailReveal(
                    key: PageStorageKey('shelf:$i:${_shelves[i].title}'),
                    animation: _reveal,
                    index: 2 + i,
                    child: ShelfCarousel(
                      shelf: _shelves[i],
                      artistNameHint: _resolvedArtistName,
                    ),
                  ),
                ),

                // About, then the listener stats, at the end (BitChord order).
                if (_description != null && _description!.isNotEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 18),
                      child: AboutSection(
                        title: 'About the artist',
                        text: _description!,
                        accentColor: accentColor,
                      ),
                    ),
                  ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: ArtistStatsRow(
                      subscriberCountText: _subscriberCountText,
                      monthlyListenerCount: _monthlyListenerCount,
                      palette: artPalette,
                    ),
                  ),
                ),
                const SliverToBoxAdapter(child: SizedBox(height: 120)), // mini player + nav bar
              ],
              ]),
            ],
          ),

          // The glass chrome floats ABOVE the scroll view.
          DetailTopBar(
            controller: _scrollController,
            title: _resolvedArtistName,
            background: artPalette.background,
            accent: accentColor,
            titleAppearsAt: heroH - media.padding.top - 120,
            slots: [
              DetailGlassSlot(
                icon: Icons.ios_share_rounded,
                label: 'Share',
                onTap: _share,
              ),
              DetailGlassSlot(
                icon: Icons.more_horiz_rounded,
                label: 'More',
                menuItems: _moreItems(dl),
                menuWidth: 300,
              ),
              DetailGlassSlot(
                label: auth != null && auth.isLoggedIn ? 'Account' : 'Sign in',
                child: auth == null
                    ? const Icon(Icons.person_rounded, color: Colors.white, size: 22)
                    : IconTheme(
                        data: const IconThemeData(color: Colors.white),
                        child: AccountAvatar(auth: auth),
                      ),
                onTap: () => _openAccount(auth),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
