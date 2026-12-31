import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/navigation/sheet_stack.dart';
import '../../../models/bitchord_page_models.dart';
import '../../../models/track.dart';
import '../../../presentation/detail/artist_art_view.dart';
import '../../../presentation/detail/artist_page.dart';
import '../../../presentation/detail/detail_page_loader.dart';
import '../../../presentation/detail/fitted_name.dart';
import '../../../presentation/detail/pending_play.dart';
import '../../../providers/music_provider.dart';
import '../../../services/auth_service.dart';
import '../../../utils/image_quality_utils.dart';
import '../../../widgets/fallback_network_image.dart';
import '../../../widgets/picture_flight.dart';
import '../../components/m3_buttons.dart';
import '../../components/m3_empty.dart';
import '../../components/m3_press.dart';
import '../../components/m3_snack.dart';
import '../../motion/m3_spring_builder.dart';
import '../../sheets/m3_song_sheets.dart';
import '../../tokens/m3_corners.dart';
import '../../tokens/m3_type.dart';
import '../m3_open.dart';
import '../m3_fade_in.dart';
import '../m3_page.dart';
import '../m3_song_rows.dart';
import '../more/m3_account_page.dart';
import '../more/m3_sign_in_page.dart';
import 'm3_detail_art.dart';
import 'm3_detail_frame.dart';
import 'm3_detail_parts.dart';
import 'm3_shelves.dart';

/// Top songs a page lists at most, and before "Show all".
const int _cap = 20;
const int _first = 5;

class M3ArtistPage extends StatefulWidget {
  const M3ArtistPage({
    super.key,
    required this.artistId,
    required this.artistName,
    this.artistImage,
    this.searchByName = false,
    this.fallbackImage,
  });

  final String artistId;
  final String artistName;
  final String? artistImage;
  final bool searchByName;

  /// The cover of the song the listener came from, if no photo is found.
  final String? fallbackImage;

  @override
  State<M3ArtistPage> createState() => _M3ArtistPageState();
}

class _M3ArtistPageState extends State<M3ArtistPage> {
  bool _loading = true;
  ArtistPage _page = const ArtistPage();
  bool _allSongs = false;

  /// The page has arrived: a better photo of YouTube's may take the place of
  /// the tapped one.
  bool _arrived = false;

  /// Apple's photo and name logo, once they are ready to draw.
  ArtistHeaderArt? _art;
  int _artAsk = 0;

  final RouteEntrance _entrance = RouteEntrance();
  late final DetailPageLoader<ArtistPage> _loader =
      DetailPageLoader<ArtistPage>(
    entrance: _entrance,
    request: () => loadArtistPage(
      context.read<MusicProvider>(),
      artistId: widget.artistId,
      artistName: widget.artistName,
      artistImage: widget.artistImage,
      searchByName: widget.searchByName,
    ),
    apply: _apply,
    fail: (_) => _apply(const ArtistPage(failure: ArtistFailure.failed)),
  );
  late final ReconnectListener _reconnect;
  final PendingPlay _pending = PendingPlay();

  String get _name => _page.name ?? widget.artistName;

  String get _photo {
    for (final url in [_page.image, widget.artistImage]) {
      if (url != null && url.isNotEmpty) return url;
    }
    return _loading ? '' : widget.fallbackImage ?? '';
  }

  /// The photo the page opens with: the tapped one, which flies here.
  String get _opening {
    final tapped = widget.artistImage ?? '';
    return tapped.isNotEmpty ? tapped : _photo;
  }

  /// YouTube's own photo of the artist, where it is another one.
  String? get _later {
    final own = _page.image ?? '';
    return _arrived && own.isNotEmpty && own != _opening ? own : null;
  }

  List<Track> get _songs => _page.topSongs.length > _cap
      ? _page.topSongs.sublist(0, _cap)
      : _page.topSongs;

