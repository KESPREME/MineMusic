// What the listener does while the provider is in the middle of moving the
// player somewhere else: to a downloaded file, to a stop, or to a cast device.

import 'dart:async';
import 'dart:io';

import 'package:cast/cast.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/services/cast_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_lyrics_world.dart';
import 'support/fake_playback.dart';

class _Cast extends Fake implements CastService {
  final List<String> loaded = <String>[];
  final Completer<bool> connected = Completer<bool>();

  @override
  Future<bool> connect(CastDevice device) => connected.future;
  @override
  Future<void> loadMedia({
    required String url,
    required String title,
    required String artist,
    required String imageUrl,
    String mimeType = 'audio/mpeg',
  }) async =>
      loaded.add('$title $url');
  @override
  Future<void> disconnect() async {}
  @override
  Future<void> stop() async {}
}

class _Radio extends QuietInnerTube {
  _Radio(this.songs);
  final List<Track> songs;

  @override
  Future<List<Track>> getRadioTracks(String videoId, {int limit = 15}) async =>
      songs;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late FakeAudio audio;
  late FakeResolver resolver;
  late _Cast cast;
  late MusicProvider provider;

  final a = song('A'), b = song('B'), c = song('C'), e = song('E');
  final device = const CastDevice(
      serviceName: 'tv', name: 'TV', host: '10.0.0.2', port: 8009);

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

  Future<void> start({QuietInnerTube? tube}) async {
    SharedPreferences.setMockInitialValues({});
    mockPlaybackChannels();
    audio = FakeAudio();
    resolver = FakeResolver();
    cast = _Cast();
    provider = MusicProvider(
      audioService: audio,
      streamResolution: resolver.service,
      innerTubeService: tube ?? QuietInnerTube(),
      lyricsService: FakeLyricsWorld().service,
      castService: cast,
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

  test('a song picked while the cast device connects is the one cast',
      () async {
    await start();
    await playingA();

    final connecting = provider.connectToCastDevice(device);
    resolver.ready.remove(a.id); // its cached URL has gone stale
    resolver.service.invalidate(a.id);
    cast.connected.complete(true);
    await settle();
    // Still resolving A for the device; the listener skips on.
    await provider.skipToNext();
    await settle();
    resolver.finish(a.id);
    await connecting;

    expect(cast.loaded, ['Song C http://stream/${c.id}']);
  });

  test('the player closed while the cast device connects casts nothing',
      () async {
    await start();
    await playingA();
    resolver.ready.remove(a.id); // its cached URL has gone stale
    resolver.service.invalidate(a.id);

    final connecting = provider.connectToCastDevice(device);
    cast.connected.complete(true);
    await settle();
    await provider.stopAndClearTrack();
    resolver.finish(a.id);

    await connecting;
    expect(cast.loaded, isEmpty);
  });

  test('a downloaded song played earlier does not turn a streamed list offline',
      () async {
    final f = song('F');
    await start(tube: _Radio([f]));
    download(a);
    await provider.playOfflineTrack(a);
    await settle(200);

    resolver
      ..finish(c.id)
      ..finish(e.id)
      ..fail(f.id); // the station's only song has no stream
    await provider.playTrackList([c, e], playlistId: 'online');
    await settle();
    await provider.skipToNext();
    await settle(200);
    final messages = <String>[];
    provider.addListener(() {
      final m = provider.errorMessage;
      if (m != null) messages.add(m);
    });
    audio.reportCompleted();
    await settle(1500);

    expect(messages.join(), isNot(contains('not local or downloaded')));
  });

  test('a song that cannot be had offline does not stop the one playing',
      () async {
    await start();
    download(a);
    download(c);
    provider.goOffline();
    await provider.playOfflineTrack(a);
    provider.addToQueue(c);
    await settle(200);
    expect(audio.audible, a.id);

    await provider.playTrackList([b, e], playlistId: 'search');
    await settle(200);

    expect(audio.audible, a.id);
    expect(provider.currentTrack?.id, a.id);
    expect(provider.errorMessage, contains("isn't on this phone"));
    await provider.skipToNext();
    await settle(200);
    expect(provider.currentTrack?.id, c.id, reason: 'the queue is still there');
  });
}
