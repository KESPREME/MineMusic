import 'dart:async';
import 'dart:math' as math;

import '../../models/track.dart';
import '../innertube/innertube_service.dart';
import 'explore_engine.dart';
import 'explore_policy.dart';
import 'music_quality_filter.dart';

/// What the app already holds about the listener, at the moment of a load.
class ExploreListening {
  const ExploreListening({
    this.liked = const [],
    this.recent = const [],
    this.quickPicks = const [],
    this.newReleases = const [],
    this.trending = const [],
    this.playCounts = const {},
  });

  final List<Track> liked;

  /// Newest first.
  final List<Track> recent;
  final List<Track> quickPicks;

  /// Already fetched by the app; asked for only when empty.
  final List<Track> newReleases;
  final List<Track> trending;

  /// Track id -> times played.
  final Map<String, int> playCounts;
}

/// The YouTube Music calls Explore makes. Nothing else is told anything.
class ExploreBackend {
  const ExploreBackend();

  InnerTubeService get _yt => InnerTubeService.instance;

  Future<List<Track>> radio(String videoId) =>
      _yt.getRadioTracks(videoId, limit: 30);
  Future<AccountHome> accountHome() => _yt.getAccountHome();
  Future<List<Track>> mix(String playlistId) => _yt.getMixTracks(playlistId);
  Future<List<Track>> charts() => _yt.getTrendingTracks(limit: 30);
  Future<List<Track>> newReleases() => _yt.getNewReleases(limit: 15);
  Future<List<Track>> playlist(String playlistId) =>
      _yt.getPlaylistDetails(playlistId);
}

/// Gathers the source pools for a batch: every source asked at once, each with
/// its own time limit, a failed one simply absent. Answers as soon as there is
/// enough to start on; what comes late is kept for the next load.
class ExploreSourceLoader {
  ExploreSourceLoader({
    this.backend = const ExploreBackend(),
    this.timeout = const Duration(seconds: 8),
    this.grace = const Duration(seconds: 2),
    math.Random? random,
    DateTime Function()? now,
  })  : _random = random ?? math.Random(),
        _now = now ?? DateTime.now;

  final ExploreBackend backend;
  final Duration timeout;

  /// How long the slower sources get once enough has arrived.
  final Duration grace;
  final math.Random _random;
  final DateTime Function() _now;

  static const cacheTtl = Duration(minutes: 30);
  static const radioCount = 3;
  static const mixCount = 2;
  static const _enough = 8;

  /// Verified, official YouTube-curated playlists covering English global hits,
  /// US/UK charts, Top India, pop, hip-hop, rock, chill, jazz, and electronic hits.
  static const curatedPlaylists = <String>[
    'RDCLAK5uy_k8QSlZPzi4R3781ftLrAKefTJJ6x7JrVA', // Pop's Biggest Hits
    'PL4fGSI1pDJn40WjZ6utkIuj2rNg-7iGsq', // Top 100 Music Videos India
    'PL4fGSI1pDJn6O1LS0XSdF3RyO0Rq_LDeI', // TOP 100 Songs America
    'PL4fGSI1pDJn6_f5P3MnzXg9l3GDfnSlXa', // Top 100 Songs Britain
    'RDCLAK5uy_mGYde2Wyx9INZd6GbPcMWkxDOu6Utmedw', // Last Decade Hits (10's)
    'RDCLAK5uy_nHSqCJjDrW9HBhCNdF6tWPdnOMngOv0wA', // Pop Gold
    'RDCLAK5uy_mVRuj5egfh21e-pXyA3ymx_0p4Xlg-c0I', // Hip Hop Essentials
    'RDCLAK5uy_khs3a0YMI9WYs2k1Oqb2ukWX3dA3-lnwI', // Relaxing Soft Pop
    'RDCLAK5uy_l3PeyHeqJh1dR78WjfsMJwRHJx9ofMvvc', // Modern Rock
    'RDCLAK5uy_mPolD_J22gS1SKxufARWcTZd1UrAH_0ZI', // Deep Chill
    'RDCLAK5uy_np_soSTj6w3-N7Dh_xmdDpQINJ8LsVpa8', // Unwind
    'RDCLAK5uy_nOha9Uq4l7E2r4ZjujKFFlBfbFevTQ048', // Electronic Bliss
    'RDCLAK5uy_k16Jz1rrCopbgWM2ajYI8KFyLHgbBVVMk', // Left Brain, Right Beat
    'RDCLAK5uy_mVvnZOzJPD1C1SqIu44Hwl9AT00fafKNs', // Deep House Pure
    'RDCLAK5uy_nm4NA8cldZNPqj1D0ayZxfySeY89qedRs', // Smoothestest Jazz
    'RDCLAK5uy_n9hGvSNdO2TpX8jJuiThvnfrfIi1qNRnY', // Classical Focus
    'RDCLAK5uy_kb7EBi6y3GrtJri4_ZH56Ms786DFEimbM', // Lofi Loft
    'PL4fGSI1pDJn6puJdseH2Rt9sMvt9E2M4i', // TOP 100 Songs Global
  ];

