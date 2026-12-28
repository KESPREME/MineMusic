// The switch a transition makes, as the listener sees it: the bar passes a baton
// instead of jumping back, the times and the words change hands in order, and a
// skip, a seek, a finger on the bar or reduced motion get none of it.

import 'dart:ui' as ui;

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:music_streaming_app/design/tokens/motion.dart';
import 'package:music_streaming_app/models/session_handover.dart';
import 'package:music_streaming_app/now_playing_screen.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/services/transition/mix_plan.dart';
import 'package:music_streaming_app/services/transition/native_handoff.dart';
import 'package:music_streaming_app/services/transition/transition_engine.dart';
import 'package:music_streaming_app/services/transition/transition_planner.dart';
import 'package:music_streaming_app/widgets/mini_player.dart';
import 'package:music_streaming_app/widgets/mix_overlays.dart';
import 'package:music_streaming_app/widgets/seek_zone.dart';
import 'package:music_streaming_app/widgets/thin_slider.dart';
import 'package:music_streaming_app/widgets/track_swap.dart';
import 'package:provider/provider.dart';

import 'handoff_stage.dart';
import 'support/fake_playback.dart';

const Color _accent = Color(0xFFFF4F7B);
const double _width = 300;
const int _frame = 16;

/// A bar as the player builds it, driven by hand.
class _Bar {
  _Bar({this.reduce = false});

  final bool reduce;
  final ValueNotifier<SessionHandover?> handover = ValueNotifier<SessionHandover?>(null);
  final ValueNotifier<UpcomingMix?> upcoming = ValueNotifier<UpcomingMix?>(null);
  final ValueNotifier<TransitionUiState> engine =
      ValueNotifier<TransitionUiState>(TransitionUiState.idle);
  String track = 'a';
  double fraction = 0.92;
  bool dragging = false;
  int total = 200000;
  int _serial = 0;
  SeekZoneFrame frame = SeekZoneFrame.none;
  final GlobalKey shot = GlobalKey();

