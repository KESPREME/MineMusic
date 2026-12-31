import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/components/m3_mini_player.dart';
import 'package:music_streaming_app/m3/tokens/m3_haptics.dart';

import 'host.dart';

class _Log {
  final events = <String>[];
}

Widget _mini(
  _Log log, {
  bool playing = true,
  bool previous = true,
  String title = 'Song',
  double progress = 0.25,
  Widget? progressBar,
}) =>
    Scaffold(
      body: Align(
        alignment: Alignment.bottomCenter,
        child: M3MiniPlayer(
          title: title,
          artist: 'Artist',
          playing: playing,
          cover: const ColoredBox(color: Colors.transparent),
          progress: AlwaysStoppedAnimation(progress),
          progressBar: progressBar,
          onTap: () => log.events.add('open'),
          onPlayPause: () => log.events.add('play'),
          onNext: () => log.events.add('next'),
          onPrevious: previous ? () => log.events.add('previous') : null,
        ),
      ),
    );

Future<void> _swipe(WidgetTester tester, double dx) async {
  // Slow, so that only the distance can commit it.
  await tester.timedDrag(
      find.text('Song'), Offset(dx, 0), const Duration(seconds: 1));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => M3Haptics.perform = (_) {});
  tearDown(M3Haptics.debugReset);

  testWidgets('taps open, play and skip', (tester) async {
    final log = _Log();
    await pumpHost(tester, _mini(log));
    await tester.tap(find.text('Song'));
    await tester.tap(find.bySemanticsLabel('Pause'));
    await tester.tap(find.bySemanticsLabel('Next track'));
    await tester.pumpAndSettle();
    expect(log.events, ['open', 'play', 'next']);
    await pumpHost(tester, _mini(log, playing: false));
    expect(find.bySemanticsLabel('Play'), findsOneWidget);
  });

  testWidgets('a swipe to the start is next, to the end previous',
      (tester) async {
    final log = _Log();
    await pumpHost(tester, _mini(log));
    final home = tester.getTopLeft(find.text('Song'));
    await _swipe(tester, -140);
    expect(log.events, ['next']);
    await _swipe(tester, 140);
    expect(log.events, ['next', 'previous']);
    expect(tester.getTopLeft(find.text('Song')), home);
  });

  testWidgets('right to left swipes the other way', (tester) async {
    final log = _Log();
    await pumpHost(tester, _mini(log), rtl: true);
    await _swipe(tester, 140);
    expect(log.events, ['next']);
  });

  testWidgets('a short slow swipe goes back, a flick commits', (tester) async {
    final log = _Log();
    await pumpHost(tester, _mini(log));
    final home = tester.getTopLeft(find.text('Song'));
    await _swipe(tester, -45);
    expect(log.events, isEmpty);
    expect(tester.getTopLeft(find.text('Song')), home);

    // Short of the distance that commits by itself.
    await tester.fling(find.text('Song'), const Offset(-60, 0), 1500);
    await tester.pumpAndSettle();
    expect(log.events, ['next']);
  });

  testWidgets('the finger meets resistance, more where there is nothing',
      (tester) async {
    final log = _Log();
    await pumpHost(tester, _mini(log, previous: false));
    final home = tester.getTopLeft(find.text('Song')).dx;
    Future<double> pull(double dx) async {
      final gesture =
          await tester.startGesture(tester.getCenter(find.text('Song')));
      await gesture.moveBy(Offset(dx.sign * 20, 0));
      await gesture.moveBy(Offset(dx - dx.sign * 20, 0));
      await tester.pump();
      final moved = tester.getTopLeft(find.text('Song')).dx - home;
      await gesture.up();
      await tester.pumpAndSettle();
      return moved.abs();
    }

    final toNext = await pull(-150);
    final toNothing = await pull(150);
    expect(toNext, inExclusiveRange(30, 130));
    expect(toNothing, lessThan(toNext / 2));
    expect(log.events, ['next']);
  });

  testWidgets('a screen reader can skip without swiping', (tester) async {
    final handle = tester.ensureSemantics();
    final log = _Log();
    await pumpHost(tester, _mini(log));
    final node = tester.getSemantics(find.text('Song'));
    expect(node.label, contains('Song'));
    expect(node.label, contains('Artist'));
    for (final label in ['Next track', 'Previous track']) {
      node.owner!.performAction(
          node.id,
          SemanticsAction.customAction,
          CustomSemanticsAction.getIdentifier(
              CustomSemanticsAction(label: label)));
    }
    expect(log.events, ['next', 'previous']);
    handle.dispose();
  });

  testWidgets('a thin line shows the progress, and can be replaced',
      (tester) async {
    await pumpHost(tester, _mini(_Log(), progress: 0.25));
    final line = find.byKey(M3MiniPlayer.progressKey);
    final drawn = paintedRRects(tester, line);
    final width = tester.getSize(line).width;
    expect(tester.getSize(line).height, lessThanOrEqualTo(4));
    expect(drawn.first.width, width);
    expect(drawn.last.width, closeTo(width / 4, 0.5));
    expect(drawn.last.left, 0);

    await pumpHost(tester, _mini(_Log(), progress: 0.25), rtl: true);
    expect(paintedRRects(tester, line).last.right, closeTo(width, 0.5));

    await pumpHost(
        tester, _mini(_Log(), progressBar: const Text('wave here')));
    expect(find.text('wave here'), findsOneWidget);
    expect(line, findsNothing);
  });

  testWidgets('long titles fit 360 dp at text x1.3 with 48 dp buttons',
      (tester) async {
    await pumpHost(tester, _mini(_Log(), title: 'Very long title ' * 10),
        textScale: 1.3);
    expect(tester.takeException(), isNull);
    for (final label in ['Pause', 'Next track']) {
      final size = tester.getSize(find.bySemanticsLabel(label));
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
    }
  });
}
