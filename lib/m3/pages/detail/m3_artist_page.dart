import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../models/bitchord_page_models.dart';
import '../../../models/track.dart';
import '../../../presentation/detail/artist_page.dart';
import '../../../presentation/detail/detail_page_loader.dart';
import '../../../presentation/detail/pending_play.dart';
import '../../../providers/music_provider.dart';
import '../../../screens/account_screen.dart';
import '../../../screens/account_switcher_sheet.dart';
import '../../../screens/login_screen.dart';
import '../../../services/auth_service.dart';
import '../../components/m3_buttons.dart';
import '../../components/m3_empty.dart';
import '../../components/m3_press.dart';
import '../../components/m3_snack.dart';
import '../../sheets/m3_song_sheets.dart';
import '../../tokens/m3_corners.dart';
import '../../tokens/m3_type.dart';
import '../m3_open.dart';
import '../m3_page.dart';
import '../m3_song_rows.dart';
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
    final asked = _pending.take(context.read<MusicProvider>());
    if (asked != null && _songs.isNotEmpty) _play(asked);
  }

  void _retry() {
    setState(() {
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
          initialIndex: 0);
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
      LoginScreen.open(context);
    } else if (auth.isLoggedIn) {
      AccountSwitcherSheet.show(context);
    } else {
      AccountScreen.open(context);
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
      M3Choice(Icons.playlist_add_rounded, 'Add to a playlist',
          () => showM3AddToPlaylistSheet(context, _songs)),
      M3Choice(Icons.library_add_rounded, 'Save top songs as playlist',
          () => _save(context)),
      M3Choice(Icons.download_rounded, 'Download top songs',
          () => m3Download(context, _songs)),
      M3Choice(Icons.ios_share_rounded, 'Share', _share),
      M3Choice(
          Icons.account_circle_rounded,
          auth != null && auth.isLoggedIn ? 'Account' : 'Sign in',
          () => _account(context, auth)),
    ]);
  }

  @override
  Widget build(BuildContext context) =>
      M3CoverScope(url: _photo, child: Builder(builder: _body));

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
      cover: M3CoverImage(_photo, large: true, icon: Icons.person_rounded),
      facts: facts.isEmpty ? null : facts,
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
              M3IconButton(
                icon: Icons.library_add_rounded,
                semanticLabel: 'Save top songs as playlist',
                onPressed: _songs.isEmpty ? null : () => _save(context),
              ),
              M3DownloadButton(_songs),
            ],
          ),
        M3IconButton(
          icon: Icons.ios_share_rounded,
          semanticLabel: 'Share',
          onPressed: _share,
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
        M3Arrive(
          sliver: M3SongRows(
            tracks: shown,
            // The queue is every top song, shown or not.
            onPlay: (i) => context
                .read<MusicProvider>()
                .playTrackList(_songs, initialIndex: i),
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
                    ClipRRect(
                      borderRadius: BorderRadius.circular(M3Corners.medium),
                      child: SizedBox.square(
                          dimension: 80,
                          child: M3CoverImage(item.imageUrl)),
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
