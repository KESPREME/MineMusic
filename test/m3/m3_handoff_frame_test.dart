// The frame a mix hands over on: clock, length, names, cover and colours are
// the new song's together, and the cover is never an empty tile.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/player/m3_album_scope.dart';
import 'package:music_streaming_app/m3/player/m3_mini_bar.dart';
import 'package:music_streaming_app/m3/player/m3_player_cover.dart';
import 'package:music_streaming_app/m3/player/m3_player_screen.dart';
import 'package:music_streaming_app/m3/theme/m3_theme.dart';
import 'package:music_streaming_app/models/next_song.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/services/audio_output_service.dart';
import 'package:music_streaming_app/utils/app_image_cache.dart';
import 'package:palette_generator/palette_generator.dart';
import 'package:provider/provider.dart';

import '../handoff_stage.dart';
import 'host.dart';

/// One red pixel.
final _png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFBQIAX8jx0gAAAABJRU5ErkJggg==');

PaletteGenerator _colours(int argb) =>
    PaletteGenerator.fromColors([PaletteColor(Color(argb), 100)]);

class _Stage extends StageProvider {
  _Stage(Track outgoing, Track incoming)
      : super(outgoing: outgoing, incoming: incoming) {
    debugRegisterWindowed(outgoing);
    debugRegisterWindowed(incoming);
  }

  final Map<String, PaletteGenerator> palettes = {
    'a': _colours(0xffb00020),
    'b': _colours(0xff0050b0),
  };
  final ValueNotifier<NextSong?> ahead = ValueNotifier(null);

  @override
  PaletteGenerator? get paletteGenerator => palettes[track.id];
  @override
  ValueListenable<NextSong?> get nextSong => ahead;

  /// The provider has read the incoming song ahead.
  void readAhead() => ahead.value = NextSong(incoming, palettes['b']);
}

void main() {
  late Directory folder;
  late _Stage stage;
  var run = 0;

  setUpAll(() {
    mockStagePlugins();
    folder = Directory.systemTemp.createTempSync('handoff_frame');
  });
  tearDownAll(() => folder.deleteSync(recursive: true));

  setUp(() {
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
    // New files each time, so that nothing is left decoded from the last.
    String art(String name) {
      final file = File('${folder.path}/${name}_$run.png')
        ..writeAsBytesSync(_png);
      return file.path.replaceAll('\\', '/');
    }

    run++;
    stage = _Stage(stageTrack('a', 'One', 'Someone', art: art('a')),
        stageTrack('b', 'Two', 'Someone else', art: art('b')));
  });
  tearDown(() => stage.close());

  /// Lets files be read and decoded.
  Future<void> decode(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  Future<void> open(WidgetTester tester) async {
    await pumpHost(
      tester,
      ChangeNotifierProvider<MusicProvider>.value(
        value: stage,
        child: ChangeNotifierProvider(
          create: (_) => AudioOutputService(),
          child: Navigator(
            onGenerateRoute: (_) => PageRouteBuilder<void>(
              pageBuilder: (_, __, ___) =>
                  M3AlbumScope(child: M3PlayerScreen(track: stage.track)),
            ),
          ),
        ),
      ),
    );
    await decode(tester);
  }

  /// The pictures of the cover, bottom first: whose, and whether it is drawn.
  List<(String, bool)> pictures(WidgetTester tester) => [
        for (final element in find
            .descendant(
                of: find.byType(M3PlayerCover), matching: find.byType(RawImage))
            .evaluate())
          (
            (element.findAncestorWidgetOfExactType<Image>()!.image
                    as ResizeImage)
                .imageProvider
                .toString()
                .split('/')
                .last
                .split('_')
                .first,
            (element.widget as RawImage).image != null,
          ),
      ];

  /// The bottom picture is drawn: no empty tile.
  void expectNoHole(WidgetTester tester, [String? reason]) {
    final shown = pictures(tester);
    expect(shown, isNotEmpty, reason: reason);
    expect(shown.first.$2, isTrue, reason: '$reason $shown');
  }

  ColorScheme target(WidgetTester tester) =>
      tester.widget<M3AlbumTheme>(find.byType(M3AlbumTheme)).scheme;

  void expectNewSong(WidgetTester tester, ColorScheme before) {
    expect(find.text('Two'), findsOneWidget);
    expect(find.text('Someone else'), findsOneWidget);
    expect(find.text('0:32'), findsOneWidget);
    expect(find.text('-2:48'), findsOneWidget);
    expect(target(tester).primary, isNot(before.primary));
  }

  testWidgets('with the next song read ahead, one frame changes everything',
      (tester) async {
    await open(tester);
    stage
      ..plan()
      ..readAhead();
    await decode(tester);
    expect(M3AlbumScope.debugKnows(stage.palettes['b']!), isTrue,
        reason: 'the scheme is worked out ahead too');

    final before = target(tester);
    stage.handOff();
    await tester.pump();
    expectNewSong(tester, before);
    // The new cover underneath, the old one over it to fade away.
    expect(pictures(tester), [('b', true), ('a', true)]);
  });

  testWidgets('a cover not yet decoded waits under the old one, never empty',
      (tester) async {
    await open(tester);
    final before = target(tester);
    stage.handOff();
    await tester.pump();
    expectNewSong(tester, before);
    expectNoHole(tester);
    expect(pictures(tester).first.$1, 'a');

    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 16));
      // While the two cross, one of them is drawn.
      expect(pictures(tester).where((p) => p.$2), isNotEmpty, reason: '$i');
    }
    await tester.pump(const Duration(seconds: 2));
    expect(pictures(tester).map((p) => p.$1), contains('b'));
    expect(pictures(tester).map((p) => p.$2), everyElement(isTrue));
  });

  for (final ready in [true, false]) {
    testWidgets(
        'a change with no mix has no empty tile either, '
        '${ready ? 'read ahead' : 'not yet decoded'}', (tester) async {
      await open(tester);
      if (ready) {
        stage.readAhead();
        await decode(tester);
      }
      stage.skip(stage.incoming);
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)));
        await tester.pump(const Duration(milliseconds: 16));
        expect(pictures(tester).where((p) => p.$2), isNotEmpty, reason: '$i');
      }
    });
  }

  testWidgets('the mini player reads its picture of the next song ahead',
      (tester) async {
    await pumpHost(
      tester,
      ChangeNotifierProvider<MusicProvider>.value(
        value: stage,
        child: const Scaffold(
            body: Align(
                alignment: Alignment.bottomCenter, child: M3MiniBar())),
      ),
    );
    await decode(tester);
    final wanted = ResizeImage(FileImage(File(stage.incoming.albumArtUrl)),
        width: AppImageCache.thumbnailMemCache);
    Future<bool> read() async => (await tester.runAsync(() => wanted
            .obtainCacheStatus(configuration: ImageConfiguration.empty)))!
        .keepAlive;
    expect(await read(), isFalse);
    stage.readAhead();
    await decode(tester);
    expect(await read(), isTrue);
  });
}
