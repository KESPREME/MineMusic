// The streaming cache is trimmed while songs from it are queued in the player.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:music_streaming_app/services/audio_service.dart';

import 'support/fake_just_audio.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a cached song waiting in the player is not deleted to make room',
      () async {
    final dir = Directory.systemTemp.createTempSync('audio_prune');
    mockAudioChannels();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => dir.path);
    JustAudioPlatform.instance = FakeJustAudio();
    final audio = AudioService()..audioCacheBudgetBytes = 300 * 1000;
    addTearDown(() {
      audio.dispose();
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });

    File cached(String id, int daysOld) => File('${dir.path}/audio_cache/audio_$id.m4a')
      ..createSync(recursive: true)
      ..writeAsBytesSync(List<int>.filled(200 * 1000, 0))
      ..setLastModifiedSync(DateTime.now().subtract(Duration(days: daysOld)));
    final queued = cached('queued', 30);
    final stale = cached('stale', 10);

    final source = await audio.buildSource(url: 'https://x/q', id: 'queued');
    await audio.playSources([source!]);
    // Not cached yet: writing it is what trims the cache.
    await audio.buildSource(url: 'https://x/n', id: 'fresh');
    await Future<void>.delayed(const Duration(milliseconds: 500));

    expect(queued.existsSync(), isTrue);
    expect(stale.existsSync(), isFalse, reason: 'room is still made');
  });
}
