// A song the listener picked is never swapped for another one. Only the queue
// moving by itself may skip a song that cannot play, and only so far.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/services/playback/playback_recovery.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_lyrics_world.dart';
import 'support/fake_playback.dart';

const _message = "Couldn't play this song. Tap play to try again.";

class _Tube extends QuietInnerTube {
  int forgotten = 0;

  @override
  void forgetPlaybackSession() => forgotten++;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeAudio audio;
  late FakeResolver resolver;
  late _Tube tube;
  late MusicProvider provider;
  late List<String> notices;

  final a = song('A'), b = song('B'), c = song('C'), d = song('D');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    mockPlaybackChannels();
    audio = FakeAudio();
    resolver = FakeResolver();
    tube = _Tube();
    provider = MusicProvider(
      audioService: audio,
      streamResolution: resolver.service,
      innerTubeService: tube,
      lyricsService: FakeLyricsWorld().service,
    );
    notices = [];
    provider.notices.listen(notices.add);
    await settle(400);
  });

  tearDown(() => provider.dispose());

  /// The three tries, with their waits between.
  Future<void> givenUp() => settle(1500);

  test('a tapped song that cannot load stays on screen, paused, and says so',
      () async {
    resolver
      ..fail(a.id)
      ..finish(b.id);

    await provider.playTrackList([a, b], playlistId: 'list');
    await givenUp();

    expect(provider.currentTrack?.id, a.id);
    expect(audio.audible, isNull);
    expect(provider.isPlaying, isFalse);
    expect(notices, [_message]);
  });

  test('play tries it again from nothing', () async {
    resolver.fail(a.id);
    await provider.playTrackList([a, b], playlistId: 'list');
    await givenUp();

    resolver
      ..failed.clear()
      ..finish(a.id);
    await provider.resumeTrack();
    await settle();

    expect(audio.audible, a.id);
    expect(tube.forgotten, 1, reason: 'the session id is not carried over');
  });

  test('failing twice still stays on it, with the queue kept', () async {
    resolver.fail(a.id);
    provider.addToQueue(d);
    await provider.playTrack(a, setContext: false);
    await givenUp();

    await provider.resumeTrack();
    await givenUp();

    expect(provider.currentTrack?.id, a.id);
    expect(provider.queue.map((t) => t.id), [d.id]);
  });

  test('Next after a failure plays the next one', () async {
    resolver
      ..fail(a.id)
      ..finish(b.id);
    await provider.playTrackList([a, b], playlistId: 'list');
    await givenUp();

    await provider.skipToNext();
    await settle();

    expect(audio.audible, b.id);
  });

  test('a song the player cannot keep open is not replaced either', () async {
    resolver
      ..finish(a.id)
      ..finish(b.id);
    await provider.playTrackList([a, b], playlistId: 'list');
    await settle();

    audio.onRecoveryStopped!(a.id, RecoveryStop.unplayable);
    await settle();

    expect(provider.currentTrack?.id, a.id);
    expect(audio.audible, isNull);
    expect(notices, [_message]);
  });

  test('one the queue moved on to by itself may be skipped', () async {
    resolver
      ..finish(a.id)
      ..finish(b.id)
      ..finish(c.id);
    await provider.playTrackList([a, b, c], playlistId: 'list');
    await settle(200);
    await audio.seekToNextInWindow(); // the song ran out into the next
    await settle();

    audio.onRecoveryStopped!(b.id, RecoveryStop.unplayable);
    await settle();

    expect(audio.audible, c.id);
    expect(notices.single, contains('Skipping'));
  });

  test('only a few in a row are skipped, then it stops and says why', () async {
    final rest = [for (final n in ['B', 'C', 'D', 'E', 'F']) song(n)];
    resolver.finish(a.id);
    for (final t in rest) {
      resolver.fail(t.id);
    }
    await provider.setAutoplayEnabled(false); // the list is all there is
    await provider.playTrackList([a, ...rest], playlistId: 'list');
    await settle(200);

    audio.reportCompleted(); // the song ends
    await settle(6000);

    expect(provider.currentTrack?.id, rest[3].id,
        reason: 'three skipped, stopped on the fourth');
    expect(audio.audible, isNull);
    expect(notices.last, contains('Several songs'));
  }, timeout: const Timeout(Duration(seconds: 30)));

  test('a song that fails while a newer one was picked changes nothing',
      () async {
    resolver.finish(b.id);
    unawaited(provider.playTrack(a));
    await settle();
    await provider.playTrack(b);
    resolver.fail(a.id);
    await givenUp();

    expect(audio.audible, b.id);
    expect(notices, isEmpty);
  });
}