  @override
  void initState() {
    super.initState();
    _reconnect = ReconnectListener(context.read<MusicProvider>(), () {
      if (mounted && _page.failure != null) _retry();
    });
    _loader.load();
    _entrance.done.then((_) {
      if (mounted) setState(() => _arrived = true);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _entrance.attach(context);
  }

  @override
  void dispose() {
    _loader.dispose();
    _reconnect.dispose();
    _entrance.dispose();
    super.dispose();
  }

  void _apply(ArtistPage page) {
    if (!mounted) return;
    setState(() {
      _page = page;
      _loading = false;
    });
    _loadArt(page);
    final asked = _pending.take(context.read<MusicProvider>());
    if (asked != null && _songs.isNotEmpty) _play(asked);
  }

  /// Asked for once the page is up, which never waits for it.
  Future<void> _loadArt(ArtistPage page) async {
    final ask = ++_artAsk;
    final media = MediaQuery.of(context);
    final pixels = (math.max(media.size.width, media.size.height * .55) *
            media.devicePixelRatio)
        .round();
    final art = await loadArtistHeaderArt(
      context.read<MusicProvider>(),
      page,
      page.name ?? widget.artistName,
      photoPixels: pixels,
      darkPage: false,
    );
    if (art == null || !mounted || ask != _artAsk) return;
    if (art.photoUrl case final url?) {
      await M3CoverScope.prepare(url, art.photo!);
    }
    await _entrance.done;
    if (!mounted || ask != _artAsk) return;
    setState(() => _art = art);
  }

  void _retry() {
    _artAsk++;
    setState(() {
      _art = null;
      _page = const ArtistPage();
      _loading = true;
    });
    _loader.load();
  }

  void _play(DetailPlay play) {
    final music = context.read<MusicProvider>();
    if (_loading) {
      setState(() => _pending.remember(play, music));
    } else if (_songs.isEmpty) {
      showM3Snack(context, message: 'Nothing to play yet');
    } else {
      music.playTrackList(
          play == DetailPlay.shuffled
              ? (List<Track>.of(_songs)..shuffle())
              : _songs,
          initialIndex: 0,
          playlistId: MusicProvider.contextNamed(_name));
    }
  }

  void _share() {
    final id = _page.channelId;
    final link =
        id == null ? '' : '\nhttps://music.youtube.com/channel/$id';
    SharePlus.instance
        .share(ShareParams(text: '$_name on YouTube Music$link'));
  }

  Future<void> _save(BuildContext context) async {
    if (_songs.isEmpty) return;
    final title = '$_name: top songs';
    final made = await context.read<MusicProvider>().createPlaylistWith(
          name: title,
          tracks: _songs,
          imageUrl: _photo,
        );
    if (!context.mounted) return;
    showM3Snack(context,
        message: made == null
            ? "Couldn't save the playlist"
            : 'Saved "$title" to your playlists');
  }

  /// Signed in: the account switcher. Signed out: signing in.
  void _account(BuildContext context, AuthService? auth) {
    if (auth == null) {
      openM3SignIn(context);
    } else if (auth.isLoggedIn) {
      openM3AccountSwitcher(context);
    } else {
      openM3Account(context);
    }
  }

  void _more(BuildContext context) {
    AuthService? auth;
    try {
      auth = context.read<AuthService>();
    } catch (_) {
      auth = null;
    }
    m3ShowChoices(context, title: _name, choices: [
      M3Choice(Icons.queue_play_next_rounded, 'Play next',
          () => m3PlayNext(context, _songs)),
      M3Choice(Icons.queue_music_rounded, 'Add to queue',
          () => m3Queue(context, _songs)),
      M3Choice.over(
          Icons.playlist_add_rounded,
          'Add to a playlist',
          () async => await showM3AddToPlaylistSheet(context, _songs)
              ? sheetDone
              : null),
      M3Choice(Icons.library_add_rounded, 'Save top songs as playlist',
          () => _save(context)),
      M3Choice(Icons.download_rounded, 'Download top songs',
          () => m3Download(context, _songs)),
      M3Choice(Icons.ios_share_rounded, 'Share', _share),
      if (auth != null && auth.isLoggedIn)
        M3Choice.over(Icons.account_circle_rounded, 'Account', () async {
          // Its rows that go to a page take the menu with them.
          VoidCallback? then;
          await openM3AccountSwitcher(context, onLeave: (go) => then = go);
          return then;
        }, value: () => auth?.activeProfile?.name ?? '')
      else
        M3Choice(Icons.account_circle_rounded, 'Sign in',
            () => _account(context, auth)),
    ]);
  }

  @override
  Widget build(BuildContext context) => M3CoverScope(
        url: _art?.photoUrl ?? _later ?? _opening,
        hint: _art?.background,
        child: Builder(builder: _body),
      );

  Widget _body(BuildContext context) {
    final music = context.read<MusicProvider>();
    final now =
        m3PlayingHere(context, [for (final t in _songs) t.id], null);
    void play() {
      if (now.here) {
        now.playing ? music.pauseTrack() : music.resumeTrack();
      } else {
        _play(DetailPlay.inOrder);
      }
    }

    // "239M monthly listeners" from YouTube's "239M monthly audience".
    final audience = _page.monthlyListenerCount?.trim();
    final facts = [
      if (audience != null && audience.isNotEmpty)
        '${audience.split(' ').first} monthly listeners',
      if (_page.subscriberCountText case final s? when s.isNotEmpty) s,
    ].join(' · ');
    final hasAny = _songs.isNotEmpty || _page.shelves.isNotEmpty;

    return M3DetailFrame(
      title: _name,
      wideCover: true,
      cover: Stack(
        fit: StackFit.expand,
        children: [
          M3CoverImage(_opening,
              large: true,
              icon: Icons.person_rounded,
              alignment: _crop,
              under: m3Tapped(context)),
          if (_later case final url?)
            FallbackNetworkImage.forUrl(
              ImageQualityUtils.getHighResArtwork(url),
              key: ValueKey(url),
              alignment: _crop,
              placeholder: const SizedBox.expand(),
              memCacheWidth: 1080,
            ),
          _ApplePhoto(_art?.photo),
        ],
      ),
      coverSharp: m3SharpImage(_opening),
      coverNow: _art?.photo ??
          switch (_later) { final url? => m3SharpImage(url), _ => null },
      coverAlignment: _crop,
      coverFoot: _ArtistName(
        _name,
        art: _art,
        onPhoto: _photo.isNotEmpty || _art?.photo != null,
      ),
      // Its line is kept free, so that the buttons do not move down for it.
      facts: facts.isEmpty ? (_loading ? ' ' : null) : facts,
      playing: now.playing,
      onPlay: _songs.isEmpty ? null : play,
      // A page that turns out to have no songs keeps only More.
      buttons: [
        if (_loading || _songs.isNotEmpty)
          ...m3HeaderButtons(
            here: now.here,
            playing: now.playing,
            waiting: _pending.asked != null,
            onPlay: play,
            onShuffle: () => _play(DetailPlay.shuffled),
            rest: [
              M3DownloadButton(_songs),
            ],
          ),
        M3IconButton(
          icon: Icons.more_vert_rounded,
          semanticLabel: 'More',
          onPressed: () => _more(context),
        ),
      ],
      slivers: _loading
          ? const [M3WaitSliver()]
          : !hasAny
              ? [M3EmptySliver(_problem(music))]
              : _content(context),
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
    return switch (_page.failure) {
      ArtistFailure.notFound => M3Empty(
          icon: Icons.person_off_rounded,
          title: 'Could not find ${widget.artistName}',
          message: 'No page matches that name.',
          actionLabel: 'Try again',
          onAction: _retry,
        ),
      ArtistFailure.empty || null => M3Empty(
          icon: Icons.music_off_rounded,
          title: 'Nothing here yet',
          message: 'The artist page came back empty.',
          actionLabel: 'Try again',
          onAction: _retry,
        ),
      ArtistFailure.failed => M3Empty.error(
          title: "Couldn't load this artist",
          message: 'Check your connection and try again.',
          actionLabel: 'Try again',
          onAction: _retry,
        ),
    };
  }

  /// The first item of the first albums or singles shelf: those come newest
  /// first.
  ({DetailShelfItem item, String kind})? get _latest {
    for (final shelf in _page.shelves) {
      final t = shelf.title.toLowerCase();
      final releases = t.contains('album') ||
          t.contains('single') ||
          t.contains(' ep');
      if (!releases || shelf.items.isEmpty) continue;
      final item = shelf.items.first;
      if (item.type == 'artist' || item.type == 'playlist') continue;
      final kind = item.type == 'single' || t.startsWith('single')
          ? 'Single'
          : 'Album';
      return (item: item, kind: kind);
    }
    return null;
  }

  List<Widget> _content(BuildContext context) {
    final shown = _allSongs ? _songs : _songs.take(_first).toList();
    final about = _page.description;
    return [
      if (_latest case final latest?)
        SliverToBoxAdapter(
            child: _Latest(latest.item, latest.kind, artistName: _name)),
      if (_songs.isNotEmpty) ...[
        SliverToBoxAdapter(
          child: M3SectionHeading(
            'Top songs',
            actionLabel: _allSongs ? 'Show less' : 'Show all',
            onAction: _songs.length > _first
                ? () => setState(() => _allSongs = !_allSongs)
                : null,
          ),
        ),
        M3FadeIn.sliver(
          child: M3SongRows(
            tracks: shown,
            // The queue is every top song, shown or not.
            onPlay: (i) => context
                .read<MusicProvider>()
                .playTrackList(_songs,
                    initialIndex: i,
                    playlistId: MusicProvider.contextNamed(_name)),
          ),
        ),
      ],
      SliverList.builder(
        itemCount: _page.shelves.length,
        itemBuilder: (context, i) => M3Shelf(
          key: PageStorageKey('shelf:$i:${_page.shelves[i].title}'),
          shelf: _page.shelves[i],
          artistName: _name,
        ),
      ),
      if (about != null && about.isNotEmpty)
        SliverToBoxAdapter(
            child: M3About(title: 'About the artist', text: about)),
    ];
  }
}

/// Faces sit in the upper third of a portrait: the foot is cut, not the head.
const Alignment _crop = Alignment(0, -.6);

/// Apple's photo, coming in over the one that was there.
class _ApplePhoto extends StatelessWidget {
  const _ApplePhoto(this.photo);

  final ImageProvider? photo;

  @override
  Widget build(BuildContext context) => M3SpringBuilder(
        target: photo == null ? 0 : 1,
        spring: (m) => m.effectsDefault,
        builder: (context, t, _) => photo == null || t <= 0
            ? const SizedBox.shrink()
            // Not the picture's own opacity: that repaints only by itself
            // while it is one and the same animation.
            : Opacity(
                opacity: t.clamp(0.0, 1.0),
                child: Image(
                  key: const ValueKey('artist_art_photo'),
                  image: photo!,
                  fit: BoxFit.cover,
                  alignment: _crop,
                  gaplessPlayback: true,
                  excludeFromSemantics: true,
                ),
              ),
      );
}

/// The name on the foot of the photo: the artist's own logo where there is
/// one, else large lettering.
class _ArtistName extends StatelessWidget {
  const _ArtistName(this.name, {required this.art, required this.onPhoto});

  final String name;
  final ArtistHeaderArt? art;

  /// There is a picture to stand on, and to be kept readable against.
  final bool onPhoto;

  static const double _shade = .65;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context).emphasized;
    // Light ink over a shaded picture, in either brightness.
    final ink = !onPhoto || scheme.brightness == Brightness.dark
        ? scheme.onSurface
        : scheme.onInverseSurface;
    final logo = art?.logo;
    final shade = logo != null ? art!.logoShade : (onPhoto ? _shade : 0.0);

    return M3SpringBuilder(
      target: shade,
      spring: (m) => m.effectsDefault,
      builder: (context, shade, child) => DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              for (final part in const [.0, .7, 1.0])
                scheme.scrim.withValues(alpha: (shade * part).clamp(0.0, 1.0)),
            ],
            stops: const [0, .45, 1],
          ),
        ),
        child: child,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(kM3PageSide, 48, kM3PageSide, 16),
        child: Semantics(
          container: true,
          header: true,
          label: name,
          child: ExcludeSemantics(
            child: LayoutBuilder(builder: (context, box) {
              // A short screen has a short cover: the largest sizes would
              // climb to the back button.
              final tall = MediaQuery.sizeOf(context).height >= 600;
              final styles = [
                for (final s in [
                  if (tall) type.displayLarge!,
                  if (tall) type.displayMedium!,
                  type.displaySmall!,
                  type.headlineLarge!,
                ])
                  s.copyWith(color: ink),
              ];
              final style =
                  fittedNameStyle(context, name, box.maxWidth, styles) ??
                      styles.last;
              final aspect = art?.logoAspect ?? 1;
              final height = artistLogoHeight(aspect, box.maxWidth);
              return M3SpringBuilder(
                target: logo == null ? 0 : 1,
                spring: (m) => m.effectsDefault,
                builder: (context, t, _) {
                  final shown = t.clamp(0.0, 1.0);
                  return SizedBox(
                    width: box.maxWidth,
                    child: Stack(
                      alignment: AlignmentDirectional.bottomStart,
                      children: [
                        if (logo == null || shown < 1)
                          Opacity(
                            opacity: 1 - shown,
                            child: Text(
                              name,
                              key: const ValueKey('artist_name'),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: style,
                            ),
                          ),
                        if (logo != null)
                          Opacity(
                            opacity: shown,
                            child: Image(
                              key: const ValueKey('artist_logo'),
                              image: logo,
                              width: height * aspect,
                              height: height,
                              fit: BoxFit.contain,
                              color: art!.logoInLight ? ink : null,
                              gaplessPlayback: true,
                              excludeFromSemantics: true,
                            ),
                          ),
                      ],
                    ),
                  );
                },
              );
            }),
          ),
        ),
      ),
    );
  }
}

