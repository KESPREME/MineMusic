// Searches and fetches whose answers arrive late, fail, or are retried.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/services/home/ytm_home_source.dart';
import 'package:music_streaming_app/utils/network_config.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_playback.dart';

/// Search answers with one song named after the query, unless the query is in
/// [down].
class _SearchTube extends QuietInnerTube {
  final Set<String> down = <String>{};
  final List<String> asked = <String>[];

  List<Track> chart = [];

  @override
  Future<List<Track>> getTrendingTracks({int limit = 20}) async => chart;

  /// Queries that answer only when the test says so.
  final Map<String, Completer<List<Track>>> held = {};

  @override
  Future<List<Track>> searchSongs(String query, {int limit = 20}) async {
    asked.add(query);
    final wait = held[query];
    if (wait != null) return wait.future;
    if (down.contains(query)) throw Exception('down');
    return [song(query)];
  }
}

class _NoCharts extends QuietInnerTube {
  @override
  Future<List<Track>> getTrendingTracks({int limit = 20}) async =>
      throw Exception('charts down');
  @override
  Future<List<Track>> getNewReleases({int limit = 24}) async => [song('new')];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _SearchTube tube;
  late MusicProvider provider;

  Future<void> start() async {
    SharedPreferences.setMockInitialValues({});
    mockPlaybackChannels();
    tube = _SearchTube();
    provider =
        MusicProvider(audioService: FakeAudio(), innerTubeService: tube);
    await settle(400);
    tube.asked.clear();
  }

  tearDown(() {
    try {
      provider.dispose();
    } catch (_) {}
  });

  test('a search that keeps failing is not retried in a hot loop', () async {
    await start();
    // The first look at the network retries what is waiting, as it should.
    await waitUntil(
        () => provider.cellularBitrate == NetworkConfig.poorNetworkBitrate,
        'the first network check');
    tube.down.add('abc');

    await provider.searchTracks('abc');
    await settle(4500);

    expect(tube.asked.length, lessThanOrEqualTo(2),
        reason: 'the call and one immediate retry; after that the 45 s poller');
  });

  test('retrying an old search does not take over the newer one', () async {
    await start();
    tube.down.add('old');
    await provider.searchTracks('old');
    await settle();
    await provider.searchTracks('new');
    tube.down.clear();

    provider.goOffline();
    provider.goOnline(); // drains the retry queue
    await settle(300);

    expect(provider.activeSearchQuery, 'new');
    expect(provider.searchedTracks.single.id, videoId('new'));
  });

  test('clearing the search does not empty the cached answer', () async {
    await start();
    await provider.searchTracks('abc');
    provider.clearSearchResults();

    await provider.searchTracks('abc');

    expect(provider.searchedTracks, isNotEmpty);
    expect(provider.searchPhase, SearchPhase.results);
  });

  test('a search the network failed is asked again, not served from cache',
      () async {
    await start();
    provider.debugSetLocalTracks([song('abc local')]);
    tube.down.add('abc');
    await provider.searchTracks('abc');
    tube.down.clear();

    await provider.searchTracks('abc');

    expect(provider.searchedTracks.map((t) => t.id), contains(videoId('abc')));
  });

  test('an empty chart is asked for again, not cached', () async {
    await start();
    tube.chart = [];
    expect(await provider.fetchTrendingTracks(forceRefresh: true), isEmpty);

    tube.chart = [song('hit').copyWith(artistChannel: true)];
    expect((await provider.fetchTrendingTracks()).map((t) => t.trackName),
        ['Song hit']);
  });

  test('new releases still reach Home when the charts fail', () async {
    final feed = await FallbackHomeSource(_NoCharts()).fetch();

    expect(feed?.sections.map((s) => s.id), ['new_releases']);
  });

  test('a slow genre does not land on the genre opened after it', () async {
    await start();
    final rock = tube.held['rock music'] = Completer<List<Track>>();
    final first = provider.fetchGenreTracks('rock');
    await provider.fetchGenreTracks('pop');

    rock.complete([song('rock')]);
    await first;

    expect(provider.genreTracks.single.id, song('pop music').id);
  });
}
