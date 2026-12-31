// What the Glass player says of a song it does not know everything about yet:
// no time left without a length, and no "No lyrics found" for words nobody has
// looked for.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/lyrics_entry.dart';
import 'package:music_streaming_app/models/next_song.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/now_playing_screen.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';
import 'package:music_streaming_app/widgets/art_hold.dart';
import 'package:music_streaming_app/widgets/mini_player.dart';
import 'package:provider/provider.dart';

import 'handoff_stage.dart';

class _Restored extends StageProvider {
  _Restored()
      : super(
          outgoing: stageTrack('a', 'One', 'Someone'),
          incoming: stageTrack('b', 'Two', 'Someone else'),
        ) {
    playing = false;
    at = Duration.zero;
  }

  /// Null until a lookup has answered.
  List<LyricsEntry>? found;

  @override
  List<LyricsEntry>? get currentLyrics => found;
  @override
  String? get lyricsTrackId => found == null ? null : track.id;

  void change() => notifyListeners();
}

Future<void> _pump(WidgetTester tester, StageProvider stage,
    [Widget? home]) async {
  tester.view.physicalSize = const Size(400, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ChangeNotifierProvider<MusicProvider>.value(
    value: stage,
    child: MaterialApp(
      theme: GlassTheme.build(AccentColors.peach)
          .copyWith(splashFactory: NoSplash.splashFactory),
      home: home ?? NowPlayingScreen(track: stage.track),
    ),
  ));
  await tester.pump(const Duration(milliseconds: 600));
}

class _Ahead extends StageProvider {
  _Ahead({required super.outgoing, required super.incoming});

  final ValueNotifier<NextSong?> next = ValueNotifier<NextSong?>(null);

  @override
  ValueListenable<NextSong?> get nextSong => next;
}

/// Takes the screen and the provider down, so that their timers go with them.
Future<void> _leave(WidgetTester tester, StageProvider stage) async {
  await tester.pumpWidget(const SizedBox());
  stage.dispose();
  await tester.pump(const Duration(seconds: 10));
}

void main() {
  setUpAll(mockStagePlugins);

  const pill = Scaffold(
      body: Align(alignment: Alignment.bottomCenter, child: MiniPlayer()));
  for (final (name, home) in [
    ('the player', null as Widget?),
    ('the mini player', pill),
  ]) {
    testWidgets('$name: a mix hands over to a cover not yet decoded, never empty',
        (tester) async {
      final folder = Directory.systemTemp.createTempSync('glass_handoff');
      addTearDown(() => folder.deleteSync(recursive: true));
      String art(String file) => (File('${folder.path}/$file.png')
            ..writeAsBytesSync(base64Decode(
                'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFBQIAX8jx0gAAAABJRU5ErkJggg==')))
          .path
          .replaceAll('\\', '/');
      final stage = StageProvider(
        outgoing: stageTrack('a', 'One', 'Someone', art: art('one')),
        incoming: stageTrack('b', 'Two', 'Someone else', art: art('two')),
      );
      addTearDown(stage.close);
      await _pump(tester, stage, home);

      Future<void> decode() async {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)));
        await tester.pump(const Duration(milliseconds: 16));
      }

      for (var i = 0; i < 20; i++) {
        await decode();
      }
      // Which covers are asked of the picture widgets. A link not yet read is
      // an empty tile with a note in it, so the new one must wait its turn.
      Set<String> asked() => {
            for (final image in tester.widgetList<Image>(find.descendant(
                of: find.byWidgetPredicate((w) => w is ArtHold<Track>),
                matching: find.byType(Image))))
              ((image.image as ResizeImage).imageProvider as FileImage)
                      .file
                      .path
                      .endsWith('two.png')
                  ? 'two'
                  : 'one',
          };
      expect(asked(), {'one'});

      stage.handOff();
      await tester.pump();
      expect(asked(), {'one'}, reason: 'the frame of the handoff');
      for (var i = 0; i < 20; i++) {
        await decode();
      }
      await tester.pump(const Duration(seconds: 1));
      // The mini player keeps the old one underneath what dissolves in.
      expect(asked(), contains('two'));
      await _leave(tester, stage);
    });
  }

  for (final (name, home) in [
    ('the player', null as Widget?),
    ('the mini player', pill),
  ]) {
    testWidgets('$name: the next cover is decoded before its song starts',
        (tester) async {
      final folder = Directory.systemTemp.createTempSync('glass_ahead');
      addTearDown(() => folder.deleteSync(recursive: true));
      final file = File('${folder.path}/two.png')
        ..writeAsBytesSync(base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFBQIAX8jx0gAAAABJRU5ErkJggg=='));
      final stage = _Ahead(
        outgoing: stageTrack('a', 'One', 'Someone'),
        incoming: stageTrack('b', 'Two', 'Someone else',
            art: file.path.replaceAll('\\', '/')),
      );
      addTearDown(stage.close);
      await _pump(tester, stage, home);
      stage.next.value = NextSong(stage.incoming);
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)));
        await tester.pump(const Duration(milliseconds: 16));
      }

      stage.handOff();
      await tester.pump();
      final shown = tester.widgetList<Image>(find.descendant(
          of: find.byWidgetPredicate((w) => w is ArtHold<Track>),
          matching: find.byType(Image)));
      expect(
          shown.map((i) => i.image).whereType<ResizeImage>().map(
              (i) => (i.imageProvider as FileImage).file.path),
          contains(endsWith('two.png')),
          reason: 'the frame of the handoff');
      await _leave(tester, stage);
    });
  }

  testWidgets('words nobody looked for are not said to be missing',
      (tester) async {
    final stage = _Restored();
    addTearDown(stage.close);
    await _pump(tester, stage);
    expect(find.text('No lyrics found'), findsNothing);

    // A lookup that came back with nothing is another matter.
    stage
      ..found = const []
      ..change();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('No lyrics found'), findsWidgets);
    await _leave(tester, stage);
  });

  testWidgets('an unknown length shows no end time, and keeps its place',
      (tester) async {
    final stage = _Restored()..total = Duration.zero;
    addTearDown(stage.close);
    await _pump(tester, stage);
    expect(
        find.ancestor(
            of: find.text('-0:00'),
            matching:
                find.byWidgetPredicate((w) => w is Visibility && !w.visible)),
        findsOneWidget);
    await _leave(tester, stage);
  });
}
