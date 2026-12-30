import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/components/group_layout.dart';
import 'package:music_streaming_app/m3/components/m3_connected_group.dart';
import 'package:music_streaming_app/m3/tokens/m3_haptics.dart';

import 'b1_harness.dart';

const _segments = [
  M3Segment(value: 'player', icon: Icons.album, label: 'Player'),
  M3Segment(value: 'lyrics', icon: Icons.lyrics, label: 'Lyrics'),
  M3Segment(value: 'queue', icon: Icons.queue_music, label: 'Queue'),
];

/// Holds the selection the way a screen would.
class _Host extends StatefulWidget {
  const _Host({
    this.segments = _segments,
    this.initial = const {'player'},
    this.multi = false,
    this.log,
  });

  final List<M3Segment<String>> segments;
  final Set<String> initial;
  final bool multi;
  final List<Set<String>>? log;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  late Set<String> _selected = widget.initial;

  @override
  Widget build(BuildContext context) => M3ConnectedGroup<String>(
        segments: widget.segments,
        selected: _selected,
        multiSelect: widget.multi,
        onChanged: (next) {
          widget.log?.add(next);
          setState(() => _selected = next);
        },
      );
}

final _layout = find.byType(M3GroupLayout);

/// Room for three labels in the test font, whose letters are all 1 em wide.
const double _wide = 500;
List<RRect> _rects(WidgetTester tester) => rrects(tester, _layout);

