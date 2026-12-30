// A change of song is one change of cover: the old one stays until the new one
// can be drawn, and the colours stay until the new ones are ready.

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/design/tokens/motion.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:music_streaming_app/widgets/art_hold.dart';

import 'support/fake_lyrics_world.dart';
import 'support/fake_playback.dart';

/// A picture that arrives, or fails, when the test says.
class _Picture extends ImageProvider<_Picture> {
  _Picture(this.name);

  final String name;
  final Completer<ImageInfo> arrival = Completer<ImageInfo>();

  @override
  Future<_Picture> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<_Picture>(this);

  @override
  ImageStreamCompleter loadImage(_Picture key, ImageDecoderCallback decode) =>
      OneFrameImageStreamCompleter(arrival.future);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Map<String, List<_Picture>> pictures;
  late ui.Image pixel;

  setUpAll(() async {
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawColor(Colors.red, BlendMode.src);
    pixel = await recorder.endRecording().toImage(1, 1);
  });

  setUp(() => pictures = {});

  List<_Picture> of(String song) => pictures.putIfAbsent(
      song, () => [_Picture('$song-large'), _Picture('$song-plain')]);

  Widget cover(String song, {bool hold = true}) => Directionality(
        textDirection: TextDirection.ltr,
        child: ArtHold<String>(
          value: song,
          identity: song,
          hold: hold,
          providers: of,
          builder: (_, shown, skip) => Text('$shown $skip'),
        ),
      );

  void arrive(_Picture picture) =>
      picture.arrival.complete(ImageInfo(image: pixel.clone()));

  testWidgets('the old cover stays until the new one can be drawn',
      (tester) async {
    await tester.pumpWidget(cover('a'));
    await tester.pumpWidget(cover('b'));
    expect(find.text('a 0'), findsOneWidget);

    arrive(of('b').first);
    await tester.pumpAndSettle();
    expect(find.text('b 0'), findsOneWidget);
  });

  testWidgets('a song left before its cover arrived is never shown',
      (tester) async {
    await tester.pumpWidget(cover('a'));
    await tester.pumpWidget(cover('b'));
    await tester.pumpWidget(cover('c'));
    arrive(of('b').first);
    await tester.pump();
    expect(find.text('a 0'), findsOneWidget);

    arrive(of('c').first);
    await tester.pump();
    await tester.pump();
    expect(find.text('c 0'), findsOneWidget);
  });

  testWidgets('a cover that does not arrive is given up after the wait',
      (tester) async {
    await tester.pumpWidget(cover('a'));
    await tester.pumpWidget(cover('b'));
    await tester.pump(Motion.artPatience);
    expect(find.text('b 0'), findsOneWidget);
  });

  testWidgets('a link that fails is passed over', (tester) async {
    await tester.pumpWidget(cover('a'));
    await tester.pumpWidget(cover('b'));
    of('b').first.arrival.completeError(StateError('404'));
    await tester.pump();
    arrive(of('b').last);
    await tester.pump();
    await tester.pump();
    expect(find.text('b 1'), findsOneWidget);
    tester.takeException();
  });

  testWidgets('where the old cover is shown another way, nothing waits',
      (tester) async {
    await tester.pumpWidget(cover('a'));
    await tester.pumpWidget(cover('b', hold: false));
    expect(find.text('b 0'), findsOneWidget);
  });

  test('the colours are not dropped between one song and the next', () async {
    SharedPreferences.setMockInitialValues({});
    mockPlaybackChannels();
    final resolver = FakeResolver();
    final a = song('A'), b = song('B');
    final provider = MusicProvider(
      audioService: FakeAudio(),
      streamResolution: resolver.service,
      innerTubeService: QuietInnerTube(),
      lyricsService: FakeLyricsWorld().service,
    );
    await settle(400);
    resolver
      ..finish(a.id)
      ..finish(b.id);
    await provider.playTrack(a);
    await settle();

    final belongsTo = <String?>[];
    provider.paletteService
        .addListener(() => belongsTo.add(provider.paletteService.trackId));
    await provider.playTrack(b);
    await settle();

    expect(belongsTo, isNot(contains(null)), reason: 'never no song\'s');
    expect(provider.paletteService.trackId, b.id);
    provider.dispose();
  });
}