  final _cache = <String, (List<Track>, DateTime)>{};
  final _inFlight = <String, Future<List<Track>>>{};
  (AccountHome, DateTime)? _home;
  Future<AccountHome>? _homeInFlight;
  String? _account;

  /// Goes up with each change of account: what was asked for before is the
  /// other account's, however late it answers.
  int _generation = 0;

  /// Seeds of each account's last few loads, passed over while there are
  /// others.
  final _usedSeeds = <String, List<String>>{};

  bool _fresh(DateTime at) => _now().difference(at) < cacheTtl;

  /// [anchor] is the song the listener is on. [account] identifies the
  /// signed-in channel, null when signed out. With [lowData] only one radio
  /// and no mixes are asked for; with [offline] nothing is.
  Future<ExploreSources> load({
    Track? anchor,
    required ExploreListening listening,
    String? account,
    bool lowData = false,
    bool offline = false,
  }) async {
    // Another account's shelves and mixes are not to be served.
    if (account != _account) {
      _account = account;
      _generation++;
      _cache.clear();
      _inFlight.clear();
      _home = null;
      _homeInFlight = null;
    }
    final generation = _generation;
    final history = anchor != null ||
        listening.liked.isNotEmpty ||
        listening.recent.isNotEmpty;

    final arrived = <String, List<Track>>{};
    final enough = Completer<void>();
    Timer? wait;
    var graceOver = false;
    var pending = 0;
    var count = 0;
    // With taste to go on, the feed does not open on charts alone: the grace
    // is not up before a radio or the account has answered, while one may.
    var personalPending = 0;
    var personal = false;

    bool isPersonal(String name) =>
        name.startsWith('radio') || name.startsWith('mix') || name == 'home';

    void done() {
      if (!enough.isCompleted) enough.complete();
    }

    void doneIfGraceOver() {
      if (graceOver && (personal || personalPending == 0)) done();
    }

    void startGrace() {
      if (count < _enough || wait != null || enough.isCompleted) return;
      wait = Timer(grace, () {
        graceOver = true;
        doneIfGraceOver();
      });
    }

    void take(String name, List<Track> tracks) {
      arrived[name] = tracks;
      count += tracks.length;
      if (isPersonal(name) && tracks.isNotEmpty) personal = true;
    }

    void ask(String name, String? key, Future<List<Track>> Function() fetch) {
      final cached = key == null ? null : _cache[key];
      if (cached != null && _fresh(cached.$2)) {
        take(name, cached.$1);
        return;
      }
      if (offline) return;
      pending++;
      if (isPersonal(name)) personalPending++;
      _shared(key, fetch).then((tracks) {
        pending--;
        if (isPersonal(name)) personalPending--;
        take(name, tracks);
        if (pending == 0) {
          done();
        } else {
          startGrace();
          doneIfGraceOver();
        }
      });
    }

    final seeds = _pickSeeds(
        anchor, listening, account ?? 'anon', lowData ? 1 : radioCount);
    for (var i = 0; i < seeds.length; i++) {
      final id = seeds[i].seedId;
      ask('radio$i', 'radio:$id', () => backend.radio(id));
    }

    if (account != null) {
      final home = offline ? Future.value(_home?.$1) : _accountHome();
      ask('home', null, () async => (await home)?.songs ?? const []);
      if (!lowData && !offline) {
        // Different mixes each time, drawn once the shelves are known.
        final turn = _random.nextInt(1 << 20);
        final shuffle = _random.nextInt(1 << 30);
        for (var i = 0; i < mixCount; i++) {
          ask('mix$i', null, () async {
            final ids = [...(await home)?.mixIds ?? const <String>[]]
              ..shuffle(math.Random(shuffle));
            // The account may have changed while its shelves were on the way.
            if (generation != _generation || i >= ids.length) return const [];
            final id = ids[(turn + i) % ids.length];
            final kept = _cache['mix:$id'];
            if (kept != null && _fresh(kept.$2)) return kept.$1;
            return _shared('mix:$id', () => backend.mix(id));
          });
        }
      }
    }

    if (listening.trending.isEmpty) ask('charts', 'charts', backend.charts);
    if (listening.newReleases.isEmpty) {
      ask('releases', 'releases', backend.newReleases);
    }
    if (account == null && !history) {
      final ids = [...curatedPlaylists]..shuffle(_random);
      for (var i = 0; i < (lowData ? 1 : 2); i++) {
        ask('curated$i', 'playlist:${ids[i]}', () => backend.playlist(ids[i]));
      }
    }

    // What the app already holds can start the feed too: with enough of it, a
    // slow source gets only the grace.
    count += _usable(listening);
    if (pending > 0) startGrace();

    if (pending > 0) await enough.future;
    wait?.cancel();
    final same = generation == _generation;

    return ExploreSources(
      signedIn: account != null,
      radios: [
        for (var i = 0; i < seeds.length; i++)
          // Listed while still on its way, too: its seed is never a pick.
          ExploreRadio(
            seedId: seeds[i].seedId,
            name: seeds[i].name,
            kind: seeds[i].kind,
            tracks: arrived['radio$i'] ?? const [],
          ),
      ],
      account: [
        if (same) ...[
          for (var i = 0; i < mixCount; i++) ...?arrived['mix$i'],
          ...?arrived['home'],
        ],
      ],
      quickPicks: listening.quickPicks,
      favorites: listening.liked,
      recentlyPlayed: listening.recent,
      regionalChart: listening.trending.isNotEmpty
          ? listening.trending
          : arrived['charts'] ?? const [],
      newReleases: listening.newReleases.isNotEmpty
          ? listening.newReleases
          : arrived['releases'] ?? const [],
      curated: [
        ...?arrived['curated0'],
        ...?arrived['curated1'],
      ],
    );
  }

