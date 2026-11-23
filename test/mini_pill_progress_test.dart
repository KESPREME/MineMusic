import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';
import 'package:music_streaming_app/widgets/covered_gate.dart';
import 'package:music_streaming_app/widgets/mini_player.dart';
import 'package:provider/provider.dart';

/// The pill's hairline is drawn from whole seconds (`position.inSeconds`), but
/// the position stream ticks about five times a second. Four of those five
/// rebuilt an identical picture, and every rebuild scheduled a frame that
/// re-rasterised the whole scene, glass lens included. The bar now rebuilds
/// only when the second it draws changes.
class _Fake extends MusicProvider {
  _Fake(this._positions);

  final StreamController<Duration> _positions;
  Duration now = const Duration(seconds: 10);

  @override
  Track? get currentTrack => Track(
        id: 'abcdefghijk',
        trackName: 'Glass track',
        artistName: 'Glass artist',
        albumName: 'Glass album',
        previewUrl: '',
      );
  @override
  bool get isPlaying => true;
  @override
  Duration get duration => const Duration(minutes: 3);
  @override
  Duration get position => now;
  @override
  Stream<Duration> get positionStream => _positions.stream;
}

Future<void> _pump(
  WidgetTester t,
  _Fake p, {
  ValueNotifier<bool>? covered,
}) async {
  t.view.physicalSize = const Size(400, 800);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  Widget pill = const Scaffold(
    body: Align(alignment: Alignment.bottomCenter, child: MiniPlayer()),
  );
  if (covered != null) pill = CoveredScope(covered: covered, child: pill);
  await t.pumpWidget(ChangeNotifierProvider<MusicProvider>.value(
    value: p,
    child: MaterialApp(
      theme: GlassTheme.build(AccentColors.peach)
          .copyWith(splashFactory: NoSplash.splashFactory),
      home: pill,
    ),
  ));
  // Past the entry slide, so nothing else is moving.
  await t.pump(const Duration(milliseconds: 400));
}

/// The hairline's painter. A new one is made by every build of the bar, so its
/// identity counts builds; its progress is what is drawn.
CustomPainter _hairline(WidgetTester t) => t
    .widgetList<CustomPaint>(find.byType(CustomPaint))
    .map((c) => c.painter)
    .whereType<CustomPainter>()
    .singleWhere((p) => p.runtimeType.toString() == '_HairlinePainter');

double _progress(CustomPainter p) => (p as dynamic).progress as double;

void main() {
  late StreamController<Duration> positions;

  setUp(() => positions = StreamController<Duration>.broadcast());
  tearDown(() => positions.close());

  // The first pump delivers the event (which calls setState), the second
  // builds the frame it asked for.
  Future<void> emit(WidgetTester t, Duration d) async {
    positions.add(d);
    await t.pump();
    await t.pump();
  }

  testWidgets('five position events inside one second build the bar once',
      (tester) async {
    await _pump(tester, _Fake(positions));
    final before = _hairline(tester);
    expect(_progress(before), 10 / 180);

    for (final ms in [200, 400, 600, 800, 999]) {
      await emit(tester, Duration(seconds: 10, milliseconds: ms));
    }
    expect(_hairline(tester), same(before),
        reason: 'the drawn second did not change, so the bar is not rebuilt');
  });

  testWidgets('crossing into the next second rebuilds with the new value',
      (tester) async {
    await _pump(tester, _Fake(positions));
    final before = _hairline(tester);

    await emit(tester, const Duration(seconds: 10, milliseconds: 600));
    await emit(tester, const Duration(seconds: 11, milliseconds: 100));

    final after = _hairline(tester);
    expect(after, isNot(same(before)));
    expect(_progress(after), 11 / 180);

    await emit(tester, const Duration(seconds: 11, milliseconds: 700));
    expect(_hairline(tester), same(after));
  });

  testWidgets('a seek back to an earlier second is drawn', (tester) async {
    await _pump(tester, _Fake(positions));
    await emit(tester, const Duration(seconds: 90, milliseconds: 500));
    expect(_progress(_hairline(tester)), 90 / 180);
    await emit(tester, const Duration(seconds: 3));
    expect(_progress(_hairline(tester)), 3 / 180);
  });

  testWidgets('while covered it ignores the stream, and catches up once uncovered',
      (tester) async {
    final covered = ValueNotifier<bool>(true);
    addTearDown(covered.dispose);
    await _pump(tester, _Fake(positions), covered: covered);
    expect(_progress(_hairline(tester)), 10 / 180);

    await emit(tester, const Duration(seconds: 40));
    expect(_progress(_hairline(tester)), 10 / 180,
        reason: 'nobody can see the pill, so nothing is rebuilt');

    covered.value = false;
    await tester.pump();
    await emit(tester, const Duration(seconds: 41));
    expect(_progress(_hairline(tester)), 41 / 180);
  });
}