  Widget build() => MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reduce),
          child: Scaffold(
            backgroundColor: Colors.black,
            body: Center(
              child: RepaintBoundary(
                key: shot,
                child: SizedBox(
                  width: _width,
                  child: SeekZoneHost(
                    upcoming: upcoming,
                    ui: engine,
                    totalMs: total,
                    mixColor: _accent,
                    handover: handover,
                    trackId: track,
                    fraction: fraction,
                    dragging: dragging,
                    builder: (context, zone) {
                      frame = zone;
                      return ThinSlider(
                        value: fraction,
                        zone: zone,
                        idleHeight: 7,
                        onValueChange: (_) {},
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      );

  void plan() => upcoming.value = UpcomingMix(
        currentId: track,
        nextId: 'b',
        durationMs: total,
        kind: PlanKind.beatmatched,
        reason: 'test',
        startAtMs: (total * 0.90).round(),
        endAtMs: (total * 0.97).round(),
      );

  /// The session moves to [to] at [at] of its bar, in the order the provider
  /// does it: the signal while the bar still shows the old song, then the
  /// rebuild.
  Future<void> handOff(WidgetTester t, {String to = 'b', double at = 0.16}) async {
    final from = track;
    upcoming.value = null;
    handover.value = SessionHandover(serial: ++_serial, fromId: from, toId: to);
    track = to;
    fraction = at;
    total = 190000;
    await t.pumpWidget(build());
  }

  SeekBatonGeometry geometry() {
    final b = frame.baton!;
    return SeekZonePaint.batonGeometry(const Rect.fromLTWH(0, 0, _width, 7),
        t: b.t.value, from: b.from, live: fraction);
  }

  Future<List<int>> pixels(WidgetTester t) async {
    final boundary = shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final data = await t.runAsync(() async {
      final image = await boundary.toImage();
      return image.toByteData(format: ui.ImageByteFormat.rawRgba);
    });
    return data!.buffer.asUint8List();
  }
}

Future<_Bar> _bar(WidgetTester t, {bool reduce = false}) async {
  final bar = _Bar(reduce: reduce);
  await t.pumpWidget(bar.build());
  bar.plan();
  await t.pump();
  await t.pump(const Duration(milliseconds: 600));
  return bar;
}

/// The player during a native mix: it reports the outgoing item's length until
/// the splice.
class _StillOnTheOldItem extends FakeAudio {
  @override
  Duration? get currentDuration => const Duration(seconds: 100);
  @override
  String? get currentWindowId => 'a';
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  setUp(mockStagePlugins);

  group('the pass on the bar', () {
    testWidgets('the playhead never travels back: the old end stands, the new fill only grows',
        (t) async {
      final bar = await _bar(t);
      await bar.handOff(t);
      expect(bar.frame.baton, isNotNull);
      expect(bar.frame.baton!.from, 0.92);
      var last = bar.geometry();
      expect(last.inRight, 0, reason: 'the first frame is the picture as it stood');
      expect(last.outLeft, 0);
      expect(last.outRight, closeTo(0.92 * _width, 0.01));
      expect(last.outHeight, 7);
      expect(last.outAlpha, 1);
      var frames = 0;
      while (bar.frame.baton != null) {
        final g = bar.geometry();
        expect(g.outRight, last.outRight, reason: 'the old playhead never moves');
        expect(g.outLeft, greaterThanOrEqualTo(last.outLeft));
        expect(g.inRight, greaterThanOrEqualTo(last.inRight));
        expect(g.outHeight, lessThanOrEqualTo(last.outHeight));
        expect(g.outAlpha, lessThanOrEqualTo(last.outAlpha));
        if (g.inRight > 0 && g.outLeft < g.outRight) {
          expect(g.outLeft, greaterThan(g.inRight), reason: 'two fills, never one over the other');
        }
        last = g;
        await t.pump(const Duration(milliseconds: _frame));
        expect(++frames, lessThan(60));
      }
      expect(frames * _frame, inInclusiveRange(600, 700));
    });

    testWidgets('it lands on the LIVE position, with no step at the end', (t) async {
      final bar = await _bar(t);
      await bar.handOff(t);
      // The song goes on while the pass runs.
      for (var i = 1; i <= 38; i++) {
        bar.fraction = 0.16 + i * 0.0005;
        await t.pumpWidget(bar.build(), duration: const Duration(milliseconds: _frame));
      }
      expect(bar.frame.baton, isNotNull);
      final end = bar.geometry();
      expect(end.inRight, closeTo(bar.fraction * _width, 0.3));
      expect(end.outAlpha, 0);
      final almost = await bar.pixels(t);
      await t.pump(const Duration(milliseconds: 200));
      await t.pump(const Duration(milliseconds: 16));
      expect(bar.frame.baton, isNull);
      final after = await bar.pixels(t);
      var changed = 0;
      for (var i = 0; i < after.length; i++) {
        if ((after[i] - almost[i]).abs() > 24) changed++;
      }
      expect(changed, lessThan(40), reason: 'the last frame of the pass is the ordinary bar');
    });

    testWidgets('the old zone leaves with it, and the next one sweeps in afterwards', (t) async {
      final bar = await _bar(t);
      await bar.handOff(t);
      expect(bar.frame.zone, isNull);
      expect(bar.frame.baton!.zone.zone!.from, closeTo(0.90, 1e-9));
      expect(bar.frame.baton!.zone.reveal.value, 1);
      // The next pair is planned while the pass still runs: it waits.
      await t.pump(const Duration(milliseconds: 100));
      bar.plan();
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(bar.frame.zone, isNull);
      expect(bar.frame.reveal.value, 0);
      await t.pump(Motion.baton);
      await t.pump();
      expect(bar.frame.baton, isNull);
      expect(bar.frame.zone, isNotNull);
      expect(bar.frame.reveal.value, lessThan(0.5), reason: 'it sweeps, it does not pop');
      await t.pump(const Duration(milliseconds: 600));
      expect(bar.frame.reveal.value, 1);
    });

    testWidgets('a finger on the bar at the handoff wins: no pass', (t) async {
      final bar = await _bar(t);
      bar.dragging = true;
      await t.pumpWidget(bar.build());
      await bar.handOff(t);
      expect(bar.frame.baton, isNull);
      // Lifting the finger does not play it late.
      bar.dragging = false;
      await t.pumpWidget(bar.build());
      expect(bar.frame.baton, isNull);
    });

    testWidgets('a finger that comes down during the pass ends it', (t) async {
      final bar = await _bar(t);
      await bar.handOff(t);
      await t.pump(const Duration(milliseconds: 200));
      bar.dragging = true;
      await t.pumpWidget(bar.build());
      expect(bar.frame.baton, isNull);
      expect(t.takeException(), isNull);
    });

    testWidgets('a skip in the middle of it settles at once, from any point', (t) async {
      for (final ms in [0, 100, 300, 500, 620]) {
        final bar = await _bar(t);
        await bar.handOff(t);
        await t.pump(Duration(milliseconds: ms));
        bar.track = 'c';
        bar.fraction = 0.0;
        await t.pumpWidget(bar.build());
        expect(bar.frame.baton, isNull, reason: 'at $ms ms');
        await t.pump(const Duration(seconds: 1));
        expect(t.takeException(), isNull);
        expect(t.hasRunningAnimations, isFalse, reason: 'nothing is left half-way');
        await t.pumpWidget(const SizedBox());
      }
    });

    testWidgets('a change of song with no handover is not a pass', (t) async {
      final bar = await _bar(t);
      bar.track = 'b';
      bar.fraction = 0.0;
      bar.upcoming.value = null;
      await t.pumpWidget(bar.build());
      expect(bar.frame.baton, isNull);
    });

    testWidgets('a second handover during a pass carries on from what was drawn', (t) async {
      final bar = await _bar(t);
      await bar.handOff(t);
      await t.pump(const Duration(milliseconds: 200));
      final drawn = bar.geometry().inRight / _width;
      await bar.handOff(t, to: 'c', at: 0.05);
      expect(bar.frame.baton!.from, closeTo(drawn, 0.01));
      expect(bar.frame.baton!.t.value, 0);
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(Motion.baton);
      await t.pump();
      expect(bar.frame.baton, isNull);
      expect(t.takeException(), isNull);
    });

    testWidgets('one for another song than the bar shows is ignored', (t) async {
      final bar = await _bar(t);
      bar.handover.value = const SessionHandover(serial: 9, fromId: 'x', toId: 'y');
      await t.pump();
      expect(bar.frame.baton, isNull);
    });

    testWidgets('with reduced motion the bar is simply the new one', (t) async {
      final bar = await _bar(t, reduce: true);
      await bar.handOff(t);
      expect(bar.frame.baton, isNull);
      expect(t.hasRunningAnimations, isFalse);
    });

    testWidgets('not played while the app is away', (t) async {
      final bar = await _bar(t);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      addTearDown(() => t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
      await bar.handOff(t);
      expect(bar.frame.baton, isNull);
    });
  });

  group('the provider says when a transition moved the session', () {
    MusicProvider session() {
      final p = MusicProvider();
      p.debugSetCurrentTrack(stageTrack('a', 'A', 'x'));
      p.debugRegisterWindowed(stageTrack('a', 'A', 'x'));
      p.debugRegisterWindowed(stageTrack('b', 'B', 'y'));
      p.debugRegisterWindowed(stageTrack('c', 'C', 'z'));
      p.debugSetDuration(const Duration(seconds: 100));
      p.debugSetPlaying(true);
      return p;
    }

    TransitionUiState engine(TransitionPhase phase) => TransitionUiState(
        phase: phase, outgoingId: 'a', incomingId: 'b', progress: 0.5, isMix: true);

    test('the two-deck swap, while the engine mixes into that song', () async {
      final p = session();
      p.transitions.ui.value = engine(TransitionPhase.fading);
      await p.debugAdvanceTo('b');
      expect(p.sessionHandover.value!.fromId, 'a');
      expect(p.sessionHandover.value!.toId, 'b');
      p.dispose();
    });

    test('the native handoff', () async {
      final p = session();
      p.debugPlayerWindowId = () => 'a';
      p.debugOnPlayerPosition(const Duration(milliseconds: 96750));
      p.transitions.ui.value = engine(TransitionPhase.fading);
      p.transitions.nativeHandoff.value = const NativeHandoff(
        outgoingId: 'a',
        incomingId: 'b',
        takeoverMs: 93750,
        cueMs: 0,
        resumeMs: 9123,
        mixMs: 6000,
        incomingDurationMs: 100000,
        inRate: MixEnvelope.empty,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(p.sessionHandover.value?.toId, 'b');
      expect(p.position.inMilliseconds, closeTo(4562, 1),
          reason: 'the native clock is not overwritten');
      p.dispose();
    });

    test('the new song keeps its own length while the player is still on the old item', () async {
      final audio = _StillOnTheOldItem();
      final p = MusicProvider(audioService: audio);
      p.debugPlayerWindowId = () => 'a';
      p.debugSetCurrentTrack(stageTrack('a', 'A', 'x'));
      p.debugRegisterWindowed(stageTrack('a', 'A', 'x'));
      p.debugRegisterWindowed(stageTrack('b', 'B', 'y'));
      p.debugSetDuration(const Duration(seconds: 100));
      p.debugSetPlaying(true);
      p.transitions.ui.value = engine(TransitionPhase.fading);
      p.transitions.nativeHandoff.value = const NativeHandoff(
        outgoingId: 'a',
        incomingId: 'b',
        takeoverMs: 93750,
        cueMs: 0,
        resumeMs: 9123,
        mixMs: 6000,
        incomingDurationMs: 180000,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(p.currentTrack!.id, 'b');
      expect(p.duration, const Duration(seconds: 180),
          reason: 'under the old length the pass would land on the wrong place and step later');
      p.dispose();
    });

    test('not a skip (the engine has let go), not another song, not a plain advance', () async {
      for (final (state, to) in [
        (engine(TransitionPhase.bailing), 'b'),
        (TransitionUiState.idle, 'b'),
        (engine(TransitionPhase.fading), 'c'),
      ]) {
        final p = session();
        p.transitions.ui.value = state;
        await p.debugAdvanceTo(to);
        expect(p.currentTrack!.id, to);
        expect(p.sessionHandover.value, isNull, reason: '${state.phase} to $to');
        p.dispose();
      }
    });
  });

  group('the player through a handoff', () {
    final times = find.byWidgetPredicate(
        (w) => w is Text && RegExp(r'^-?\d+:\d\d$').hasMatch(w.data ?? ''));
    List<String> shown(WidgetTester t) =>
        t.widgetList<Text>(times).map((w) => w.data!).toList();

    Future<StageProvider> player(WidgetTester t) async {
      await t.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final p = StageProvider(
        outgoing: stageTrack('aaaaaaaaaaa', 'Old Song', 'Old Artist'),
        incoming: stageTrack('bbbbbbbbbbb', 'A Much Longer New Song Title', 'New Artist'),
      );
      p.liked.add(p.incoming.id);
      addTearDown(p.close);
      await t.pumpWidget(ChangeNotifierProvider<MusicProvider>.value(
        value: p,
        child: MaterialApp(home: NowPlayingScreen(track: p.currentTrack!)),
      ));
      p.tick(p.at);
      await t.pump(const Duration(milliseconds: 800));
      p.plan();
      p.mixing(0.3);
      await t.pump();
      await t.pump(const Duration(milliseconds: 800));
      return p;
    }

    Future<void> end(WidgetTester t, StageProvider p) async {
      await t.pumpWidget(const SizedBox());
      p.dispose();
      await t.pump(const Duration(seconds: 30));
    }

    SeekZoneFrame zone(WidgetTester t) =>
        t.widget<ThinSlider>(find.byType(ThinSlider).first).zone!;

    testWidgets('times and words change in order, never two at once; Mixing stays', (t) async {
      final p = await player(t);
      expect(shown(t), ['3:09', '-0:15']);
      final label = find.byKey(const ValueKey<String>('mix-label'));
      expect(label, findsOneWidget);
      final labelState = t.state(find.byType(MixLabel));

      p.handOff();
      // The stream has not reported the new song yet: the old reading must not
      // be shown against the new length.
      var sawOldAfter = false, sawNewBefore = false, arrived = false;
      for (var ms = 0; ms <= 800; ms += _frame) {
        await t.pump(ms == 0 ? Duration.zero : const Duration(milliseconds: _frame));
        final now = shown(t);
        expect(now.length, 2, reason: 'one text in each slot at $ms ms');
        expect(now, anyOf(equals(['3:09', '-0:15']), equals(['0:32', '-2:48'])),
            reason: 'at $ms ms');
        final old = find.text('Old Song').evaluate().length;
        final fresh = find.text('A Much Longer New Song Title').evaluate().length;
        expect(old + fresh, 1, reason: 'one title at $ms ms');
        if (fresh == 1) arrived = true;
        if (arrived && old == 1) sawOldAfter = true;
        if (ms < 100 && fresh == 1) sawNewBefore = true;
        expect(label, findsOneWidget, reason: 'the label does not blink at $ms ms');
        expect(t.state(find.byType(MixLabel)), same(labelState));
      }
      expect(sawOldAfter, isFalse);
      expect(sawNewBefore, isFalse, reason: 'the old words leave first');
      expect(shown(t), ['0:32', '-2:48']);
      expect(zone(t).baton, isNull);
      expect(t.takeException(), isNull);
      await end(t, p);
    });

    testWidgets('the bar runs the pass', (t) async {
      final p = await player(t);
      p.handOff();
      await t.pump();
      expect(zone(t).baton!.from, closeTo(189 / 204, 1e-6));
      expect(t.widget<ThinSlider>(find.byType(ThinSlider).first).value,
          closeTo(32 / 200, 1e-6), reason: 'the live position, not a glide back to it');
      await t.pump(const Duration(milliseconds: 100));
      // A seek made elsewhere (a lyric line) ends it.
      p.seek(const Duration(seconds: 90));
      await t.pump();
      await t.pump();
      expect(zone(t).baton, isNull);
      await end(t, p);
    });

    testWidgets('a skip has no pass and its times change at once', (t) async {
      final p = await player(t);
      p.skip(p.incoming);
      p.total = const Duration(minutes: 3, seconds: 20);
      p.tick(Duration.zero);
      await t.pump();
      await t.pump();
      expect(zone(t).baton, isNull);
      expect(shown(t), ['0:00', '-3:20']);
      await t.pump(const Duration(seconds: 1));
      await end(t, p);
    });

    testWidgets('a skip in the middle of the exchange snaps to what is true', (t) async {
      final p = await player(t);
      p.handOff();
      await t.pump();
      await t.pump(const Duration(milliseconds: 60));
      p.skip(stageTrack('ccccccccccc', 'Third Song', 'Third Artist'));
      p.total = const Duration(minutes: 4);
      p.tick(Duration.zero);
      await t.pump();
      await t.pump();
      expect(zone(t).baton, isNull);
      expect(shown(t), ['0:00', '-4:00']);
      await t.pump(const Duration(seconds: 1));
      expect(find.text('Third Song'), findsOneWidget);
      expect(find.text('Old Song'), findsNothing);
      expect(t.takeException(), isNull);
      await end(t, p);
    });

    testWidgets('paused just after the handoff, it still finishes', (t) async {
      final p = await player(t);
      p.handOff();
      await t.pump();
      p.playing = false;
      p.notifyListeners();
      await t.pump(const Duration(seconds: 1));
      await t.pump();
      expect(zone(t).baton, isNull);
      expect(find.text('A Much Longer New Song Title'), findsOneWidget);
      await end(t, p);
    });
  });

  group('the mini player', () {
    dynamic painter(WidgetTester t) => t
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((c) => c.painter)
        .singleWhere((p) => p.runtimeType.toString() == '_HairlinePainter') as dynamic;

    Future<StageProvider> pill(WidgetTester t) async {
      await t.binding.setSurfaceSize(const Size(390, 200));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final p = StageProvider(
        outgoing: stageTrack('aaaaaaaaaaa', 'Old Song', 'Old Artist'),
        incoming: stageTrack('bbbbbbbbbbb', 'New Song', 'New Artist'),
      );
      addTearDown(p.close);
      await t.pumpWidget(ChangeNotifierProvider<MusicProvider>.value(
        value: p,
        child: const MaterialApp(home: Scaffold(body: Center(child: MiniPlayer()))),
      ));
      p.tick(p.at);
      await t.pump(const Duration(milliseconds: 400));
      return p;
    }

    testWidgets('passes the same baton on its line, and swaps its words in order', (t) async {
      final p = await pill(t);
      p.handOff();
      await t.pump();
      final SeekZoneFrame frame = painter(t).zone as SeekZoneFrame;
      expect(frame.baton!.from, closeTo(189 / 204, 1e-6));
      expect(painter(t).progress, closeTo(32 / 200, 1e-6),
          reason: 'the new position, before the stream has said anything');
      expect(find.text('Old Song'), findsOneWidget);
      expect(find.text('New Song'), findsNothing);
      await t.pump(TrackTextSwap.leave);
      expect(find.text('Old Song'), findsNothing);
      expect(find.text('New Song'), findsOneWidget);
      await t.pump(Motion.baton);
      await t.pump();
      expect((painter(t).zone as SeekZoneFrame).baton, isNull);
      await t.pumpWidget(const SizedBox());
      p.dispose();
      await t.pump(const Duration(seconds: 30));
    });

    Finder layers() => find.descendant(
        of: find.byType(CoverDissolve), matching: find.byType(FadeTransition));
    double top(WidgetTester t) =>
        t.widgetList<FadeTransition>(layers()).last.opacity.value;

    testWidgets('its cover dissolves in over the old one while the title changes', (t) async {
      final p = await pill(t);
      expect(layers(), findsOneWidget);
      p.handOff();
      await t.pump();
      expect(layers(), findsNWidgets(2));
      expect(top(t), 0, reason: 'the first frame is the picture as it stood');
      var last = 0.0;
      for (var ms = 0; ms < CoverDissolve.window.inMilliseconds; ms += 40) {
        await t.pump(const Duration(milliseconds: 40));
        expect(top(t), greaterThanOrEqualTo(last));
        last = top(t);
        expect(t.widgetList<FadeTransition>(layers()).first.opacity.value, 1,
            reason: 'the old one stays solid underneath: no dip');
      }
      expect(top(t), 1);
      // A skip afterwards is one cover again, changed at once.
      p.skip(stageTrack('ccccccccccc', 'Third Song', 'Third Artist'));
      await t.pump();
      expect(layers(), findsOneWidget);
      expect(top(t), 1);
      await t.pumpWidget(const SizedBox());
      p.dispose();
      await t.pump(const Duration(seconds: 30));
    });

    testWidgets('with reduced motion the cover just changes', (t) async {
      t.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
      final p = await pill(t);
      p.handOff();
      await t.pump();
      expect(layers(), findsOneWidget);
      expect(find.text('New Song'), findsOneWidget);
      expect(find.text('Old Song'), findsNothing);
      await t.pumpWidget(const SizedBox());
      p.dispose();
      await t.pump(const Duration(seconds: 30));
    });

    testWidgets('a skip is drawn as it always was', (t) async {
      final p = await pill(t);
      p.skip(p.incoming);
      await t.pump();
      expect((painter(t).zone as SeekZoneFrame).baton, isNull);
      expect(layers(), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      p.dispose();
      await t.pump(const Duration(seconds: 30));
    });
  });
}
