// A song that is already whole on disk plays from its file: nobody is asked for
// a link, and no connection is needed.

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_lyrics_world.dart';
import 'support/fake_playback.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeAudio audio;
  late FakeResolver resolver;
  late MusicProvider provider;

  final a = song('A'), b = song('B'), c = song('C');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    mockPlaybackChannels();
    audio = FakeAudio();
    resolver = FakeResolver();
    provider = MusicProvider(
      audioService: audio,
      streamResolution: resolver.service,
      innerTubeService: QuietInnerTube(),
      lyricsService: FakeLyricsWorld().service,
    );
    await settle(400);
  });

  tearDown(() => provider.dispose());

  test('a cached song plays without a link being asked for', () async {
    audio.cached.add(a.id);

    await provider.playTrack(a).timeout(const Duration(seconds: 2));
    await settle();

    expect(audio.audible, a.id);
    expect(audio.fromFile, contains(a.id));
    expect(resolver.asked, isNot(contains(a.id)));
  });

  test('the cached songs around it are not resolved either', () async {
    audio.cached.addAll([a.id, b.id, c.id]);

    await provider
        .playTrackList([a, b, c], playlistId: 'list')
        .timeout(const Duration(seconds: 2));
    await settle(200);

    expect(audio.window, [a.id, b.id, c.id]);
    expect(audio.fromFile, containsAll([a.id, b.id, c.id]));
    expect(resolver.asked, isEmpty);
  });

  test('it plays in offline mode, and so does the next one on disk', () async {
    audio.cached.addAll([a.id, b.id]);
    provider.goOffline();

    await provider
        .playTrackList([a, b], playlistId: 'list')
        .timeout(const Duration(seconds: 2));
    await settle(200);
    expect(audio.audible, a.id);

    await provider.skipToNext();
    await settle();

    expect(audio.audible, b.id);
    expect(resolver.asked, isEmpty);
  });

  test('a song that is not on disk is still refused offline', () async {
    final messages = <String>[];
    provider.notices.listen(messages.add);
    provider.goOffline();

    await provider.playTrack(a);
    await settle();

    expect(audio.audible, isNull);
    expect(messages.single, contains("isn't on this phone"));
  });
}
