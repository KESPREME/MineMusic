// The song that follows is read before it is wanted, so that the change to it
// is one moment: clock, names and colours in the same notify.

import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppLifecycleState;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/services/transition/transition_engine.dart';
import 'package:music_streaming_app/services/transition/transition_planner.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_lyrics_world.dart';
import 'support/fake_playback.dart';

/// One red pixel.
final _png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFBQIAX8jx0gAAAABJRU5ErkJggg==');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // A picture server of this machine: colours are read from a cover's link.
  late HttpServer server;
  late String picture;

  setUpAll(() async {
    HttpOverrides.global = null;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) {
      final there = !request.uri.path.contains('gone');
      request.response.statusCode = there ? 200 : 404;
      if (there) request.response.add(_png);
      request.response.close();
    });
    picture = 'http://127.0.0.1:${server.port}';
  });
  tearDownAll(() => server.close(force: true));

  late FakeAudio audio;
  late FakeResolver resolver;
  late MusicProvider provider;
  late Track a, b, c;

  Track covered(String name, {String? art}) =>
      song(name).copyWith(albumArtUrl: '$picture/${art ?? name}.png');

  setUp(() async {
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
    SharedPreferences.setMockInitialValues({});
    mockPlaybackChannels();
    audio = FakeAudio();
    resolver = FakeResolver();
    a = covered('A');
    b = covered('B');
    c = covered('C');
    provider = MusicProvider(
      audioService: audio,
      streamResolution: resolver.service,
      innerTubeService: QuietInnerTube(),
      lyricsService: FakeLyricsWorld().service,
    );
    await settle(400);
    for (final t in [a, b, c]) {
      resolver.finish(t.id);
    }
  });
  tearDown(() => provider.dispose());

  Future<void> play(List<Track> list) async {
    await provider.playTrackList(list, playlistId: 'list');
    await waitUntil(() => audio.nextWindowTrackId == list[1].id, 'a window');
    audio.reportDuration(const Duration(seconds: 200));
    await settle();
  }

  Future<void> reach(int seconds) async {
    audio.reportPosition(Duration(seconds: seconds));
    await settle();
  }

  test('nothing is read ahead in the middle of a song, the next one near its end',
      () async {
    await play([a, b, c]);
    await reach(60);
    expect(provider.nextSong.value, isNull);

    var said = 0;
    provider.nextSong.addListener(() => said++);
    await reach(175);
    await waitUntil(() => provider.nextSong.value?.palette != null, 'colours');
    expect(provider.nextSong.value!.track.id, b.id);
    expect(provider.paletteService.trackId, a.id,
        reason: 'read, not put on show');

    // Told twice, the song and then its colours, and not once per tick.
    for (var i = 176; i < 190; i++) {
      await reach(i);
    }
    expect(said, 2);
  });

  test('a mix that names it has it read at once', () async {
    await play([a, b]);
    await reach(60);
    provider.transitions.upcoming.value = UpcomingMix(
      currentId: a.id,
      nextId: b.id,
      durationMs: 200000,
      kind: PlanKind.beatmatched,
      reason: 'test',
      startAtMs: 180000,
      endAtMs: 195000,
    );
    await waitUntil(() => provider.nextSong.value?.palette != null, 'colours');
    expect(provider.nextSong.value!.track.id, b.id);
  });

  test('the change to a song read ahead brings its colours in the same notify',
      () async {
    await play([a, b]);
    await reach(180);
    await waitUntil(() => provider.nextSong.value?.palette != null, 'colours');

    final seen = <(String?, String?)>[];
    provider.addListener(() => seen.add(
        (provider.currentTrack?.id, provider.paletteService.trackId)));
    await audio.endSong();
    await waitUntil(() => provider.currentTrack?.id == b.id, 'the next song');

    expect(seen.firstWhere((s) => s.$1 == b.id).$2, b.id);
    expect(provider.nextSong.value, isNull);
  });

  test('a changed queue replaces it', () async {
    await play([a, b]);
    await reach(180);
    await waitUntil(() => provider.nextSong.value != null, 'the next song');

    audio.window[1] = c.id;
    provider.debugRegisterWindowed(c);
    await reach(181);
    expect(provider.nextSong.value!.track.id, c.id);
  });

  test('nothing is read in the background', () async {
    await play([a, b]);
    provider.didChangeAppLifecycleState(AppLifecycleState.paused);
    await reach(180);
    expect(provider.nextSong.value, isNull);

    provider.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await waitUntil(() => provider.nextSong.value?.palette != null, 'colours');

    provider.didChangeAppLifecycleState(AppLifecycleState.paused);
    expect(provider.nextSong.value, isNull);
  });

  test('a cover that cannot be read is left quietly', () async {
    b = covered('B', art: 'gone');
    await play([a, b]);
    await waitUntil(() => provider.paletteGenerator != null, 'colours');
    final colours = provider.paletteGenerator;
    await reach(180);
    await settle(200);
    expect(provider.nextSong.value!.track.id, b.id);
    expect(provider.nextSong.value!.palette, isNull);
    expect(provider.paletteGenerator, same(colours));
  });
}
