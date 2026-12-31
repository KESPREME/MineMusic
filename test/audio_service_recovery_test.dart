// Playback errors through the real AudioService and the real just_audio player,
// over a platform with no audio in it (support/fake_just_audio.dart).

import 'dart:async';

import 'package:audio_service/audio_service.dart'
    show AudioProcessingState, MediaItem;
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:music_streaming_app/services/audio_service.dart';
import 'package:music_streaming_app/services/playback/mine_audio_handler.dart';
import 'package:music_streaming_app/services/playback/playback_recovery.dart';

import 'support/fake_just_audio.dart';

IndexedAudioSource _source(String id, [String? url]) =>
    AudioSource.uri(Uri.parse(url ?? 'https://x/$id'),
        tag: MediaItem(id: id, title: id));

final Matcher _at30 = predicate<Duration>(
    (d) => (d - const Duration(seconds: 30)).abs() < const Duration(seconds: 1),
    'within a second of 0:30');

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 80));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeJustAudio platform;
  late AudioService audio;
  late int status;
  late bool connected;
  late StreamController<bool> network;
  late List<(String, bool)> fresh;
  late List<(String, RecoveryStop)> stops;
  var freshUrl = 0;

  setUp(() async {
    mockAudioChannels();
    platform = FakeJustAudio();
    JustAudioPlatform.instance = platform;
    status = 403;
    connected = true;
    network = StreamController<bool>.broadcast();
    fresh = [];
    stops = [];
    audio = AudioService(
      probeUrl: (url, headers) async => status,
      isConnected: () => connected,
      connectivity: network.stream,
    )
      ..freshSource = (id, {required bool fileFailed}) async {
        fresh.add((id, fileFailed));
        return _source(id, 'https://fresh/$id/${freshUrl++}');
      }
      ..onRecoveryStopped = (id, why) => stops.add((id, why));
  });

  tearDown(() async {
    audio.dispose();
    await network.close();
  });

  /// A, B, C loaded, playing B at 30 s.
  Future<void> playingB() async {
    await audio.playSources([_source('a'), _source('b'), _source('c')],
        initialIndex: 1);
    await _settle();
    platform.deck.playTo(const Duration(seconds: 30));
    await _settle();
    platform.loads.clear();
  }

  test('an expired link is replaced and the song resumes where it was',
      () async {
    await playingB();

    platform.deck.fail();
    await _settle();

    expect(fresh, [('b', false)]);
    final load = platform.loads.single;
    expect(load.uris, ['https://x/a', startsWith('https://fresh/b/'),
      'https://x/c'], reason: 'only the failed item changes');
    expect(load.index, 1);
    expect(load.at, _at30);
    expect(audio.currentWindowId, 'b', reason: 'the player skipped on its own');
    expect(platform.deck.playing, isTrue);
  });

  test('with the network gone it waits on that song, then plays it', () async {
    await playingB();
    connected = false;

    platform.deck.fail();
    await _settle();
    expect(platform.loads, isEmpty);
    expect(audio.currentWindowId, 'b');
    expect(audio.hasLoadedSource, isTrue, reason: 'it must not replay from 0');

    connected = true;
    status = 206;
    network.add(true);
    await _settle();

    expect(platform.loads.single.at, _at30);
    expect(platform.deck.playing, isTrue);
  });

  test('the media session stays buffering, not idle, while it waits', () async {
    final handler = MineAudioHandler();
    MineAudioHandler.shared = handler;
    addTearDown(() => MineAudioHandler.shared = null);
    await playingB();
    connected = false;

    platform.deck.fail();
    await _settle();

    expect(handler.playbackState.value.processingState,
        AudioProcessingState.buffering);
    expect(handler.playbackState.value.updatePosition, _at30);
  });

  test('paused while it waits, it stays quiet until play is pressed', () async {
    await playingB();
    connected = false;
    platform.deck.fail();
    await _settle();

    await audio.pause();
    connected = true;
    status = 206;
    network.add(true);
    await _settle();
    expect(platform.loads, isEmpty);

    await audio.resume();
    await _settle();
    expect(platform.loads.single.index, 1);
    expect(platform.loads.single.at, _at30);
    expect(platform.deck.playing, isTrue);
  });

  for (final (name, move) in <(String, Future<void> Function(AudioService))>[
    ('a skip', (a) => a.seekToNextInWindow()),
    ('a stop', (a) => a.stop()),
    ('a new window', (a) => a.playSources([_source('z')])),
  ]) {
    test('$name ends the recovery of the song that failed', () async {
      await playingB();
      connected = false;
      platform.deck.fail();
      await _settle();

      await move(audio);
      await _settle();
      platform.loads.clear();
      connected = true;
      network.add(true);
      await _settle();

      expect(fresh, isEmpty);
      expect(platform.loads, isEmpty);
    });
  }

  test('a skip from a failed song plays the next one', () async {
    await playingB();
    connected = false;
    platform.deck.fail();
    await _settle();

    await audio.seekToNextInWindow();
    await _settle();

    expect(audio.currentWindowId, 'c');
    expect(platform.deck.index, 2);
    expect(platform.deck.playing, isTrue);
  });

  test('after three failures the next press of play or skip still works',
      () async {
    await playingB();
    status = 206;
    // Each song decodes badly twice: one fresh copy, then given up.
    for (final song in ['b', 'c', 'a']) {
      if (song != 'b') {
        await (song == 'c'
            ? audio.seekToNextInWindow()
            : audio.playSources([_source('a'), _source('b')]));
        await _settle();
      }
      platform.deck.fail(code: 1);
      await _settle();
      platform.deck.fail(code: 1);
      await _settle();
    }
    expect(stops.last, ('a', RecoveryStop.repeatedFailures));
    expect(platform.decks.where((d) => !d.disposed && d.playing), isEmpty);

    await audio.seekToNextInWindow();
    await _settle();
    expect(audio.currentWindowId, 'b');
    await audio.resume();
    await _settle();
    expect(platform.deck.index, 1);
    expect(platform.deck.playing, isTrue);
  });

  test('a resolve that answers after a skip installs nothing', () async {
    final answer = Completer<IndexedAudioSource?>();
    audio.freshSource = (id, {required bool fileFailed}) => answer.future;
    await playingB();
    platform.deck.fail();
    await _settle();

    await audio.seekToNextInWindow();
    await _settle();
    platform.loads.clear();
    answer.complete(_source('b', 'https://fresh/late'));
    await _settle();

    expect(platform.loads.where((l) => l.uris.contains('https://fresh/late')),
        isEmpty);
    expect(audio.currentWindowId, 'c');
  });

  test('a window that fails to load is left to whoever is loading it',
      () async {
    platform.broken.add('https://x/a');

    await expectLater(audio.playSources([_source('a'), _source('b')]),
        throwsA(isA<PlayerException>()));
    await _settle();

    expect(fresh, isEmpty);
    expect(stops, isEmpty);
  });

  test('a song that cannot be decoded is given one fresh copy, then given up',
      () async {
    await playingB();
    status = 206;

    platform.deck.fail(code: 1, message: 'MediaCodecAudioRenderer error');
    await _settle();
    expect(platform.loads, hasLength(1));

    platform.deck.fail(code: 1, message: 'MediaCodecAudioRenderer error');
    await _settle();
    expect(platform.loads, hasLength(1));
    expect(stops, [('b', RecoveryStop.unplayable)]);
  });

  test('a standby deck that fails tells the mix, and nothing else', () async {
    var incoming = 0;
    audio.onIncomingDeckError = () => incoming++;
    await playingB();
    platform.broken.add('https://x/d');

    await expectLater(
        audio.prepareStandby(_source('d')), throwsA(isA<PlayerException>()));
    await _settle();

    expect(incoming, 1);
    expect(fresh, isEmpty);
    expect(audio.currentWindowId, 'b');
    expect(platform.decks.first.playing, isTrue);
  });
}
