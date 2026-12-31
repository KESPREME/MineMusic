import 'dart:async';
import 'dart:math' as math;

import '../../models/track.dart';
import '../innertube/innertube_service.dart';
import 'explore_engine.dart';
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

  /// Seeds of the last few loads, passed over while there are others.
  final _usedSeeds = <String>[];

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
      _cache.clear();
      _inFlight.clear();
      _home = null;
      _homeInFlight = null;
    }
    final history = anchor != null ||
        listening.liked.isNotEmpty ||
        listening.recent.isNotEmpty;

    final arrived = <String, List<Track>>{};
    final enough = Completer<void>();
    Timer? wait;
    var pending = 0;
    var count = 0;

    void done() {
      if (!enough.isCompleted) enough.complete();
    }

    void ask(String name, String? key, Future<List<Track>> Function() fetch) {
      final cached = key == null ? null : _cache[key];
      if (cached != null && _fresh(cached.$2)) {
        arrived[name] = cached.$1;
        count += cached.$1.length;
        return;
      }
      if (offline) return;
      pending++;
      _shared(key, fetch).then((tracks) {
        arrived[name] = tracks;
        count += tracks.length;
        pending--;
        if (pending == 0) {
          done();
        } else if (count >= _enough && wait == null && !enough.isCompleted) {
          wait = Timer(grace, done);
        }
      });
    }

    final seeds = _pickSeeds(anchor, listening, lowData ? 1 : radioCount);
    for (var i = 0; i < seeds.length; i++) {
      final id = seeds[i].$1.id;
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
            if (i >= ids.length) return const [];
            final id = ids[(turn + i) % ids.length];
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

    if (pending > 0) await enough.future;
    wait?.cancel();

    return ExploreSources(
      radios: [
        for (var i = 0; i < seeds.length; i++)
          // Listed while still on its way, too: its seed is never a pick.
          ExploreRadio(
            seedId: seeds[i].$1.id,
            name: seeds[i].$2,
            tracks: arrived['radio$i'] ?? const [],
          ),
      ],
      account: [
        for (var i = 0; i < mixCount; i++) ...?arrived['mix$i'],
        ...?arrived['home'],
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

  /// One request per [key] at a time; a good answer is kept. Never throws.
  Future<List<Track>> _shared(
      String? key, Future<List<Track>> Function() fetch) {
    final running = key == null ? null : _inFlight[key];
    if (running != null) return running;
    final account = _account;
    final request = () async {
      try {
        final tracks = await fetch().timeout(timeout);
        if (key != null && tracks.isNotEmpty && account == _account) {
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
    final account = _account;
    final running = _homeInFlight ??= backend.accountHome();
    return running.timeout(timeout).then<AccountHome?>((home) {
      if (account == _account) {
        _home = (home, _now());
        _homeInFlight = null;
      }
      return home;
    }).catchError((Object _) {
      if (account == _account) _homeInFlight = null;
      return null;
    });
  }

  /// Up to [count] songs to grow radios from, drawn by weight from the current
  /// song, the liked, the most played and the latest heard, with the name each
  /// radio goes by.
  List<(Track, String)> _pickSeeds(
      Track? anchor, ExploreListening listening, int count) {
    const filter = MusicQualityFilter();
    final weights = <String, (Track, String, double)>{};

    void add(Track t, double weight, {String? name}) {
      if (!filter.accepts(t)) return;
      final old = weights[t.id];
      // Release audio grows a radio of release audio; a video, of videos.
      final w = t.videoType == MusicQualityFilter.atv ? weight * 2 : weight;
      weights[t.id] = (
        t,
        name ?? old?.$2 ?? MusicQualityFilter.cleanTitle(t.trackName),
        (old?.$3 ?? 0) + w,
      );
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
          name: MusicQualityFilter.primaryArtist(track.artistName));
    }
    // The song on now counts for a handful of liked ones.
    if (anchor != null) add(anchor, math.max(4, weights.length / 4));

    var from = weights.values.toList();
    final unused =
        from.where((s) => !_usedSeeds.contains(s.$1.id)).toList(growable: true);
    if (unused.length >= count) from = unused;

    final picked = <(Track, String)>[];
    while (picked.length < count && from.isNotEmpty) {
      var at = _random.nextDouble() * from.fold(0.0, (sum, s) => sum + s.$3);
      var i = 0;
      while (i < from.length - 1 && (at -= from[i].$3) > 0) {
        i++;
      }
      final seed = from.removeAt(i);
      picked.add((seed.$1, seed.$2));
    }
    for (final (track, _) in picked) {
      _usedSeeds
        ..remove(track.id)
        ..add(track.id);
    }
    while (_usedSeeds.length > 12) {
      _usedSeeds.removeAt(0);
    }
    return picked;
  }
}
