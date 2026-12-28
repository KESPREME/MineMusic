// What the listener does while the provider is in the middle of moving the
// player somewhere else: to a downloaded file, or to a stop.

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_lyrics_world.dart';
import 'support/fake_playback.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late FakeAudio audio;
  late FakeResolver resolver;
  late MusicProvider provider;

  final a = song('A'), b = song('B'), c = song('C'), e = song('E');

  setUp(() {
    dir = Directory.systemTemp.createTempSync('switch_races');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => dir.path);
  });

  tearDown(() async {
    try {
      provider.dispose();
    } catch (_) {}
    await settle();
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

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
    await settle(400); // init subscribes to the player
  }

  /// Marks [track] downloaded, with a real file behind it.
  String download(Track track) {
    final file = File('${dir.path}/${track.id}.mp3')
      ..writeAsBytesSync(List<int>.filled(60 * 1024, 0));
    provider.downloads.metadata[track.id] = {
      'track': track,
      'filePath': file.path,
    };
    return file.path;
  }

  Future<void> playingA() async {
    resolver
      ..finish(a.id)
      ..finish(c.id);
    await provider.playTrackList([a, c], playlistId: 'first');
    await settle();
    expect(audio.audible, a.id);
  }

  test('the offline copy of the song before does not replace the one tapped',
      () async {
    await start();
    await playingA();
    download(a);
    download(b);

    final gate = audio.stopGate = Completer<void>();
    provider.goOffline(); // moves A over to its file
    await settle(200); // the player is being stopped for it
    await provider.playOfflineTrack(b);
    await settle(200);
    gate.complete();
    await settle(300);

    expect(provider.currentTrack?.id, b.id);
    expect(audio.audible, b.id);
  });

  test('a song tapped as the connection drops is not told it is not downloaded',
      () async {
    await start();
    await playingA();
    download(b); // A is not

    provider.goOffline();
    await provider.playOfflineTrack(b);
    await settle(300);

    expect(audio.audible, b.id);
    expect(provider.errorMessage, isNot(contains('not downloaded')));
  });

  test('moving to the offline copy keeps the song\'s name on the player',
      () async {
    await start();
    await playingA();
    download(a);

    provider.goOffline();
    await settle(300);

    expect(audio.window, [a.id], reason: 'not a bare file path');
    expect(audio.audible, a.id);
  });

  test('a song tapped while the player is closing keeps playing and its list',
      () async {
    await start();
    await playingA();
    final gate = audio.stopGate = Completer<void>();

    final closing = provider.stopAndClearTrack();
    resolver
      ..finish(b.id)
      ..finish(e.id);
    await provider.playTrackList([b, e], playlistId: 'second');
    await settle();
    gate.complete();
    await closing;
    await settle();

    expect(provider.currentTrack?.id, b.id);
    expect(audio.audible, b.id);
    await provider.skipToNext();
    await settle();
    expect(audio.audible, e.id);
  });
}
