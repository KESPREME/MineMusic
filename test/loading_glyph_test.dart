// The play buttons while a song loads: a thin ring after a moment, a tap that
// means pause, and nothing left ticking afterwards.

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/design/tokens/motion.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/now_playing_screen.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';
import 'package:music_streaming_app/widgets/mini_player.dart';
import 'package:music_streaming_app/widgets/player/loading_glyph.dart';
import 'package:provider/provider.dart';

class _Fake extends MusicProvider {
  bool playing = false, loading = false;
  int resume = 0, pause = 0;

  final Track track = Track(
    id: 'abcdefghijk',
    trackName: 'Glass track',
    artistName: 'Glass artist',
    albumName: 'Glass album',
    previewUrl: '',
  );

  @override
  Track? get currentTrack => track;
  @override
  bool get isPlaying => playing;
  @override
  bool get isLoadingTrack => loading;
  @override
  Duration get duration => const Duration(minutes: 3);
  @override
  Duration get position => Duration.zero;
  @override
  Stream<Duration> get positionStream => const Stream<Duration>.empty();
  @override
  Future<void> resumeTrack() async => resume++;
  @override
  Future<void> pauseTrack() async => pause++;

  void set({bool playing = false, bool loading = false}) {
    this.playing = playing;
    this.loading = loading;
    notifyListeners();
  }
}

final _spinner = find.byType(CircularProgressIndicator);

Future<void> _pump(WidgetTester t, _Fake p, Widget home,
    {bool still = false}) async {
  t.view.physicalSize = const Size(400, 900);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  await t.pumpWidget(ChangeNotifierProvider<MusicProvider>.value(
    value: p,
    child: MaterialApp(
      theme: GlassTheme.build(AccentColors.peach)
          .copyWith(splashFactory: NoSplash.splashFactory),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: still),
        child: child!,
      ),
      home: home,
    ),
  ));
  await t.pump(const Duration(milliseconds: 300));
}

const _mini = Scaffold(
    body: Align(alignment: Alignment.bottomCenter, child: MiniPlayer()));

void main() {
  for (final (name, home) in [
    ('mini player', _mini as Widget),
    ('now playing', null),
  ]) {
    testWidgets('$name: a ring only when loading takes a moment',
        (tester) async {
      final p = _Fake();
      await _pump(tester, p, home ?? NowPlayingScreen(track: p.track));

      p.set(loading: true);
      await tester.pump();
      expect(find.bySemanticsLabel('Loading'), findsOneWidget);
      expect(_spinner, findsNothing, reason: 'a quick start does not flash');
      await tester.pump(Motion.loadingDelay);
      expect(_spinner, findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Loading'));
      await tester.pump();
      expect([p.pause, p.resume], [1, 0], reason: 'a tap means pause');

      p.set(playing: true);
      await tester.pump(const Duration(milliseconds: 300));
      expect(_spinner, findsNothing);
      expect(find.bySemanticsLabel('Pause'), findsOneWidget);
    });
  }

  testWidgets('a load shorter than the wait never shows the ring',
      (tester) async {
    final p = _Fake();
    await _pump(tester, p, _mini);
    p.set(loading: true);
    await tester.pump(Motion.loadingDelay ~/ 2);
    p.set(playing: true);
    await tester.pump(Motion.loadingDelay);
    expect(_spinner, findsNothing);
  });

  testWidgets('with animations off the ring stands still', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: true),
        child: LoadingGlyph(
          loading: true,
          size: 40,
          color: Colors.white,
          child: Icon(Icons.pause_rounded),
        ),
      ),
    ));
    await tester.pump(Motion.loadingDelay);
    await tester.pumpAndSettle(); // would time out on a turning ring
    expect(_spinner, findsOneWidget);
  });
}