/// The newest release, as a card under the header.
class _Latest extends StatelessWidget {
  const _Latest(this.item, this.kind, {required this.artistName});

  final DetailShelfItem item;
  final String kind;
  final String artistName;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final year =
        RegExp(r'\b(19|20)\d{2}\b').firstMatch(item.subtitle)?.group(0);
    final line = ['Latest release', kind, if (year != null) year].join(' · ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(kM3PageSide, 16, kM3PageSide, 0),
      child: M3Open(
        corner: M3Corners.extraLarge,
        page: (_) => m3ShelfTarget(item, artistName),
        cover: item.imageUrl,
        picture: item.imageUrl.isEmpty
            ? null
            : (_) => M3CoverImage(item.imageUrl),
        builder: (context, open) => M3Press(
          onTap: open,
          semanticLabel: 'Latest release: ${item.title}',
          builder: (context, pressed, states) => DecoratedBox(
            decoration: BoxDecoration(
              color: scheme.secondaryContainer,
              borderRadius: BorderRadius.circular(
                  M3Corners.extraLarge - 12 * pressed),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: ExcludeSemantics(
                child: Row(
                  children: [
                    PictureTile(
                      corner: M3Corners.medium,
                      child: ClipRRect(
                        borderRadius:
                            BorderRadius.circular(M3Corners.medium),
                        child: SizedBox.square(
                            dimension: 80,
                            child: M3CoverImage(item.imageUrl)),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(line,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: type.baseline.labelMedium!.copyWith(
                                  color: scheme.onSecondaryContainer)),
                          const SizedBox(height: 4),
                          Text(item.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: type.emphasized.titleMedium!.copyWith(
                                  color: scheme.onSecondaryContainer)),
                        ],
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
}