/// Icons and labels painted.
int _glyphs(WidgetTester tester) {
  final canvas = TestRecordingCanvas();
  tester
      .renderObject(_layout)
      .paint(TestRecordingPaintingContext(canvas), Offset.zero);
  return canvas.invocations
      .where((c) => c.invocation.memberName == #drawParagraph)
      .length;
}

List<Color> _colors(WidgetTester tester) => [
      for (final p in rrectPaints(tester, _layout)) p.color,
    ];

void main() {
  final felt = catchHaptics();

  testWidgets('2 dp apart, 8 dp inside, full outside and when selected', (
    tester,
  ) async {
    await tester.pumpWidget(app(const _Host(), width: _wide));
    final r = _rects(tester);
    expect(r[1].left - r[0].right, 2);
    expect(r[2].left - r[1].right, 2);
    expect(r[0].width, closeTo(r[1].width, 0.01));
    expect(r.last.right - r.first.left, closeTo(_wide, 0.01));
    expect(r[0].tlRadiusX, 20);
    expect(r[0].trRadiusX, 20, reason: 'selected, so a full pill');
    expect(r[1].tlRadiusX, 8);
    expect(r[1].trRadiusX, 8);
    expect(r[2].tlRadiusX, 8);
    expect(r[2].trRadiusX, 20, reason: 'the outer end');
    expect(_colors(tester)[0], isSameColorAs(scheme.primary));
    expect(_colors(tester)[1], isSameColorAs(scheme.secondaryContainer));
    expect(_colors(tester)[2], isSameColorAs(scheme.secondaryContainer));
  });

  testWidgets('a press tightens to 4 and moves nobody', (tester) async {
    await tester.pumpWidget(app(const _Host(), width: _wide));
    final before = [for (final r in _rects(tester)) r.width];
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Lyrics')),
    );
    await frames(tester, 30);
    expect(_rects(tester)[1].tlRadiusX, closeTo(4, 0.1));
    expect([for (final r in _rects(tester)) r.width], before);
    await gesture.up();
    await frames(tester);
  });

  testWidgets('one of several: tapping moves the pill and the colour', (
    tester,
  ) async {
    final log = <Set<String>>[];
    await tester.pumpWidget(app(_Host(log: log), width: _wide));
    await tester.tap(find.text('Queue'));
    final reds = <double>[];
    for (var i = 0; i < 80; i++) {
      await tester.pump(frame);
      reds.add(_colors(tester)[2].r);
    }
    expect(log, [
      {'queue'},
    ]);
    final from = scheme.secondaryContainer.r, to = scheme.primary.r;
    expect(reds.first, isNot(closeTo(to, 0.01)), reason: 'it travels');
    for (final red in reds) {
      expect(
        red,
        inInclusiveRange(
          (to < from ? to : from) - 1e-6,
          (to < from ? from : to) + 1e-6,
        ),
      );
    }
    expect(reds.last, closeTo(to, 1e-6));
    expect(_rects(tester)[2].tlRadiusX, 20);
    expect(_rects(tester)[0].trRadiusX, 8);
    expect(_colors(tester)[0], isSameColorAs(scheme.secondaryContainer));

    await tester.tap(find.text('Queue'));
    await frames(tester);
    expect(log, hasLength(1), reason: 'the chosen one stays chosen');
  });

  testWidgets('many of several toggle on and off', (tester) async {
    final log = <Set<String>>[];
    await tester.pumpWidget(app(_Host(multi: true, log: log), width: _wide));
    await tester.tap(find.text('Queue'));
    await frames(tester);
    await tester.tap(find.text('Player'));
    await frames(tester);
    expect(log, [
      {'player', 'queue'},
      {'queue'},
    ]);
    expect(felt, [M3Haptic.toggleOn, M3Haptic.toggleOff]);
  });

  testWidgets('says which is selected', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(app(const _Host(), width: _wide));
    expect(
      tester.getSemantics(find.bySemanticsLabel('Player')),
      isSemantics(isButton: true, isSelected: true, hasTapAction: true),
    );
    expect(
      tester.getSemantics(find.bySemanticsLabel('Lyrics')),
      isSemantics(isButton: true, isSelected: false),
    );
    semantics.dispose();
  });

  testWidgets('drops to icons rather than clip a label', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(app(const _Host(), width: _wide, textScale: 1));
    expect(_glyphs(tester), 6, reason: 'three icons, three labels');
    await tester.pumpWidget(app(const _Host(), width: 220, textScale: 1.3));
    expect(_glyphs(tester), 3, reason: 'icons only');
    expect(find.byIcon(Icons.lyrics), findsOneWidget);
    expect(find.bySemanticsLabel('Lyrics'), findsOneWidget);
    expect(tester.getSize(_layout).width, closeTo(220, 0.1));
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  testWidgets('scrolls when there are no icons to fall back to', (
    tester,
  ) async {
    final log = <Set<String>>[];
    await tester.pumpWidget(
      app(
        _Host(
          log: log,
          initial: const {'a'},
          segments: const [
            M3Segment(value: 'a', label: 'Recently added'),
            M3Segment(value: 'b', label: 'Downloaded'),
            M3Segment(value: 'c', label: 'Most played this year'),
          ],
        ),
        textScale: 1.3,
      ),
    );
    expect(tester.takeException(), isNull);
    for (final label in ['Recently added', 'Most played this year']) {
      final text = tester.renderObject(find.text(label)) as dynamic;
      expect(text.didExceedMaxLines, isFalse);
      expect(
        text.size.width,
        greaterThanOrEqualTo(text.getMaxIntrinsicWidth(double.infinity) - 0.5),
      );
    }
    expect(tester.getSize(_layout).width, greaterThan(360));
    await tester.drag(find.byType(CustomScrollView), const Offset(-600, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Most played this year'));
    await frames(tester);
    expect(log.single, {'c'});
  });

  testWidgets('right to left puts the first on the right', (tester) async {
    await tester.pumpWidget(app(const _Host(), rtl: true, width: _wide));
    final r = _rects(tester);
    expect(r[0].left, greaterThan(r[2].left));
    expect(r[0].trRadiusX, 20);
    expect(r[2].tlRadiusX, 20);
    expect(r[2].trRadiusX, 8);
    expect(
      tester.getCenter(find.text('Player')).dx,
      greaterThan(tester.getCenter(find.text('Queue')).dx),
    );
  });

  testWidgets('switching the choice does not lay out', (tester) async {
    await tester.pumpWidget(app(const _Host(), width: _wide));
    await tester.tap(find.text('Queue'));
    await tester.pump();
    final count = await layoutsDuring(() => frames(tester, 60));
    expect(count, 0);
  });

  testWidgets('without onChanged it is dimmed and dead', (tester) async {
    await tester.pumpWidget(
      app(
        const M3ConnectedGroup<String>(
          segments: _segments,
          selected: {'player'},
          onChanged: null,
        ),
        width: _wide,
      ),
    );
    expect(_colors(tester)[1].a, closeTo(0.12, 0.005));
    await tester.tap(find.text('Lyrics'));
    await frames(tester);
    expect(felt, isEmpty);
  });
}
