// While a song loads, the media session (notification, headset, lock screen)
// shows that song with what the listener wants of it, and audio focus and
// unplugged headphones are obeyed. The real AudioService and just_audio, over a
// platform with no audio in it.

import 'package:audio_service/audio_service.dart'
    show AudioProcessingState, MediaItem;
import 'package:audio_session/audio_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:music_streaming_app/services/audio_service.dart';
import 'package:music_streaming_app/services/playback/mine_audio_handler.dart';

import 'support/fake_just_audio.dart';

IndexedAudioSource _source(String id) =>
    AudioSource.uri(Uri.parse('https://x/$id'),
        tag: MediaItem(id: id, title: id));

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 80));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeJustAudio platform;
  late AudioService audio;
  late MineAudioHandler session;
  late int wishChanges;

  setUp(() {
    mockAudioChannels();
    platform = FakeJustAudio();
    JustAudioPlatform.instance = platform;
    session = MineAudioHandler();
    MineAudioHandler.shared = session;
    wishChanges = 0;
    audio = AudioService()..onLoadWishChanged = () => wishChanges++;
  });

  tearDown(() {
    MineAudioHandler.shared = null;
    audio.dispose();
  });

  void begin(String id) =>
      audio.beginLoad(id: id, title: id, artist: 'artist');

  Future<void> arrive(String id) async {
    audio.playSources([_source(id)]).ignore();
    await _settle();
  }

  void expectSession(String id,
      {required bool playing, required AudioProcessingState processing}) {
    expect(session.mediaItem.value?.id, id);
    expect(session.playbackState.value.playing, playing);
    expect(session.playbackState.value.processingState, processing);
  }

  test('loading is shown for the new song, never idle', () async {
    begin('a');
    expectSession('a',
        playing: true, processing: AudioProcessingState.loading);
    await audio.stop(); // the song before is silenced
    await _settle();
    expectSession('a',
        playing: true, processing: AudioProcessingState.loading);

    await arrive('a');
    audio.endLoad();
    await _settle();
    expectSession('a', playing: true, processing: AudioProcessingState.ready);
    expect(platform.deck.playing, isTrue);
  });

  test('pause while loading: the session says paused and it arrives silent',
      () async {
    begin('a');
    await audio.pause();
    expectSession('a',
        playing: false, processing: AudioProcessingState.loading);

    await arrive('a');
    audio.endLoad();
    await _settle();

    expectSession('a', playing: false, processing: AudioProcessingState.ready);
    expect(platform.deck.playing, isFalse);
    expect(platform.loads.single.uris, ['https://x/a']);
  });

  test('audio focus lost and given back while loading', () async {
    begin('a');
    audio.onInterruption(
        AudioInterruptionEvent(true, AudioInterruptionType.pause));
    expect(audio.loadWanted, isFalse);
    audio.onInterruption(
        AudioInterruptionEvent(false, AudioInterruptionType.pause));
    expect(audio.loadWanted, isTrue);
    expect(wishChanges, 2);

    await arrive('a');
    expect(platform.deck.playing, isTrue);
  });

  test('focus given back does not start a song the listener paused', () async {
    begin('a');
    await audio.pause();
    audio.onInterruption(
        AudioInterruptionEvent(true, AudioInterruptionType.pause));
    audio.onInterruption(
        AudioInterruptionEvent(false, AudioInterruptionType.pause));

    await arrive('a');
    expect(platform.deck.playing, isFalse);
  });

  test('headphones unplugged while loading: it arrives silent', () async {
    begin('a');
    audio.onBecomingNoisy();
    await arrive('a');
    expect(platform.deck.playing, isFalse);
    expect(wishChanges, 1);
  });

  test('a song that could not load stays in the session, paused', () async {
    begin('a');
    audio.holdSong(id: 'a', title: 'a', artist: 'artist');
    await audio.stop();
    await _settle();

    expectSession('a', playing: false, processing: AudioProcessingState.ready);
    expect(audio.isLoading, isFalse);
  });
}
