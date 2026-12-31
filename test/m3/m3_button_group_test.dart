import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/components/group_layout.dart';
import 'package:music_streaming_app/m3/components/m3_button_group.dart';
import 'package:music_streaming_app/m3/components/m3_loading_indicator.dart';
import 'package:music_streaming_app/m3/components/m3_play_pause.dart';

import 'b1_harness.dart';

const _icons = [Icons.skip_previous, Icons.shuffle, Icons.skip_next];
const _names = ['one', 'two', 'three'];

Widget _group({List<int>? taps, bool enabled = true}) => M3ButtonGroup(
      buttons: [
        for (var i = 0; i < 3; i++)
          M3GroupButton(
            icon: _icons[i],
            semanticLabel: _names[i],
            width: 80,
            onPressed: enabled ? () => taps?.add(i) : null,
          ),
      ],
    );

final _layout = find.byType(M3GroupLayout);

List<RRect> _rects(WidgetTester tester) => rrects(tester, _layout);

List<double> _widths(WidgetTester tester) => [
      for (final r in _rects(tester)) r.width,
    ];

Offset _slot(WidgetTester tester, int i) {
  final box = tester.getRect(_layout);
  // Three 80 dp slots with 8 dp between.
  return Offset(box.left + 40 + 88 * i, box.center.dy);
}

/// Width, span and gaps hold at this very frame.
void _expectSound(WidgetTester tester, {double span = 256, double gap = 8}) {
  final rects = _rects(tester)..sort((a, b) => a.left.compareTo(b.left));
  expect(rects.last.right - rects.first.left, closeTo(span, 0.5));
  for (var i = 1; i < rects.length; i++) {
    expect(rects[i].left - rects[i - 1].right, closeTo(gap, 0.5));
  }
}

