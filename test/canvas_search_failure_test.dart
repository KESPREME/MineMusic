// A video search that fails says nothing about whether a song has a canvas.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/services/canvas_resolution_service.dart';
import 'package:music_streaming_app/services/innertube/innertube_service.dart';

/// The network is down: a lenient search answers with nothing, a strict one
/// says why.
class _DownTube extends Fake implements InnerTubeService {
  int searches = 0;

  @override
  Future<List<Track>> searchVideos(String query,
      {int limit = 10, bool strict = false}) async {
    searches++;
    if (strict) throw const SocketException('down');
    return const [];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the song is looked up again once the network has had time', () async {
    final temp = await Directory.systemTemp.createTemp('canvas_search');
    addTearDown(() => temp.delete(recursive: true).catchError((Object _) => temp));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => temp.path);

    final canvas = CanvasResolutionService.instance..debugReset();
    addTearDown(canvas.debugReset);
    final tube = _DownTube();
    var now = DateTime(2027);
    canvas
      ..debugAllowInTests = true
      ..debugInnerTube = tube
      ..debugNow = () => now;
    final track = Track(
        id: 'abcdefghijk',
        trackName: 'Song',
        artistName: 'Artist',
        albumName: '',
        previewUrl: '');

    expect(await canvas.resolveCanvas(track), isNull);
    now = now.add(const Duration(hours: 1));
    expect(await canvas.resolveCanvas(track), isNull);

    expect(tube.searches, 2);
  });
}
