// How often a change of song rebuilds the app, and that nothing the listener
// sees waits for it.

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/services/lyrics/lyrics_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_lyrics_world.dart';
import 'support/fake_playback.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final a = song('A'), c = song('C'), b = song('B');
  late FakeAudio audio;
  late MusicProvider provider;
  late List<(String?, bool, bool)> seen; // (song, playing, lyrics loading)

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    mockPlaybackChannels();
    audio = FakeAudio();
    final resolver = FakeResolver()
      ..finish(a.id)
      ..finish(b.id)
      ..finish(c.id);
    final world = FakeLyricsWorld();
    world[LyricsProvider.lrcRed].reply(wordSyncedLines('words'),
        delay: const Duration(milliseconds: 100));
    provider = MusicProvider(
      audioService: audio,
      streamResolution: resolver.service,
      innerTubeService: QuietInnerTube(),
      lyricsService: world.service,
    );
    await settle(600);
    await provider.playTrackList([a, c], playlistId: 'first');
    await settle(600);
    seen = [];
    provider.addListener(() => seen.add((
          provider.currentTrack?.id,
          provider.isPlaying,
          provider.isLoadingLyrics
        )));
  });

  tearDown(() => provider.dispose());

  test('a tapped song', () async {
    await provider.playTrackList([b, c], playlistId: 'second');
    await settle(1000);

    // The old one stops; the new one's name; it sounds; it is noted as
    // played; its words.
    expect(seen.length, lessThanOrEqualTo(5), reason: 'was 9: $seen');
    expect(seen.where((s) => s.$1 == b.id).first, (b.id, false, true),
        reason: 'the new name is up before the player has started');
    expect(seen, contains((b.id, true, true)));
    expect(seen.last, (b.id, true, false));
  });

  test('a song the player moves on to by itself', () async {
    await audio.seekToNextInWindow();
    await settle(1000);

    expect(seen, [(c.id, true, true), (c.id, true, false)], reason: 'was 6');
  });
}