void main() {
  catchHaptics();

  testWidgets('rests in its slots, round', (tester) async {
    await tester.pumpWidget(app(_group()));
    expect(tester.getSize(_layout), const Size(256, 56));
    expect(_widths(tester), [80, 80, 80]);
    expect(_rects(tester).map((r) => r.tlRadiusX), [28, 28, 28]);
    _expectSound(tester);
  });

  testWidgets('the pressed one widens 15 percent, taken from both sides', (
    tester,
  ) async {
    await tester.pumpWidget(app(_group()));
    final gesture = await tester.startGesture(_slot(tester, 1));
    var peak = 0.0;
    for (var i = 0; i < 100; i++) {
      await tester.pump(frame);
      _expectSound(tester);
      peak = math.max(peak, _widths(tester)[1]);
    }
    // The way in is measured from the reference: no bounce on it.
    expect(peak, lessThan(92.3));
    final held = _widths(tester);
    expect(held[1], closeTo(92, 0.1));
    expect(held[0], closeTo(74, 0.1));
    expect(held[2], closeTo(74, 0.1));
    expect(_rects(tester)[1].tlRadiusX, 12, reason: 'corners tighten');
    await gesture.up();
    await frames(tester);
    expect(_widths(tester), [80, 80, 80]);
  });

  testWidgets('in by 217 ms, out by 333 with a small bounce', (tester) async {
    await tester.pumpWidget(app(_group()));
    final gesture = await tester.startGesture(_slot(tester, 1));
    await frames(tester, 14);
    expect(_widths(tester)[1], inExclusiveRange(86, 91), reason: 'not at once');
    await frames(tester, 14);
    expect(_widths(tester)[1], closeTo(92, .4));
    await frames(tester, 30);
    await gesture.up();
    var low = 100.0;
    for (var i = 0; i < 42; i++) {
      await tester.pump(frame);
      low = math.min(low, _widths(tester)[1]);
    }
    expect(low, inExclusiveRange(79, 79.7));
    expect(_widths(tester)[1], closeTo(80, .3));
  });

  testWidgets('a quick tap still shows the whole squeeze', (tester) async {
    final taps = <int>[];
    await tester.pumpWidget(app(_group(taps: taps)));
    await tester.tapAt(_slot(tester, 1));
    var peak = 0.0;
    for (var i = 0; i < 150; i++) {
      await tester.pump(frame);
      peak = math.max(peak, _widths(tester)[1]);
    }
    expect(peak, greaterThan(91.5));
    expect(_widths(tester), [80, 80, 80]);
    expect(taps, [1]);
  });

  testWidgets('a neighbour never goes under 48 dp', (tester) async {
    await tester.pumpWidget(app(M3ButtonGroup(
      buttons: [
        for (var i = 0; i < 3; i++)
          M3GroupButton(
            icon: _icons[i],
            semanticLabel: _names[i],
            width: i == 1 ? 120 : 52,
            onPressed: () {},
          ),
      ],
    )));
    final gesture = await tester.startGesture(tester.getCenter(_layout));
    for (var i = 0; i < 60; i++) {
      await tester.pump(frame);
      expect(_widths(tester)[0], greaterThanOrEqualTo(48));
      expect(_widths(tester)[2], greaterThanOrEqualTo(48));
      expect(tester.getSize(_layout).width, 240);
    }
    expect(_widths(tester)[1], greaterThan(126));
    await gesture.up();
  });

  testWidgets('an end pushes inward only', (tester) async {
    await tester.pumpWidget(app(_group()));
    final left = _rects(tester).first.left;
    final gesture = await tester.startGesture(_slot(tester, 0));
    await frames(tester);
    final held = _widths(tester);
    expect(held[0], closeTo(92, 0.1));
    expect(held[1], closeTo(68, 0.1));
    expect(held[2], closeTo(80, 0.1));
    expect(_rects(tester).first.left, left);
    await gesture.up();
  });

  testWidgets('release keeps its speed and recoils past rest', (tester) async {
    await tester.pumpWidget(app(_group()));
    final gesture = await tester.startGesture(_slot(tester, 1));
    // 96 ms in: the squeeze spring is a little over halfway to 92.
    await frames(tester, 12);
    final mid = _widths(tester)[1];
    expect(mid, greaterThan(88), reason: 'most of the way, still moving');
    expect(mid, lessThan(92));
    await gesture.up();
    await tester.pump(frame);
    expect(
      _widths(tester)[1],
      greaterThan(mid),
      reason: 'the spring turns round, it does not snap back',
    );
    var low = 100.0;
    var last = _widths(tester)[1];
    for (var i = 0; i < 100; i++) {
      await tester.pump(frame);
      _expectSound(tester);
      final now = _widths(tester)[1];
      expect((now - last).abs(), lessThan(3), reason: 'no jump');
      low = math.min(low, now);
      last = now;
    }
    expect(low, lessThan(79.5));
    expect(last, 80);
  });

  testWidgets('two quick presses overlap and stay sound', (tester) async {
    final taps = <int>[];
    await tester.pumpWidget(app(_group(taps: taps)));
    var before = _widths(tester);
    var both = false;
    Future<void> watch(int count) async {
      for (var i = 0; i < count; i++) {
        await tester.pump(frame);
        _expectSound(tester);
        final now = _widths(tester);
        for (var j = 0; j < 3; j++) {
          expect((now[j] - before[j]).abs(), lessThan(5), reason: 'no jump');
        }
        both = both || (now[0] > 82 && now[2] > 82);
        before = now;
      }
    }

    await tester.tapAt(_slot(tester, 0));
    await watch(3);
    await tester.tapAt(_slot(tester, 2));
    await watch(120);
    expect(both, isTrue);
    expect(taps, [0, 2]);
    expect(_widths(tester), [80, 80, 80]);
  });

  testWidgets('a finger hits its slot, not the swollen neighbour', (
    tester,
  ) async {
    final taps = <int>[];
    await tester.pumpWidget(app(_group(taps: taps)));
    final box = tester.getRect(_layout);
    final gesture = await tester.startGesture(_slot(tester, 1));
    await frames(tester);
    // 2 dp into the third slot, which the second now paints over.
    await tester.tapAt(Offset(box.left + 178, box.center.dy), pointer: 7);
    await frames(tester);
    expect(taps, [2]);
    await gesture.up();
  });

  testWidgets('icons stay their size, in the middle of the moving rect', (
    tester,
  ) async {
    await tester.pumpWidget(app(_group()));
    final box = tester.getRect(_layout);
    final gesture = await tester.startGesture(_slot(tester, 0));
    await frames(tester);
    for (var i = 0; i < 3; i++) {
      final icon = tester.getRect(find.byIcon(_icons[i]));
      expect(icon.width, 24);
      expect(
        icon.center.dx,
        closeTo(box.left + _rects(tester)[i].center.dx, 0.1),
      );
    }
    await gesture.up();
  });

  testWidgets('pressing paints, it never lays out', (tester) async {
    await tester.pumpWidget(app(_group()));
    final gesture = await tester.startGesture(_slot(tester, 1));
    final count = await layoutsDuring(() async {
      await frames(tester, 30);
      await gesture.up();
      await frames(tester, 30);
    });
    expect(count, 0);
  });

  testWidgets('reduced motion keeps every width', (tester) async {
    await tester.pumpWidget(app(_group(), reduced: true));
    final gesture = await tester.startGesture(_slot(tester, 1));
    for (var i = 0; i < 40; i++) {
      await tester.pump(frame);
      expect(_widths(tester), [80, 80, 80]);
    }
    expect(_rects(tester)[1].tlRadiusX, 12, reason: 'still answers the finger');
    await gesture.up();
  });

  testWidgets('right to left mirrors the order and the push', (tester) async {
    final taps = <int>[];
    await tester.pumpWidget(app(_group(taps: taps), rtl: true));
    expect(_rects(tester)[0].left, 176);
    expect(_rects(tester)[2].left, 0);
    final gesture = await tester.startGesture(_slot(tester, 2));
    await frames(tester);
    final rects = _rects(tester);
    expect(rects[0].right, 256, reason: 'the first grows leftwards');
    expect(rects[0].width, closeTo(92, 0.1));
    expect(rects[1].width, closeTo(68, 0.1));
    await gesture.up();
    await frames(tester);
    expect(taps, [0]);
  });

  testWidgets('a disabled group does not move', (tester) async {
    await tester.pumpWidget(app(_group(enabled: false)));
    final gesture = await tester.startGesture(_slot(tester, 1));
    await frames(tester);
    expect(_widths(tester), [80, 80, 80]);
    await gesture.up();
  });

  testWidgets('each button reads by name', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(app(_group()));
    for (final name in _names) {
      expect(find.bySemanticsLabel(name), findsOneWidget);
      expect(
        tester.getSemantics(find.bySemanticsLabel(name)),
        isSemantics(isButton: true, hasTapAction: true),
      );
    }
    semantics.dispose();
  });

  testWidgets('long labels at large text shrink to fit 360 dp', (tester) async {
    await tester.pumpWidget(
      app(
        M3ButtonGroup(
          buttons: [
            for (final label in ['Download everything', 'Add to a playlist'])
              M3GroupButton(icon: Icons.add, label: label, onPressed: () {}),
            M3GroupButton(
              icon: Icons.more_vert,
              semanticLabel: 'More',
              onPressed: () {},
            ),
          ],
        ),
        textScale: 1.3,
      ),
    );
    expect(tester.takeException(), isNull);
    expect(tester.getSize(_layout).width, lessThanOrEqualTo(360));
  });

  group('transport', () {
    Widget transport({
      bool playing = false,
      bool loading = false,
      List<String>? log,
    }) =>
        M3TransportGroup(
          playing: playing,
          loading: loading,
          onPrevious: () => log?.add('previous'),
          onPlayPause: () => log?.add('play'),
          onNext: () => log?.add('next'),
        );

    testWidgets('a wide contrasting centre between two', (tester) async {
      await tester.pumpWidget(app(transport()));
      final rects = _rects(tester);
      expect(rects[1].width, greaterThan(rects[0].width * 1.4));
      expect(rects[0].width, rects[2].width);
      final colors = rrectPaints(tester, _layout).map((p) => p.color).toList();
      expect(colors[1], isSameColorAs(scheme.primary));
      expect(colors[0], isSameColorAs(scheme.secondaryContainer));
      expect(colors[2], isSameColorAs(scheme.secondaryContainer));
    });

    testWidgets('the centre squares up while playing', (tester) async {
      await tester.pumpWidget(app(transport()));
      expect(_rects(tester)[1].tlRadiusX, 48);
      await tester.pumpWidget(app(transport(playing: true)));
      await frames(tester);
      expect(_rects(tester)[1].tlRadiusX, 28);
      expect(_rects(tester)[0].tlRadiusX, lessThan(48.1));
    });

    testWidgets('keeps previous on the left in right to left', (tester) async {
      final log = <String>[];
      await tester.pumpWidget(app(transport(log: log), rtl: true));
      final box = tester.getRect(_layout);
      await tester.tapAt(Offset(box.left + 20, box.center.dy));
      await frames(tester);
      expect(log, ['previous']);
    });

    testWidgets('names its buttons and waits before showing the ring', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(app(transport(loading: true)));
      expect(find.bySemanticsLabel('Previous'), findsOneWidget);
      expect(find.bySemanticsLabel('Play'), findsOneWidget);
      expect(find.bySemanticsLabel('Next'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.bySemanticsLabel('Loading'), findsOneWidget);
      expect(find.byType(M3LoadingIndicator), findsOneWidget);
      await tester.pumpWidget(app(transport(playing: true)));
      expect(find.bySemanticsLabel('Pause'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('holds its span in 320 dp', (tester) async {
      await tester.pumpWidget(app(transport(), width: 280));
      expect(tester.getSize(_layout).width, closeTo(280, 0.1));
      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(M3PlayPauseGlyph)),
      );
      for (var i = 0; i < 40; i++) {
        await tester.pump(frame);
        _expectSound(tester, span: 280);
      }
      await gesture.up();
      await frames(tester);
    });
  });
}
