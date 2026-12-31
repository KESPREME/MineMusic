// Bytes arriving are the download manager's news, not the whole app's: every
// screen listens to MusicProvider.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/services/stream_resolution_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/audio_upstream.dart';
import 'support/fake_lyrics_world.dart';
import 'support/fake_playback.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a download notifies the provider only as it starts and ends', () async {
    final dir = Directory.systemTemp.createTempSync('dl_notify');
    final previous = HttpOverrides.current;
    HttpOverrides.global = null; // a real request to a local server
    // 256 KB, 16 KB every 100 ms.
    final upstream = AudioUpstream(Uint8List(256 * 1024))
      ..supportRange = false
      ..sliceDelay = const Duration(milliseconds: 100);
    await upstream.start();
    SharedPreferences.setMockInitialValues({});
    mockPlaybackChannels();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => dir.path);
    final provider = MusicProvider(
      audioService: FakeAudio(),
      streamResolution: StreamResolutionService(
        legs: [
          (r) async => LegResult(url: '${upstream.url}', source: 'fake'),
        ],
        validate: (_, __) async => true,
      ),
      innerTubeService: QuietInnerTube(),
      lyricsService: FakeLyricsWorld().service,
    );
    addTearDown(() async {
      provider.dispose();
      await upstream.stop();
      HttpOverrides.global = previous;
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });
    await settle(400);

    var notifications = 0;
    provider.addListener(() => notifications++);
    final seen = <double>[];
    provider.downloadProgressChanges.addListener(
        () => seen.addAll(provider.downloadProgress.values));

    await provider.downloadTrack(song('A'));
    await settle(200);

    expect(provider.downloads.metadata.keys, [videoId('A')]);
    expect(seen.where((v) => v > 0 && v < 1).length, greaterThan(3),
        reason: 'the progress is still reported as it goes');
    expect(notifications, lessThanOrEqualTo(4));
  });
}
