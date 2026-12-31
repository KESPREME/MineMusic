// What next, previous and play do without a connection: they say so, they cost
// the listener nothing, and the music goes on when the connection is back.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/widgets/fallback_network_image.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_lyrics_world.dart';
import 'support/fake_playback.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeAudio audio;
  late FakeResolver resolver;
  late MusicProvider provider;
  late List<String> notices;

  final a = song('A'), c = song('C'), b = song('B');

  Future<void> start() async {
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
    notices = [];
    provider.notices.listen(notices.add);
    for (final s in [a, b, c]) {
      resolver.finish(s.id);
    }
  }

  tearDown(() {
    try {
      provider.dispose();
    } catch (_) {}
  });

  test('a skip that cannot be had leaves the song and the queue alone', () async {
    await start();
    await provider.playTrackList([a, c], playlistId: 'list');
    await settle();
    expect(audio.audible, a.id);

    provider.goOffline();
    for (var i = 0; i < 3; i++) {
      await provider.skipToNext();
      await settle();
    }
    expect(audio.audible, a.id, reason: 'what is playing plays on');
    expect(provider.currentTrack?.id, a.id);
    expect(notices, hasLength(3));
    expect(notices.first, contains("isn't on this phone"));

    provider.goOnline();
    await settle();
    expect(audio.audible, a.id, reason: 'and the connection does not skip it');
    await provider.skipToNext();
    await settle();
    expect(audio.audible, c.id, reason: 'the song was still queued');
  });

  test('play on a stopped song keeps it, and it starts with the connection',
      () async {
    await start();
    provider.debugSetCurrentTrack(a); // as a restored session leaves it
    provider.goOffline();

    await provider.resumeTrack();
    await settle();
    expect(provider.currentTrack?.id, a.id, reason: 'it used to vanish');
    expect(audio.audible, isNull);
    expect(notices.single, contains('back online'));

    provider.goOnline();
    await settle(400);
    expect(audio.audible, a.id);
  });

  for (final tapped in [true, false]) {
    test('the connection goes while a ${tapped ? 'tapped' : 'following'} song loads: it starts later',
        () async {
      await start();
      resolver.ready.clear();
      if (tapped) {
        unawaited(provider.playTrack(b));
      } else {
        resolver.finish(a.id);
        await provider.playTrackList([a, b], playlistId: 'list');
        await settle();
        unawaited(provider.skipToNext());
      }
      await settle();
      expect(provider.currentTrack?.id, b.id);

      provider.goOffline();
      resolver.fail(b.id);
      await settle(2500);
      expect(audio.audible, isNull);
      expect(provider.currentTrack?.id, b.id);

      resolver.finish(b.id);
      provider.goOnline();
      await settle(400);
      expect(audio.audible, b.id);
    });
  }

  test('what the listener does meanwhile wins over the song that waited',
      () async {
    await start();
    provider.debugSetCurrentTrack(a);
    provider.goOffline();
    await provider.resumeTrack();
    await provider.stopTrack();

    provider.goOnline();
    await settle(400);
    expect(audio.audible, isNull);
  });

  test('a tapped song that cannot be had is said, and changes nothing', () async {
    await start();
    await provider.playTrackList([a, c], playlistId: 'list');
    await settle();
    provider.goOffline();

    await provider.playTrack(b);
    await settle();
    expect(audio.audible, a.id);
    expect(notices.single, contains(b.trackName));
  });

  testWidgets('a cover that failed is asked for again when the network is back',
      (tester) async {
    var online = false;
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: FallbackNetworkImage(
        urls: const ['one', 'two'],
        placeholder: const Text('none'),
        debugLoader: (context, url, onError) {
          if (online) return Text('cover $url');
          onError();
          return const Text('none');
        },
      ),
    ));
    await tester.pump();
    await tester.pump();
    expect(find.text('none'), findsOneWidget);

    online = true;
    FallbackNetworkImage.retryFailed();
    await tester.pump();
    expect(find.text('cover one'), findsOneWidget);
  });
}
