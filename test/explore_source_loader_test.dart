import 'dart:async';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/services/explore/explore_engine.dart';
import 'package:music_streaming_app/services/explore/explore_policy.dart';
import 'package:music_streaming_app/services/explore/explore_source_loader.dart';
import 'package:music_streaming_app/services/innertube/innertube_service.dart';

Track _t(String id, {String artist = 'A', String? name}) => Track(
      id: id.padRight(11, 'x'),
      trackName: name ?? 'Song $id',
      artistName: artist,
      albumName: '',
      previewUrl: '',
      albumArt: 'https://img/$id.jpg',
    );

List<Track> _many(String prefix, [int count = 10]) =>
    [for (var i = 0; i < count; i++) _t('$prefix$i')];

class _Backend extends ExploreBackend {
  _Backend({this.fail = const {}, this.hang = const {}});

  /// Call names that throw, or never answer.
  final Set<String> fail;
  final Set<String> hang;
  final List<String> calls = [];

  Future<T> _answer<T>(String name, String detail, T value) {
    calls.add(detail);
    if (hang.contains(name)) return Completer<T>().future;
    if (fail.contains(name)) return Future.error(Exception(name));
    return Future.value(value);
  }

  List<String> named(String name) =>
      [for (final c in calls) if (c.startsWith(name)) c];

  @override
  Future<List<Track>> radio(String videoId) =>
      _answer('radio', 'radio $videoId', _many('r${videoId.substring(0, 3)}'));
  @override
  Future<AccountHome> accountHome() => _answer(
      'home',
      'home',
      AccountHome(
          songs: _many('hm'),
          mixIds: const ['RDmixA', 'RDmixB', 'RDmixC', 'RDmixD']));
  @override
  Future<List<Track>> mix(String playlistId) => _answer(
      'mix', 'mix $playlistId', _many(playlistId.substring(2), 5));
  @override
  Future<List<Track>> charts() => _answer('charts', 'charts', _many('ch'));
  @override
  Future<List<Track>> newReleases() =>
      _answer('releases', 'releases', _many('nr'));
  @override
  Future<List<Track>> playlist(String playlistId) =>
      _answer('playlist', 'playlist $playlistId', _many('pl'));
}

/// The first radio asked never answers, the others have only two songs.
class _OneSlowRadio extends _Backend {
  var _asked = 0;

  @override
  Future<List<Track>> radio(String videoId) {
    calls.add('radio $videoId');
    if (_asked++ == 0) return Completer<List<Track>>().future;
    return Future.value(_many('r${videoId.substring(0, 3)}', 2));
  }
}

/// The account's shelves answer when the test says so.
class _SlowHome extends _Backend {
  final homes = <Completer<AccountHome>>[];

  @override
  Future<AccountHome> accountHome() {
    calls.add('home');
    homes.add(Completer());
    return homes.last.future;
  }
}

ExploreSourceLoader _loader(_Backend backend,
        {int seed = 1, Duration? timeout, Duration? grace}) =>
    ExploreSourceLoader(
      backend: backend,
      random: Random(seed),
      timeout: timeout ?? const Duration(milliseconds: 200),
      grace: grace ?? const Duration(milliseconds: 40),
    );

final _history = ExploreListening(
  liked: [
    for (var i = 0; i < 8; i++) _t('lk$i', artist: 'Liked $i', name: 'Liked $i')
  ],
  recent: [
    for (var i = 0; i < 8; i++) _t('rc$i', artist: 'Recent $i', name: 'Recent $i')
  ],
);

