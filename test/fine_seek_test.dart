// Fine seeking: the further the finger goes from the seek bar while dragging,
// the slower it scrubs. Both themes' bars, and the players that name the speed.

import 'dart:async';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/components/m3_wavy_seek_bar.dart';
import 'package:music_streaming_app/m3/player/m3_album_scope.dart';
import 'package:music_streaming_app/m3/player/m3_player_screen.dart';
import 'package:music_streaming_app/m3/tokens/m3_haptics.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/now_playing_screen.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/services/audio_output_service.dart';
import 'package:music_streaming_app/widgets/thin_slider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'm3/host.dart';

const _length = Duration(minutes: 4);

class _Player extends MusicProvider {
  final _positions = StreamController<Duration>.broadcast();
  final seeks = <Duration>[];

  @override
  Track? get currentTrack => Track(
        id: 'track1234567',
        trackName: 'Borderline',
        artistName: 'Tame Impala',
        albumName: 'Currents',
        previewUrl: '',
      );
  @override
  bool get isPlaying => false;
  @override
  bool get isLoadingTrack => false;
  @override
  bool get isPlayerExpanded => true;
  @override
  bool get isMiniPlayerVisible => false;
  @override
  Duration get duration => _length;
  @override
  Duration get position => const Duration(minutes: 1);
  @override
  Stream<Duration> get positionStream => _positions.stream;
  @override
  Stream<Duration> get seekEvents => const Stream.empty();
  @override
  Future<void> seekTo(Duration position) async => seeks.add(position);

  @override
  void dispose() {
    _positions.close();
    super.dispose();
  }
}

/// The bar alone: 344 wide, so its run is 340 between the 2 dp ends.
class _Bar {
  final position = ValueNotifier<Duration>(const Duration(minutes: 1));
  final ends = <Duration>[];
  int closes = 0;

