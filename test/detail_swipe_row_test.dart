// The swipe on a track row: which way does what, the tick at the threshold, the
// list's own scroll, the screen reader, and a song listed twice.

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart' show MusicProvider;
import 'package:music_streaming_app/widgets/bitchord_detail/bitchord_swipeable_track_row.dart';
import 'package:music_streaming_app/widgets/glass_snackbar.dart';
import 'package:provider/provider.dart';

class _Queue extends ChangeNotifier implements MusicProvider {
  @override
  bool get isPlayerExpanded => false; // a toast asks where to sit

  final calls = <String>[];

  @override
  void playNext(Track track) => calls.add('next ${track.id}');

  @override
  void addToQueue(Track track) => calls.add('queue ${track.id}');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final _song = Track(id: 'one', trackName: 'Song', artistName: 'A', albumName: 'B', previewUrl: '');

void main() {
  late _Queue queue;
  late List<Object?> buzzes;

  setUp(() => queue = _Queue());

  Future<void> pump(WidgetTester tester, {int rows = 1, bool still = false, ScrollController? scroll}) async {
    buzzes = [];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') buzzes.add(call.arguments);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ChangeNotifierProvider<MusicProvider>.value(
      value: queue,
      child: MaterialApp(
        builder: (context, child) =>
            MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: still), child: child!),
        home: Scaffold(
          body: ListView(
            controller: scroll,
            children: [
              for (var i = 0; i < rows; i++)
                BitchordSwipeableTrackRow(
                  track: _song,
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: () => queue.calls.add('tap $i'),
                      child: SizedBox(height: 60, width: double.infinity, child: Text('Row $i')),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    ));
  }

  double left(WidgetTester tester, [String row = 'Row 0']) => tester.getTopLeft(find.text(row)).dx;

  /// Puts a finger on the first row and takes it past the touch slop.
  Future<TestGesture> grab(WidgetTester tester, double direction) async {
    final finger = await tester.startGesture(tester.getCenter(find.text('Row 0')));
    await finger.moveBy(Offset(30 * direction, 0));
    await tester.pump();
    return finger;
  }

  testWidgets('right plays next, left adds to the queue, and each says so', (tester) async {
    await pump(tester);

    var finger = await grab(tester, 1);
    await finger.moveBy(const Offset(200, 0));
    await tester.pump();
    expect(find.text('Play next'), findsOneWidget);
    expect(find.byIcon(Icons.queue_play_next_rounded), findsOneWidget);
    expect(find.text('Add to queue'), findsNothing);
    await finger.up();
    await tester.pumpAndSettle();
    expect(queue.calls, ['next one']);
    expect(find.byType(GlassSnackBar), findsOneWidget);
    expect(left(tester), 0, reason: 'the row slides back');
    expect(find.text('Play next'), findsNothing);

    finger = await grab(tester, -1);
    await finger.moveBy(const Offset(-200, 0));
    await tester.pump();
    expect(find.text('Add to queue'), findsOneWidget);
    expect(find.byIcon(Icons.playlist_add_rounded), findsOneWidget);
    await finger.up();
    await tester.pumpAndSettle();
    expect(queue.calls, ['next one', 'queue one']);
  });

  testWidgets('one tick, when the threshold is crossed; short of it nothing happens', (tester) async {
    await pump(tester);
    final threshold = BitchordSwipeableTrackRow.thresholdFor(400);

    var finger = await grab(tester, 1);
    final start = left(tester);
    double scale() => tester.widget<Transform>(
            find.ancestor(of: find.byIcon(Icons.queue_play_next_rounded), matching: find.byType(Transform)).first)
        .transform
        .storage[0];
    await finger.moveBy(Offset(threshold - 20 - start, 0));
    await tester.pump();
    expect(buzzes, isEmpty);
    final small = scale();
    await finger.moveBy(const Offset(30, 0));
    await tester.pump();
    expect(buzzes, hasLength(1), reason: 'crossed');
    expect(scale(), greaterThan(small), reason: 'the icon grows to the threshold');
    await finger.moveBy(const Offset(-60, 0));
    await finger.moveBy(const Offset(60, 0));
    await tester.pump();
    await finger.up();
    await tester.pumpAndSettle();
    expect(buzzes, hasLength(1), reason: 'not again, and not on release');
    expect(queue.calls, ['next one']);

    queue.calls.clear();
    buzzes.clear();
    finger = await grab(tester, 1);
    await finger.moveBy(const Offset(60, 0));
    await finger.up();
    await tester.pumpAndSettle();
    expect(queue.calls, isEmpty);
    expect(buzzes, isEmpty);
    expect(left(tester), 0);
  });

  testWidgets('a drag up the list scrolls it and leaves the row alone', (tester) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await pump(tester, rows: 40, scroll: scroll);
    await tester.drag(find.text('Row 3'), const Offset(12, -300));
    await tester.pumpAndSettle();
    expect(scroll.offset, greaterThan(200));
    expect(queue.calls, isEmpty);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('a tap is still a tap', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Row 0'));
    expect(queue.calls, ['tap 0']);
  });

  testWidgets('a screen reader has both as actions on the row', (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(tester);
    final row = find.semantics.byLabel('Row 0');
    expect(tester.getSemantics(find.text('Row 0')), isSemantics(
      hasTapAction: true,
      customActions: const [
        CustomSemanticsAction(label: 'Play next'),
        CustomSemanticsAction(label: 'Add to queue'),
      ],
    ));
    tester.semantics.customAction(row, const CustomSemanticsAction(label: 'Play next'));
    tester.semantics.customAction(row, const CustomSemanticsAction(label: 'Add to queue'));
    await tester.pumpAndSettle();
    expect(queue.calls, ['next one', 'queue one']);
    semantics.dispose();
  });

  testWidgets('the same song twice is two rows', (tester) async {
    await pump(tester, rows: 2);
    await tester.drag(find.text('Row 1'), const Offset(250, 0));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(queue.calls, ['next one']);
  });

  testWidgets('with animations off the row is back at once', (tester) async {
    await pump(tester, still: true);
    final finger = await grab(tester, 1);
    await finger.moveBy(const Offset(200, 0));
    await finger.up();
    await tester.pump();
    expect(left(tester), 0);
  });
}
