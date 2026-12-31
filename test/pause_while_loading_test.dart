// Pause, stop and next while a song is still loading: the listener's latest
// wish is the one that holds when the song arrives.

import 'dart:async';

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

  final a = song('A'), b = song('B');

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

  /// A tapped, its link still being looked for.
  Future<void> tapA() async {
    provider.playTrackList([a, b], playlistId: 'list').ignore();
    await settle();
  }

  test('pause while loading: the song arrives and stays quiet', () async {
    await tapA();
    await provider.pauseTrack();
    resolver.finish(a.id);
    await settle(400);

    expect(audio.window, contains(a.id), reason: 'it still finishes loading');
    expect(audio.audible, isNull);
    expect(provider.currentTrack?.id, a.id);
    expect(provider.isPlaying, isFalse);

    await provider.resumeTrack();
    await settle();
    expect(audio.audible, a.id);
  });

  test('the bar dragged while the player gets ready: the song goes there',
      () async {
    await tapA();
    await provider.seekTo(const Duration(seconds: 10));
    audio.readyGate = Completer<void>();
    resolver.finish(a.id);
    await settle(400);
    expect(audio.startedAt, const Duration(seconds: 10));

    await provider.seekTo(const Duration(seconds: 40));
    audio.readyGate!.complete();
    await settle();

    expect(audio.seeks, [const Duration(seconds: 40)]);
    expect(provider.position, const Duration(seconds: 40));
  });

  test('play again before it arrives: it plays, and loads once', () async {
    await tapA();
    await provider.pauseTrack();
    await provider.resumeTrack();
    resolver.finish(a.id);
    await settle(400);

    expect(audio.audible, a.id);
    expect(resolver.asked.where((id) => id == a.id), hasLength(1));
  });

  test('a newer tap beats the pause and the load before it', () async {
    await tapA();
    await provider.pauseTrack();
    provider.playTrack(b, setContext: false).ignore();
    await settle();
    resolver
      ..finish(b.id)
      ..finish(a.id);
    await settle(400);

    expect(audio.audible, b.id);
  });

  test('the player naming the song before while the next loads changes nothing',
      () async {
    await tapA();
    resolver.finish(a.id);
    await settle(400);
    provider.playTrack(b, setContext: false).ignore();
    await settle();
    final shown = <String?>[];
    provider.addListener(() => shown.add(provider.currentTrack?.id));

    audio.reportItem(a.id); // its window is taken down for the new one
    await settle();
    resolver.finish(b.id);
    await settle(400);

    expect(shown, isNotEmpty);
    expect(shown.toSet(), {b.id});
    expect(audio.audible, b.id);

    audio.reportItem(a.id); // from then on it is a real change
    await settle();
    expect(provider.currentTrack?.id, a.id);
  });

  test('stop while loading: nothing sounds when the link arrives', () async {
    await tapA();
    provider.stopTrack();
    resolver.finish(a.id);
    await settle(400);

    expect(audio.audible, isNull);
    expect(audio.coming, isNull, reason: 'the session is not left loading');
  });

  test('previous while loading a first song keeps that one load', () async {
    await tapA();
    await provider.skipToPrevious();
    resolver.finish(a.id);
    await settle(400);

    expect(audio.audible, a.id);
    expect(resolver.asked.where((id) => id == a.id), hasLength(1));
    expect(audio.coming, isNull);
  });

  test('next while loading takes over; a pause after it holds for that song',
      () async {
    await tapA();
    final next = provider.skipToNext();
    await settle();
    await provider.pauseTrack();
    resolver
      ..finish(a.id)
      ..finish(b.id);
    await next;
    await settle(400);

    expect(provider.currentTrack?.id, b.id);
    expect(audio.window[audio.index], b.id);
    expect(audio.audible, isNull);
  });

  test('a pause at the end of a song, the next still unfound, holds', () async {
    await provider.setAutoplayEnabled(false);
    resolver.finish(a.id);
    await tapA();
    await settle(400);
    audio.reportCompleted();
    await settle();

    await provider.pauseTrack();
    resolver.finish(b.id);
    await settle(400);

    expect(audio.audible, isNull);
    expect(provider.isPlaying, isFalse);
    expect(audio.window.where((id) => id == b.id), hasLength(1));
  });

  test('paused, then the song turns out unplayable: nothing else starts',
      () async {
    resolver.finish(a.id);
    await tapA();
    await settle(400);
    final c = song('C'), d = song('D');
    provider.addToQueue(d);
    resolver.finish(d.id);

    // The queue moving on by itself, to a song still being looked for.
    provider.playTrack(c, setContext: false, byListener: false).ignore();
    await settle();
    await provider.pauseTrack();
    resolver.fail(c.id);
    await settle(1800);

    expect(audio.audible, isNull);
    expect(provider.currentTrack?.id, c.id);
    expect(provider.isPlaying, isFalse);
  });
}
