import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/design/motion/ambient_clock.dart';
import 'package:music_streaming_app/m3/components/m3_press.dart';
import 'package:music_streaming_app/m3/components/m3_track_row.dart';
import 'package:music_streaming_app/m3/theme/m3_theme.dart';
import 'package:music_streaming_app/m3/tokens/m3_color.dart';
import 'package:music_streaming_app/m3/tokens/m3_haptics.dart';

const _frame = Duration(milliseconds: 8);

Widget _app(Widget child,
        {bool rtl = false,
        bool reduced = false,
        double scale = 1,
        double width = 360}) =>
    MaterialApp(
      theme: M3Theme.build(
          scheme: schemeFromSeed(M3Color.fallbackSeed, Brightness.dark),
          black: false),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
              disableAnimations: reduced, textScaler: TextScaler.linear(scale)),
          child: Directionality(
            textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
            child: Scaffold(
              body: Align(
                alignment: Alignment.topCenter,
                child: SizedBox(width: width, child: child),
              ),
            ),
          ),
        ),
      ),
    );

Future<void> _frames(WidgetTester tester, [int count = 150]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(_frame);
  }
}

/// The background each row paints now: its corners and colour.
(RRect, Color) _paintOf(WidgetTester tester, String title) {
  final paint = tester.widget<CustomPaint>(find
      .ancestor(of: find.text(title), matching: find.byType(CustomPaint))
      .first);
  final canvas = TestRecordingCanvas();
  paint.painter!.paint(canvas, const Size(360, 64));
  final call = canvas.invocations
      .firstWhere((c) => c.invocation.memberName == #drawRRect);
  return (
    call.invocation.positionalArguments[0] as RRect,
    (call.invocation.positionalArguments[1] as Paint).color
  );
}

(double, double) _corners(WidgetTester tester, String title) {
  final r = _paintOf(tester, title).$1;
  return (r.tlRadiusY, r.blRadiusY);
}

void main() {
  final felt = <M3Haptic>[];
  setUp(() {
    felt.clear();
    M3Haptics.debugReset();
    M3Haptics.perform = felt.add;
  });
  tearDown(M3Haptics.debugReset);

  test('corners of first, middle, last and single', () {
    (double, double) of(M3RowPosition p) {
      final r = m3RowRadius(p);
      return (r.topLeft.y, r.bottomLeft.y);
    }

    expect(of(M3RowPosition.first), (20, 4));
    expect(of(M3RowPosition.middle), (4, 4));
    expect(of(M3RowPosition.last), (4, 20));
    expect(of(M3RowPosition.single), (20, 20));
    expect([for (var i = 0; i < 3; i++) M3RowPosition.of(i, 3)],
        [M3RowPosition.first, M3RowPosition.middle, M3RowPosition.last]);
    expect(M3RowPosition.of(0, 1), M3RowPosition.single);
  });

  test('pressed corners grow, detached ones are full, never negative', () {
    final pressed = m3RowRadius(M3RowPosition.middle, pressed: 1);
    expect(pressed.topLeft.y, greaterThan(4));
    expect(m3RowRadius(M3RowPosition.middle, detached: 1).topLeft.y, 20);
    expect(m3RowRadius(M3RowPosition.middle, above: 1).topLeft.y, 20);
    expect(m3RowRadius(M3RowPosition.middle, above: 1).bottomLeft.y, 4);
    expect(m3RowRadius(M3RowPosition.middle, detached: -.5).topLeft.y,
        greaterThanOrEqualTo(0));
  });

  testWidgets('a group shapes its rows and leaves 2 dp between them',
      (tester) async {
    await tester.pumpWidget(_app(const M3RowGroup(children: [
      M3TrackRow(title: 'one'),
      M3TrackRow(title: 'two'),
      M3TrackRow(title: 'three'),
    ])));
    expect(_corners(tester, 'one'), (20, 4));
    expect(_corners(tester, 'two'), (4, 4));
    expect(_corners(tester, 'three'), (4, 20));
    final rows = find.byType(M3TrackRow);
    expect(
        tester.getTopLeft(rows.at(1)).dy - tester.getBottomLeft(rows.at(0)).dy,
        2);
  });

  testWidgets('the current row takes the primary container and rounds off',
      (tester) async {
    Widget rows(bool current) => _app(M3RowGroup(children: [
          const M3TrackRow(title: 'one'),
          M3TrackRow(title: 'two', current: current),
          const M3TrackRow(title: 'three'),
        ]));
    await tester.pumpWidget(rows(false));
    final scheme = Theme.of(tester.element(find.text('one'))).colorScheme;
    expect(_paintOf(tester, 'two').$2.toARGB32(),
        scheme.surfaceContainer.toARGB32());

    await tester.pumpWidget(rows(true));
    await _frames(tester, 4);
    expect(_corners(tester, 'two').$1, inExclusiveRange(4, 20));
    await _frames(tester);
    expect(_corners(tester, 'two'), (20, 20));
    expect(_paintOf(tester, 'two').$2.toARGB32(),
        scheme.primaryContainer.toARGB32());
    expect(find.byType(M3PlayingBars), findsOneWidget);
  });

  testWidgets('the bars replace a track number and stand over a picture',
      (tester) async {
    double cover(WidgetTester tester) =>
        tester.widget<M3PlayingBars>(find.byType(M3PlayingBars)).scrim.a;
    await tester.pumpWidget(_app(const M3TrackRow(
        title: 'one',
        current: true,
        coverIsPicture: false,
        cover: Text('1'))));
    expect(cover(tester), 1);
    await tester.pumpWidget(_app(const M3TrackRow(
        title: 'one', current: true, cover: ColoredBox(color: Colors.red))));
    expect(cover(tester), lessThan(1));
  });

  testWidgets('selected shows a tick and says so', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
        _app(const M3TrackRow(title: 'one', selected: true, explicit: true)));
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    expect(tester.getSemantics(find.byType(M3Press)),
        isSemantics(isSelected: true, isButton: true));
    expect(tester.getSemantics(find.byType(M3Press)).label,
        allOf(contains('one'), contains('Explicit')));
    handle.dispose();
  });

  testWidgets('bars run only while playing', (tester) async {
    final before = AmbientClock.instance.holders;
    await tester.pumpWidget(
        _app(const M3TrackRow(title: 'one', current: true, playing: true)));
    expect(AmbientClock.instance.holders, before + 1);
    await tester.pumpWidget(
        _app(const M3TrackRow(title: 'one', current: true, playing: false)));
    expect(AmbientClock.instance.holders, before);
    await tester.pumpWidget(_app(
        const M3TrackRow(title: 'one', current: true, playing: true),
        reduced: true));
    expect(AmbientClock.instance.holders, before);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a swipe past the line acts, and the neighbours make way',
      (tester) async {
    var queued = 0;
    await tester.pumpWidget(_app(M3RowGroup(children: [
      const M3TrackRow(title: 'one'),
      M3TrackRow(
        title: 'two',
        startAction: M3RowAction(
            icon: Icons.queue_music_rounded,
            label: 'Add to queue',
            onCommit: () => queued++),
      ),
      const M3TrackRow(title: 'three'),
    ])));
    final rest = tester.getTopLeft(find.text('two')).dx;
    final gesture =
        await tester.startGesture(tester.getCenter(find.text('two')));
    await gesture.moveBy(const Offset(40, 0));
    await gesture.moveBy(const Offset(110, 0));
    await tester.pump();
    expect(tester.getTopLeft(find.text('two')).dx, greaterThan(rest + 80));
    expect(_corners(tester, 'two'), (20, 20));
    expect(_corners(tester, 'one').$2, 20);
    expect(_corners(tester, 'three').$1, 20);
    expect(felt, [M3Haptic.commit]);

    await gesture.up();
    await _frames(tester);
    expect(queued, 1);
    expect(tester.getTopLeft(find.text('two')).dx, rest);
    expect(_corners(tester, 'one').$2, 4);
    expect(_corners(tester, 'three').$1, 4);
  });

  testWidgets('a short swipe springs back and does nothing', (tester) async {
    var queued = 0;
    await tester.pumpWidget(_app(M3TrackRow(
      title: 'one',
      startAction:
          M3RowAction(icon: Icons.add, label: 'Add', onCommit: () => queued++),
    )));
    await tester.drag(find.text('one'), const Offset(50, 0));
    await _frames(tester);
    expect(queued, 0);
  });

  testWidgets('a removal leaves first, then tells; RTL mirrors it',
      (tester) async {
    var removed = 0;
    final items = ['one', 'two'];
    await tester.pumpWidget(_app(
      StatefulBuilder(
        builder: (context, setState) => M3RowGroup(children: [
          for (final item in items)
            M3TrackRow(
              key: ValueKey(item),
              title: item,
              endAction: M3RowAction(
                icon: Icons.delete_outline_rounded,
                label: 'Remove',
                removes: true,
                onCommit: () => setState(() {
                  removed++;
                  items.remove(item);
                }),
              ),
            ),
        ]),
      ),
      rtl: true,
    ));
    // Towards the start of an RTL line is to the right.
    await tester.drag(find.text('one'), const Offset(200, 0));
    await tester.pump(_frame);
    expect(removed, 0);
    await _frames(tester);
    expect(removed, 1);
    expect(find.text('one'), findsNothing);
    expect(_corners(tester, 'two'), (20, 20));
  });

  testWidgets('swipe actions are offered to a screen reader', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(_app(M3TrackRow(
      title: 'one',
      endAction: M3RowAction(icon: Icons.add, label: 'Remove', onCommit: () {}),
    )));
    expect(
        tester.getSemantics(find.byType(M3Press)),
        isSemantics(
            customActions: [const CustomSemanticsAction(label: 'Remove')]));
    handle.dispose();
  });

  testWidgets('the trailing button keeps its own tap', (tester) async {
    var row = 0, more = 0;
    await tester.pumpWidget(_app(M3TrackRow(
      title: 'one',
      onTap: () => row++,
      trailing: IconButton(
          onPressed: () => more++, icon: const Icon(Icons.more_vert)),
      dragHandle: const Icon(Icons.drag_handle),
    )));
    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.tap(find.text('one'));
    await _frames(tester);
    expect((row, more), (1, 1));
  });

  testWidgets('long text at 1.3 and 360 dp does not overflow', (tester) async {
    final long = 'very long title ' * 10;
    await tester.pumpWidget(_app(
      M3TrackRow(
        title: long,
        subtitle: long,
        explicit: true,
        trailing: const Icon(Icons.more_vert),
        dragHandle: const Icon(Icons.drag_handle),
      ),
      scale: 1.3,
    ));
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(M3TrackRow)).height,
        greaterThanOrEqualTo(64));
  });

  testWidgets('a thousand rows build only those on screen', (tester) async {
    var built = 0;
    await tester.pumpWidget(_app(SizedBox(
      height: 600,
      child: CustomScrollView(slivers: [
        M3RowGroup.sliver(
          itemCount: 1000,
          itemBuilder: (context, i) {
            built++;
            return M3TrackRow(title: 'song $i');
          },
        ),
      ]),
    )));
    expect(built, lessThan(20));
    expect(_corners(tester, 'song 0'), (20, 4));
    expect(tester.binding.transientCallbackCount, 0);
  });
}
