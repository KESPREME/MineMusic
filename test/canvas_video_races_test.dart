// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/services/canvas_resolution_service.dart';
import 'package:music_streaming_app/services/canvas_video_manager.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// The animated artwork is a video decoder owned by one manager. Skipping
/// while it loads must not leave decoders behind or show the last song's clip.

class _Platform extends VideoPlayerPlatform {
  int _next = 0;
  final Set<int> alive = {};
  final Map<int, String> urls = {};
  final List<int> played = [];

  /// Holds `setVolume` of the player serving this URL until completed.
  String? holdUrl;
  final Completer<void> held = Completer<void>();

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final id = _next++;
    alive.add(id);
    urls[id] = options.dataSource.uri!;
    return id;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => Stream.value(VideoEvent(
        eventType: VideoEventType.initialized,
        duration: const Duration(seconds: 5),
        size: const Size(10, 10),
      ));

  @override
  Future<void> dispose(int playerId) async => alive.remove(playerId);

  @override
  Future<void> setVolume(int playerId, double volume) async {
    if (urls[playerId] == holdUrl) await held.future;
  }

  @override
  Future<void> play(int playerId) async => played.add(playerId);

  @override
  Future<void> pause(int playerId) async {}

  @override
  Future<void> setLooping(int playerId, bool looping) async {}

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}

  @override
  Future<Duration> getPosition(int playerId) async => Duration.zero;

  @override
  Future<void> setPreventsDisplaySleepDuringVideoPlayback(
      int playerId, bool prevents) async {}
}

Track _track(String id) => Track(
      id: id,
      trackName: id,
      artistName: 'Artist',
      albumName: 'Album',
      albumArtUrl: '',
      previewUrl: '',
    );

String _url(String id) => 'https://example.com/$id.mp4';

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 100));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final manager = CanvasVideoManager.instance;
  final canvases = CanvasResolutionService.instance;
  late _Platform platform;
  late Map<String, Completer<void>> gates;

  setUp(() {
    platform = _Platform();
    VideoPlayerPlatform.instance = platform;
    gates = {};
    canvases.debugReset();
    canvases.debugAllowInTests = true;
    canvases.debugResolver = (track) async {
      await (gates[track.id] ??= Completer<void>()).future;
      return (url: _url(track.id), transient: false);
    };
    manager.debugAllowInTests = true;
  });

  tearDown(() async {
    await manager.detach();
    manager.debugAllowInTests = false;
    canvases.debugReset();
  });

  void resolve(String id) => (gates[id] ??= Completer<void>()).complete();

  test('skipping away and back while it loads leaves one decoder', () async {
    final attaches = [
      manager.attachTrack(_track('a'), isPlaying: true),
      manager.attachTrack(_track('b'), isPlaying: true),
      manager.attachTrack(_track('a'), isPlaying: true),
    ];
    await _settle();
    resolve('a');
    resolve('b');
    await Future.wait(attaches);
    await _settle();

    expect(platform.alive, hasLength(1));
    expect(manager.currentController?.dataSource, _url('a'));
  });

  test('a clip that finishes loading late is not shown under the next song',
      () async {
    platform.holdUrl = _url('a');
    final first = manager.attachTrack(_track('a'), isPlaying: true);
    resolve('a');
    await _settle(); // a is initialised and being set up
    final second = manager.attachTrack(_track('b'), isPlaying: true);
    resolve('b');
    await second;
    platform.held.complete();
    await first;
    await _settle();

    expect(manager.currentController?.dataSource, _url('b'));
    expect(platform.alive, hasLength(1));
  });

  test('a clip that loads while the app is off screen does not start',
      () async {
    final attach = manager.attachTrack(_track('a'), isPlaying: true);
    manager.didChangeAppLifecycleState(AppLifecycleState.paused);
    addTearDown(() =>
        manager.didChangeAppLifecycleState(AppLifecycleState.resumed));
    resolve('a');
    await attach;
    await _settle();

    expect(platform.played, isEmpty);
  });

  test('a clip whose song was paused while it loaded does not start', () async {
    final attach = manager.attachTrack(_track('a'), isPlaying: true);
    manager.setPlaying(false);
    resolve('a');
    await attach;
    await _settle();

    expect(platform.played, isEmpty);
    expect(manager.currentController, isNotNull);
  });
}
