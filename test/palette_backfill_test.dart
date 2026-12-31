// A cover read from the network is offered to be saved when its song plays,
// also when its colours were read ahead of time.

import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/services/palette/palette_service.dart';

import 'support/fake_playback.dart';

class _Red extends ImageProvider<_Red> {
  @override
  Future<_Red> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<_Red>(this);

  @override
  ImageStreamCompleter loadImage(_Red key, ImageDecoderCallback decode) =>
      OneFrameImageStreamCompleter(() async {
        final recorder = ui.PictureRecorder();
        ui.Canvas(recorder)
            .drawColor(const Color(0xFFCC0000), ui.BlendMode.src);
        return ImageInfo(image: await recorder.endRecording().toImage(8, 8));
      }());
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<List<String>> saved({required bool local, required bool ahead}) async {
    final offered = <String>[];
    final service = PaletteService(
      artSourceResolver: (_) async =>
          PaletteArtSource(provider: _Red(), isLocalFile: local),
      feedAlbumAccent: (_) {},
      isInBackground: () => false,
      backfillArtwork: (track) async => offered.add(track.id),
    )..isCurrentTrackImpl = (_) => true;
    final Track track = song('A').copyWith(albumArtUrl: 'https://art/a.jpg');
    if (ahead) {
      expect(await service.prepare(track), isNotNull);
      expect(offered, isEmpty, reason: 'its turn has not come');
    }
    await service.updateForTrack(track);
    await service.updateForTrack(track);
    expect(service.trackId, track.id);
    service.dispose();
    return offered;
  }

  test('a cover from the network is offered once', () async {
    expect(await saved(local: false, ahead: false), hasLength(1));
  });
  test('one read ahead too', () async {
    expect(await saved(local: false, ahead: true), hasLength(1));
  });
  test('one on the phone is not', () async {
    expect(await saved(local: true, ahead: true), isEmpty);
  });
}