  /// How many songs the app holds that the listener has not just heard.
  int _usable(ExploreListening listening) {
    const filter = MusicQualityFilter();
    final known = {
      for (final t in [...listening.liked, ...listening.recent]) t.id
    };
    return {
      for (final t in [
        ...listening.trending,
        ...listening.newReleases,
        ...listening.quickPicks,
      ])
        if (!known.contains(t.id) && filter.accepts(t)) t.id
    }.length;
  }

  /// One request per [key] at a time; a good answer is kept. Never throws.
  Future<List<Track>> _shared(
      String? key, Future<List<Track>> Function() fetch) {
    final running = key == null ? null : _inFlight[key];
    if (running != null) return running;
    final generation = _generation;
    final request = () async {
      try {
        final tracks = await fetch().timeout(timeout);
        if (key != null && tracks.isNotEmpty && generation == _generation) {
          _cache[key] = (tracks, _now());
        }
        return tracks;
      } catch (_) {
        return const <Track>[];
      }
    }();
    if (key != null) {
      _inFlight[key] = request;
      request.whenComplete(() {
        if (identical(_inFlight[key], request)) _inFlight.remove(key);
      });
    }
    return request;
  }

  Future<AccountHome?> _accountHome() {
    final cached = _home;
    if (cached != null && _fresh(cached.$2)) return Future.value(cached.$1);
    final generation = _generation;
    final running = _homeInFlight ??= backend.accountHome();
    return running.timeout(timeout).then<AccountHome?>((home) {
      if (generation == _generation) {
        _home = (home, _now());
        _homeInFlight = null;
      }
      return home;
    }).catchError((Object _) {
      if (generation == _generation) _homeInFlight = null;
      return null;
    });
  }

  /// Up to [count] songs to grow radios from, drawn by weight from the current
  /// song, the liked, the most played and the latest heard, with the name each
  /// radio goes by.
  List<ExploreRadio> _pickSeeds(Track? anchor, ExploreListening listening,
      String account, int count) {
    const filter = MusicQualityFilter();
    final liked = {for (final t in listening.liked) t.id};
    // Seeds are radios still without their songs.
    final weights = <String, (ExploreRadio, double)>{};

    void add(Track t, double weight, {String? artist}) {
      if (!filter.accepts(t)) return;
      final old = weights[t.id];
      // Release audio grows a radio of release audio; a video, of videos.
      final w = t.videoType == MusicQualityFilter.atv ? weight * 2 : weight;
      final seed = artist != null
          ? ExploreRadio(
              seedId: t.id,
              name: artist,
              kind: RadioSeed.artist,
              tracks: const [])
          : old?.$1 ??
              ExploreRadio(
                  seedId: t.id,
                  name: MusicQualityFilter.shortTitle(t.trackName),
                  kind: liked.contains(t.id)
                      ? RadioSeed.liked
                      : RadioSeed.played,
                  tracks: const []);
      weights[t.id] = (seed, (old?.$2 ?? 0) + w);
    }

    for (final t in listening.liked) {
      add(t, 1);
    }
    for (var i = 0; i < listening.recent.length && i < 20; i++) {
      add(listening.recent[i], 1.5 * (1 - i / 40));
    }
    final byId = {
      for (final t in [...listening.liked, ...listening.recent]) t.id: t
    };
    final most = listening.playCounts.entries
        .where((e) => e.value > 2 && byId.containsKey(e.key))
        .toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    for (final e in most.take(10)) {
      final track = byId[e.key]!;
      add(track, 1 + math.min(e.value, 10) / 3,
          artist: MusicQualityFilter.primaryArtist(track.artistName));
    }
    // The song on now counts for a handful of liked ones.
    if (anchor != null) add(anchor, math.max(4, weights.length / 4));

    final used = _usedSeeds[account] ??= <String>[];
    var from = weights.values.toList();
    final unused =
        from.where((s) => !used.contains(s.$1.seedId)).toList(growable: true);
    if (unused.length >= count) from = unused;

    final picked = <ExploreRadio>[];
    while (picked.length < count && from.isNotEmpty) {
      var at = _random.nextDouble() * from.fold(0.0, (sum, s) => sum + s.$2);
      var i = 0;
      while (i < from.length - 1 && (at -= from[i].$2) > 0) {
        i++;
      }
      picked.add(from.removeAt(i).$1);
    }
    for (final seed in picked) {
      used
        ..remove(seed.seedId)
        ..add(seed.seedId);
    }
    while (used.length > 12) {
      used.removeAt(0);
    }
    return picked;
  }
}
