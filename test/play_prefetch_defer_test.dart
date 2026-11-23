// What a song start prefetches, and when.
//
// Artist and album pages, and the lyrics of the songs coming up, are large
// documents decoded on the UI isolate. Fetched the instant a song starts they
// land inside the player opening and the track-change animations, so they wait
// two seconds, and a newer play replaces the pending run: skipping through songs
// prefetches only for the one that stays.
//
// `playTrack` cannot be driven here (it needs the player, the network and the
// stream resolver), so the tests drive the step it ends with.

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/services/lyrics/lyrics_service.dart';
import 'package:music_streaming_app/services/lyrics/paxsenix_key_store.dart';

import 'support/fake_lyrics_world.dart';

const _ms = Duration(milliseconds: 1);

Track track(String id) => Track(
      id: id,
      trackName: 'Song $id',
      artistName: 'Artist $id',
      albumName: 'Album $id',
      previewUrl: '',
      durationMs: 200000,
      source: 'youtube',
    );

/// Records the lyric prefetches it is asked for instead of running the race.
class _SpyLyrics extends LyricsService {
  _SpyLyrics()
      : super.forTesting(
          cache: FakeLyricsCache(),
          keys: PaxSenixKeyStore(storage: MemorySecrets()),
        );

  final List<List<Map<String, String>>> prefetches = [];

  @override
  void prefetchLyrics(
    List<Map<String, String>> tracks, {
    bool prioritizeSyllable = true,
    bool syncedOnly = false,
  }) =>
      prefetches.add(tracks);
}

/// Records the artist/album prefetches instead of calling InnerTube.
class _SpyProvider extends MusicProvider {
  _SpyProvider(LyricsService lyrics) : super(lyricsService: lyrics);

  final List<String> metadataFor = [];

  @override
  Future<void> prefetchMetadata(Track track) async => metadataFor.add(track.id);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _SpyLyrics lyrics;
  late _SpyProvider provider;
  final all = [for (final id in 'abcdefg'.split('')) track(id)];

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    lyrics = _SpyLyrics();
    provider = _SpyProvider(lyrics);
    // Let init's own work (home feed, local scan) finish: it is not a song start.
    await Future<void>.delayed(_ms * 600);
    provider.debugSetPlaybackContext(all, all.first);
    lyrics.prefetches.clear();
    provider.metadataFor.clear();
  });

  tearDown(() {
    try {
      provider.dispose();
    } catch (_) {}
  });

  testWidgets('neither prefetch runs before two seconds, both run after',
      (tester) async {
    provider.schedulePlayPrefetch(all.first);

    await tester.pump(_ms * 1999);
    expect(provider.metadataFor, isEmpty);
    expect(lyrics.prefetches, isEmpty);

    await tester.pump(_ms * 2);
    expect(provider.metadataFor, ['a']);
    expect(lyrics.prefetches, hasLength(1));
  });

  testWidgets('the upcoming lyrics are the same three songs plus three queued',
      (tester) async {
    for (final id in 'xyzw'.split('')) {
      provider.addToQueue(track(id));
    }
    provider.schedulePlayPrefetch(all.first);
    await tester.pump(_ms * 2000);

    final asked = lyrics.prefetches.single.map((t) => t['title']).toList();
    expect(asked, [
      'Song b', 'Song c', 'Song d', // the next three of the collection
      'Song x', 'Song y', 'Song z', // the first three queued
    ]);
  });

  testWidgets('a newer play within two seconds replaces the first one\'s run',
      (tester) async {
    provider.schedulePlayPrefetch(all[0]);
    await tester.pump(_ms * 1000);
    provider.schedulePlayPrefetch(all[1]);

    // Two and a half seconds after the first play: its run would have fired.
    await tester.pump(_ms * 1500);
    expect(provider.metadataFor, isEmpty);
    expect(lyrics.prefetches, isEmpty);

    await tester.pump(_ms * 500);
    expect(provider.metadataFor, ['b'], reason: 'only the last play prefetches');
    expect(lyrics.prefetches, hasLength(1));
  });

  testWidgets('a play that opts out of metadata still prefetches the lyrics',
      (tester) async {
    provider.schedulePlayPrefetch(all.first, metadata: false);
    await tester.pump(_ms * 2000);

    expect(provider.metadataFor, isEmpty, reason: 'Explore plays save the data');
    expect(lyrics.prefetches, hasLength(1));
  });

  testWidgets('disposing the provider cancels the pending run', (tester) async {
    provider.schedulePlayPrefetch(all.first);
    provider.dispose();

    // The framework also fails a test that ends with a timer still pending.
    await tester.pump(_ms * 3000);
    expect(provider.metadataFor, isEmpty);
    expect(lyrics.prefetches, isEmpty);
  });
}
