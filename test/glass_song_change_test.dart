// What the Glass player says of a song it does not know everything about yet:
// no time left without a length, and no "No lyrics found" for words nobody has
// looked for.

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/lyrics_entry.dart';
import 'package:music_streaming_app/now_playing_screen.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';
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

Future<void> _pump(WidgetTester tester, StageProvider stage) async {
  tester.view.physicalSize = const Size(400, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ChangeNotifierProvider<MusicProvider>.value(
    value: stage,
    child: MaterialApp(
      theme: GlassTheme.build(AccentColors.peach)
          .copyWith(splashFactory: NoSplash.splashFactory),
      home: NowPlayingScreen(track: stage.track),
    ),
  ));
  await tester.pump(const Duration(milliseconds: 600));
}

/// Takes the screen down, so that its timers go with it.
Future<void> _leave(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 10));
}

void main() {
  setUpAll(mockStagePlugins);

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
    await _leave(tester);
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
    await _leave(tester);
  });
}