  Widget app({TextDirection direction = TextDirection.ltr}) => MaterialApp(
        home: Directionality(
          textDirection: direction,
          child: Scaffold(
            // As the player: a swipe down anywhere brings it down.
            body: GestureDetector(
              onVerticalDragStart: (_) => closes++,
              child: Center(
                child: SizedBox(
                  width: 344,
                  child: M3WavySeekBar(
                    position: position,
                    duration: _length,
                    playing: false,
                    onSeekEnd: ends.add,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}

Duration _atRun(double x) => _length * (x / 340);

/// A finger on the bar [dx] from its left, already dragging: it has gone 20 to
/// the side to say so.
Future<TestGesture> _drag(WidgetTester tester, Finder bar, double dx,
    {double slop = 20}) async {
  final rect = tester.getRect(bar);
  final gesture =
      await tester.startGesture(Offset(rect.left + dx, rect.center.dy));
  await gesture.moveBy(Offset(slop, 0));
  await tester.pump();
  return gesture;
}

Future<void> _move(
    WidgetTester tester, TestGesture gesture, double dx, double dy) async {
  await gesture.moveBy(Offset(dx, dy));
  await tester.pump();
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 10));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final felt = <M3Haptic>[];
  var time = Duration.zero;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    felt.clear();
    M3Haptics.debugReset();
    M3Haptics.clock = () => time += const Duration(seconds: 1);
    M3Haptics.perform = felt.add;
  });
  tearDown(M3Haptics.debugReset);

  group('Material You bar', () {
    for (final (away, rate) in [(70.0, .5), (130.0, .25), (210.0, .125)]) {
      for (final way in [-1.0, 1.0]) {
        testWidgets(
            '${away.round()} dp ${way < 0 ? 'above' : 'below'} the bar the seek '
            'runs at $rate', (tester) async {
          final bar = _Bar();
          await tester.pumpWidget(bar.app());
          final finder = find.byType(M3WavySeekBar);
          final gesture = await _drag(tester, finder, 100);
          await _move(tester, gesture, 0, away * way);
          await _move(tester, gesture, 80, 0);
          await gesture.up();
          await tester.pump();
          expect(bar.ends.single.inMilliseconds,
              closeTo(_atRun(118 + 80 * rate).inMilliseconds, 2));
          expect(bar.closes, 0, reason: 'the seek drag has the finger');
          await _close(tester);
        });
      }
    }

    testWidgets('a new zone goes on from where the thumb is', (tester) async {
      final bar = _Bar();
      await tester.pumpWidget(bar.app());
      final finder = find.byType(M3WavySeekBar);
      final state = tester.state<M3WavySeekBarState>(finder);
      final gesture = await _drag(tester, finder, 100);
      await _move(tester, gesture, 0, 130);
      await _move(tester, gesture, 80, 0);
      final at = state.debugFraction;
      expect(at, closeTo(138 / 340, 1e-6));
      felt.clear();
      await _move(tester, gesture, 0, -130);
      expect(state.debugFraction, at, reason: 'no jump to the finger');
      expect(felt, [M3Haptic.step], reason: 'one touch for the new zone');
      await _move(tester, gesture, 40, 0);
      await gesture.up();
      await tester.pump();
      expect(bar.ends.single.inMilliseconds,
          closeTo(_atRun(178).inMilliseconds, 2));
      await _close(tester);
    });

    testWidgets('past an end in a slow zone, the way back starts at the end',
        (tester) async {
      final bar = _Bar();
      await tester.pumpWidget(bar.app());
      final finder = find.byType(M3WavySeekBar);
      final gesture = await _drag(tester, finder, 100);
      await _move(tester, gesture, 400, 0);
      await _move(tester, gesture, 0, 70);
      await _move(tester, gesture, -40, 0);
      await gesture.up();
      await tester.pump();
      expect(bar.ends.single.inMilliseconds,
          closeTo(_atRun(320).inMilliseconds, 2));
      await _close(tester);
    });

    testWidgets('right to left, the same zones the other way', (tester) async {
      final bar = _Bar();
      await tester.pumpWidget(bar.app(direction: TextDirection.rtl));
      final finder = find.byType(M3WavySeekBar);
      final gesture = await _drag(tester, finder, 244, slop: -20);
      await _move(tester, gesture, 0, 70);
      await _move(tester, gesture, -80, 0);
      await gesture.up();
      await tester.pump();
      expect(bar.ends.single.inMilliseconds,
          closeTo(_atRun(118 + 40).inMilliseconds, 2));
      await _close(tester);
    });
  });

  Future<_Player> openM3(WidgetTester tester) async {
    final player = _Player();
    await pumpHost(
      tester,
      ChangeNotifierProvider<MusicProvider>.value(
        value: player,
        child: ChangeNotifierProvider(
          create: (_) => AudioOutputService(),
          child: Navigator(
            onGenerateRoute: (_) => PageRouteBuilder<void>(
              pageBuilder: (_, __, ___) => M3AlbumScope(
                  child: M3PlayerScreen(track: player.currentTrack!)),
            ),
          ),
        ),
      ),
      size: const Size(360, 800),
    );
    await tester.pump(const Duration(seconds: 1));
    return player;
  }

  Future<_Player> openGlass(WidgetTester tester) async {
    tester.view
      ..physicalSize = const Size(400, 900)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final player = _Player();
    await tester.pumpWidget(ChangeNotifierProvider<MusicProvider>.value(
      value: player,
      child: MaterialApp(
          home: NowPlayingScreen(track: player.currentTrack!)),
    ));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    return player;
  }

  final glassBar = find.byWidgetPredicate(
      (w) => w is ThinSlider && w.semanticLabel == 'Scrubber');

  for (final materialYou in [false, true]) {
    final look = materialYou ? 'Material You' : 'Glass';
    testWidgets('$look player names the speed while the finger is away',
        (tester) async {
      final player =
          materialYou ? await openM3(tester) : await openGlass(tester);
      final bar = materialYou ? find.byType(M3WavySeekBar) : glassBar;
      final width = tester.getSize(bar).width - (materialYou ? 4 : 0);
      final gesture = await _drag(tester, bar, 100);
      Future<void> settle() async {
        for (var i = 0; i < 30; i++) {
          await tester.pump(const Duration(milliseconds: 40));
        }
      }

      for (final (away, label) in [
        (70.0, 'Half speed'),
        (130.0, 'Quarter speed'),
        (210.0, 'Fine'),
      ]) {
        final rect = tester.getRect(bar);
        await gesture.moveTo(Offset(rect.left + 120, rect.center.dy + away));
        await settle();
        expect(find.text(label), findsOneWidget);
      }
      // The times are those of the thumb, in both looks.
      final at = _length * ((120 - (materialYou ? 2 : 0)) / width);
      expect(
          find.text('${at.inMinutes}:'
              '${(at.inSeconds % 60).toString().padLeft(2, '0')}'),
          findsWidgets);
      // Back at the bar it is said no longer.
      final rect = tester.getRect(bar);
      await gesture.moveTo(Offset(rect.left + 120, rect.center.dy));
      await settle();
      expect(find.text('Fine'), findsNothing);

      // And what is let go is what the thumb shows, not where the finger is.
      await gesture.moveTo(Offset(rect.left + 120, rect.center.dy - 130));
      await gesture.moveTo(Offset(rect.left + 200, rect.center.dy - 130));
      await settle();
      expect(find.text('Quarter speed'), findsOneWidget);
      await gesture.up();
      await settle();
      expect(find.text('Quarter speed'), findsNothing);
      final from = 120 - (materialYou ? 2 : 0);
      expect(player.seeks.last.inMilliseconds,
          closeTo(_length.inMilliseconds * (from + 20) / width, 2));
      await _close(tester);
    });
  }
}
