// The sleep timer against the real provider and a scripted player: the newest
// choice is the only one in force, and "End of Track" ends on the current song.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/services/transition/transition_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_lyrics_world.dart';
import 'support/fake_playback.dart';

/// A radio the test answers by hand.
class _Radio extends QuietInnerTube {
  final Completer<List<Track>> answer = Completer<List<Track>>();

  @override
  Future<List<Track>> getRadioTracks(String videoId, {int limit = 15}) =>
      answer.future;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeAudio audio;
  late FakeResolver resolver;
  late MusicProvider provider;
  late TransitionSettings settings;

  final a = song('A'), c = song('C');

  Future<void> start({QuietInnerTube? tube, bool sleepFade = false}) async {
    SharedPreferences.setMockInitialValues({});
    mockPlaybackChannels();
    audio = FakeAudio()..currentDuration = const Duration(seconds: 200);
    resolver = FakeResolver()
      ..finish(a.id)
      ..finish(c.id);
    settings = TransitionSettings();
    await settings.setSleepFade(sleepFade);
    provider = MusicProvider(
      audioService: audio,
      streamResolution: resolver.service,
      innerTubeService: tube ?? QuietInnerTube(),
      lyricsService: FakeLyricsWorld().service,
      transitionSettings: settings,
    );
    await settle(400); // init subscribes to the player
  }

  tearDown(() => provider.dispose());

  Future<void> playingA() async {
    await provider.playTrackList([a, c], playlistId: 'first');
    await settle();
    expect(audio.audible, a.id);
    expect(audio.window, [a.id, c.id]);
  }

  test('ten minutes more: counted from what is left, and only while it runs',
      () async {
    await start();
    provider.extendSleepTimer(10);
    expect(provider.sleepTimerChoice, isNull);
    provider.setSleepTimer(15);
    provider.extendSleepTimer(10);
    expect(provider.sleepTimerChoice, 25);
    expect(provider.sleepLeft!.inMinutes, 24);
    provider.setSleepTimer(0);
    expect(provider.sleepLeft, isNull);
    provider.extendSleepTimer(10);
    expect(provider.sleepTimerChoice, 0);
    provider.setSleepTimer(-1);
  });

  test('a song that ends on End of Track stops there; the next is never started', () async {
    await start();
    await playingA();

    provider.setSleepTimer(0);
    await settle();
    expect(audio.window, [a.id], reason: 'nothing to move on to');

    await audio.endSong();
    await settle();
    expect(audio.audible, isNull);
    expect(audio.window, isNot(contains(c.id)));
    expect(provider.currentTrack?.id, a.id);
    expect(provider.sleepTimerChoice, isNull, reason: 'spent');
  });

  test('once spent, the next song played ends into the one after it', () async {
    await start();
    await playingA();
    provider.setSleepTimer(0);
    await settle();
    await audio.endSong();
    await settle();

    final b = song('B'), e = song('E');
    resolver
      ..finish(b.id)
      ..finish(e.id);
    await provider.playTrackList([b, e], playlistId: 'second');
    await settle();
    await audio.endSong();
    await settle();
    expect(provider.currentTrack?.id, e.id);
    expect(audio.audible, e.id);
  });

  for (final next in {'Turn Off': -1, 'choosing minutes': 30}.entries) {
    test('${next.key} clears End of Track and the queue comes back', () async {
      await start();
      await playingA();
      provider.setSleepTimer(0);
      await settle();
      provider.setSleepTimer(next.value);
      await settle();
      expect(provider.sleepTimerChoice, next.value < 0 ? isNull : next.value);
      expect(audio.window, [a.id, c.id]);

      await audio.endSong();
      await settle();
      expect(provider.currentTrack?.id, c.id);
      expect(audio.audible, c.id);
      provider.setSleepTimer(-1);
    });
  }

  test('a looping song ends too, and loops again afterwards', () async {
    await start();
    await playingA();
    provider.setRepeatMode(RepeatMode.one);
    await settle();

    provider.setSleepTimer(0);
    await settle();
    expect(audio.repeatOne, isFalse);

    await audio.endSong();
    await settle();
    expect(audio.audible, isNull);
    expect(provider.sleepTimerChoice, isNull);
    expect(audio.repeatOne, isTrue, reason: 'the repeat button still says one');
  });

  test('repeat chosen while End of Track waits does not loop the song', () async {
    await start();
    await playingA();
    provider.setSleepTimer(0);
    await settle();
    provider.setRepeatMode(RepeatMode.one);
    await settle();
    expect(audio.repeatOne, isFalse);
    provider.setSleepTimer(-1);
    await settle();
    expect(audio.repeatOne, isTrue);
  });

  test('a radio answer arriving after the choice is not put behind the song', () async {
    final radio = _Radio();
    await start(tube: radio);
    await provider.playTrackList([a], playlistId: 'one');
    await settle();

    provider.setSleepTimer(0);
    await settle();
    radio.answer.complete([c]);
    await settle(200);
    expect(audio.window, [a.id]);

    await audio.endSong();
    await settle(200);
    expect(audio.audible, isNull);
    expect(provider.currentTrack?.id, a.id);
  });

  test('next on the lock screen is a skip, not the song ending', () async {
    await start();
    await playingA();
    provider.setSleepTimer(0);
    await settle();

    audio.pressNext();
    await settle(200);
    expect(audio.audible, c.id);
    expect(provider.sleepTimerChoice, 0, reason: 'it now applies to this song');

    await audio.endSong();
    await settle(200);
    expect(audio.audible, isNull);
    expect(provider.currentTrack?.id, c.id);
  });

  test('gone back to the song before, the one left is not started again', () async {
    await start();
    await provider.playTrackList([a, c], initialIndex: 1, playlistId: 'first');
    await settle();
    expect(audio.window, [a.id, c.id]);
    provider.setSleepTimer(0);
    await settle();

    await provider.skipToPrevious();
    await settle();
    expect(audio.audible, a.id);
    expect(audio.window, [a.id]);
  });

  test('with fade on sleep, the fade ends the song and spends the choice', () async {
    await start(sleepFade: true);
    await playingA();
    audio.currentDuration = const Duration(seconds: 3);
    audio.activePosition = const Duration(seconds: 2);
    provider.setSleepTimer(0);
    await settle();
    audio.activePosition = const Duration(seconds: 3);
    await settle(200);

    expect(audio.audible, isNull);
    expect(provider.currentTrack?.id, a.id);
    expect(provider.sleepTimerChoice, isNull);
  });
}