void main() {
  test('signed in: the account, its mixes, radios and the charts', () async {
    final backend = _Backend();
    final sources = await _loader(backend)
        .load(listening: _history, account: 'me');
    expect(sources.radios, hasLength(3));
    expect(sources.radios.every((r) => r.tracks.isNotEmpty), isTrue);
    expect(backend.named('home'), hasLength(1));
    expect(backend.named('mix'), hasLength(2));
    expect(backend.named('mix').toSet(), hasLength(2));
    expect(sources.account, hasLength(5 + 5 + 10));
    expect(sources.regionalChart, isNotEmpty);
    expect(sources.curated, isEmpty);
    expect(backend.named('playlist'), isEmpty);
  });

  test('signed out with history: radios from it, charts, new releases',
      () async {
    final backend = _Backend();
    final sources = await _loader(backend).load(listening: _history);
    expect(sources.radios, hasLength(3));
    expect(sources.account, isEmpty);
    expect(sources.regionalChart, isNotEmpty);
    expect(sources.newReleases, isNotEmpty);
    expect(backend.named('home'), isEmpty);
    expect(backend.named('playlist'), isEmpty);
    // The seeds are the listener's own songs, and name their radios.
    final mine = {
      for (final t in [..._history.liked, ..._history.recent]) t.id
    };
    for (final r in sources.radios) {
      expect(mine, contains(r.seedId));
      expect(r.name, matches(r'^(Liked|Recent) \d$'));
    }
    expect({for (final r in sources.radios) r.seedId}, hasLength(3));
  });

  test('signed out with no history: charts, releases, two playlists',
      () async {
    final backend = _Backend();
    final sources =
        await _loader(backend).load(listening: const ExploreListening());
    expect(sources.radios, isEmpty);
    expect(backend.named('playlist').toSet(), hasLength(2));
    expect(sources.curated, isNotEmpty);
    expect(sources.regionalChart, isNotEmpty);
    expect(sources.newReleases, isNotEmpty);
  });

  test('what the app already holds is not asked for again', () async {
    final backend = _Backend();
    final sources = await _loader(backend).load(
        listening: ExploreListening(
            trending: _many('tr'), newReleases: _many('pr')));
    expect(backend.named('charts'), isEmpty);
    expect(backend.named('releases'), isEmpty);
    expect(sources.regionalChart.first.id, startsWith('tr'));
  });

  test('other seeds each load', () async {
    final loader = _loader(_Backend());
    final a = await loader.load(listening: _history);
    final b = await loader.load(listening: _history);
    expect(
        {for (final r in a.radios) r.seedId}
            .intersection({for (final r in b.radios) r.seedId}),
        isEmpty);
  });

  test('the current song is one of the likelier seeds', () async {
    final current = _t('now', name: 'Now Playing (Official Video)');
    var drawn = 0;
    for (var seed = 0; seed < 100; seed++) {
      final sources = await _loader(_Backend(), seed: seed)
          .load(anchor: current, listening: _history);
      for (final r in sources.radios) {
        if (r.seedId != current.id) continue;
        drawn++;
        expect(r.name, 'Now Playing');
      }
    }
    // Any one of the sixteen others is in about one load in six.
    expect(drawn, greaterThan(30));
    expect(drawn, lessThan(90));
  });

  test('a most-played song names its radio after the artist', () async {
    final track = _t('mp', artist: 'Arijit Singh, Pritam', name: 'Sajni');
    final sources = await _loader(_Backend()).load(
        listening: ExploreListening(
            liked: [track], playCounts: {track.id: 20}));
    expect(sources.radios.single.name, 'Arijit Singh');
    expect(sources.radios.single.kind, RadioSeed.artist);
  });

  test('a failing source is only absent', () async {
    final backend = _Backend(fail: {'radio', 'home', 'releases'});
    final sources = await _loader(backend)
        .load(listening: _history, account: 'me');
    expect(sources.radios.every((r) => r.tracks.isEmpty), isTrue);
    expect(sources.account, isEmpty);
    expect(sources.newReleases, isEmpty);
    expect(sources.regionalChart, isNotEmpty);
  });

  test('a source that hangs does not hold up the rest', () async {
    final backend = _Backend(hang: {'home'});
    final clock = Stopwatch()..start();
    final sources = await _loader(backend,
            timeout: const Duration(seconds: 20))
        .load(listening: _history, account: 'me');
    expect(clock.elapsed, lessThan(const Duration(seconds: 2)));
    expect(sources.regionalChart, isNotEmpty);
    expect(sources.radios.first.tracks, isNotEmpty);
    expect(sources.account, isEmpty);
  });

  test('when everything hangs the time limit ends it', () async {
    final backend = _Backend(hang: {'radio', 'charts', 'releases'});
    final sources = await _loader(backend).load(listening: _history);
    expect(sources.regionalChart, isEmpty);
    expect(sources.favorites, isNotEmpty);
  }, timeout: const Timeout(Duration(seconds: 5)));

  test('answers are kept; an empty or failed one is asked again', () async {
    final backend = _Backend(fail: {'releases'});
    final loader = _loader(backend);
    await loader.load(listening: const ExploreListening());
    await loader.load(listening: const ExploreListening());
    expect(backend.named('charts'), hasLength(1));
    expect(backend.named('releases'), hasLength(2));
  });

  test('another account is not given the last one\'s answers', () async {
    final backend = _Backend();
    final loader = _loader(backend);
    await loader.load(listening: _history, account: 'me');
    await loader.load(listening: _history, account: 'me');
    expect(backend.named('home'), hasLength(1));
    await loader.load(listening: _history, account: 'you');
    expect(backend.named('home'), hasLength(2));
    final out = await loader.load(listening: _history);
    expect(out.account, isEmpty);
  });

  test('low data: one radio and no mixes', () async {
    final backend = _Backend();
    final sources = await _loader(backend)
        .load(listening: _history, account: 'me', lowData: true);
    expect(sources.radios, hasLength(1));
    expect(backend.named('mix'), isEmpty);
    expect(sources.account, isNotEmpty);
  });

  test('a mix already fetched is not fetched again', () async {
    final backend = _Backend();
    final loader = _loader(backend);
    for (var i = 0; i < 8; i++) {
      await loader.load(listening: _history, account: 'me');
    }
    final mixes = backend.named('mix');
    expect(mixes.length, mixes.toSet().length);
    expect(mixes.length, inInclusiveRange(2, 4));
  });

  test('a late answer for the account before asks for none of its mixes',
      () async {
    final backend = _SlowHome();
    final loader = _loader(backend,
        timeout: const Duration(seconds: 5),
        grace: const Duration(seconds: 5));
    final first = loader.load(listening: _history, account: 'me');
    final second = loader.load(listening: _history, account: 'you');
    expect(backend.homes, hasLength(2));
    backend.homes[0].complete(
        AccountHome(songs: _many('old'), mixIds: const ['RDold1', 'RDold2']));
    final before = await first;
    expect(backend.named('mix'), isEmpty);
    expect(before.account, isEmpty);
    backend.homes[1].complete(
        AccountHome(songs: _many('new'), mixIds: const ['RDnew1', 'RDnew2']));
    final after = await second;
    expect(backend.named('mix').toSet(), {'mix RDnew1', 'mix RDnew2'});
    expect(after.account.where((t) => t.id.startsWith('old')), isEmpty);
    expect(after.signedIn, isTrue);
  });

  test('what the app holds starts the short wait beside a hanging radio',
      () async {
    final clock = Stopwatch()..start();
    final sources = await _loader(_OneSlowRadio(),
            timeout: const Duration(seconds: 20))
        .load(
            listening: ExploreListening(
                liked: _history.liked,
                recent: _history.recent,
                trending: _many('tr'),
                newReleases: _many('pr')));
    expect(clock.elapsed, lessThan(const Duration(seconds: 2)));
    expect(sources.radios.where((r) => r.tracks.isNotEmpty), hasLength(2));
  });

  test('with taste to go on, charts in hand do not open the feed alone',
      () async {
    final clock = Stopwatch()..start();
    final sources = await _loader(_Backend(hang: {'radio'}),
            timeout: const Duration(milliseconds: 300),
            grace: const Duration(milliseconds: 10))
        .load(
            listening: ExploreListening(
                liked: _history.liked,
                trending: _many('tr'),
                newReleases: _many('pr')));
    expect(clock.elapsed, greaterThan(const Duration(milliseconds: 250)));
    expect(sources.regionalChart, isNotEmpty);
  });

  test('each account spends its own seeds', () async {
    final loader = _loader(_Backend());
    final six = ExploreListening(liked: _history.liked.take(6).toList());
    Set<String> seeds(ExploreSources s) => {for (final r in s.radios) r.seedId};
    final first = seeds(await loader.load(listening: six, account: 'me'));
    await loader.load(listening: six, account: 'you');
    final again = seeds(await loader.load(listening: six, account: 'me'));
    expect(again.intersection(first), isEmpty);
  });

  test('a seed is named for how the listener knows it', () async {
    final liked = _t('lik', name: 'Liked One (DH Orchestral Version)');
    final heard = _t('hrd', name: 'Heard One');
    final sources = await _loader(_Backend()).load(
        listening: ExploreListening(liked: [liked], recent: [heard]));
    final named = {
      for (final r in sources.radios) r.seedId: (r.kind, r.name)
    };
    expect(named[liked.id], (RadioSeed.liked, 'Liked One'));
    expect(named[heard.id], (RadioSeed.played, 'Heard One'));
  });

  test('offline: nothing is asked', () async {
    final backend = _Backend();
    final sources = await _loader(backend)
        .load(listening: _history, account: 'me', offline: true);
    expect(backend.calls, isEmpty);
    expect(sources.favorites, isNotEmpty);
  });
}
