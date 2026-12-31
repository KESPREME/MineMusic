import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/components/m3_switch.dart';
import 'package:music_streaming_app/m3/components/m3_track_row.dart';
import 'package:music_streaming_app/m3/player/m3_queue_view.dart';
import 'package:music_streaming_app/m3/tokens/m3_haptics.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/services/transition/transition_engine.dart';
import 'package:music_streaming_app/services/transition/transition_planner.dart';
import 'package:music_streaming_app/services/transition/transition_settings.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'host.dart';

Track _song(String name) => Track(
      id: name,
      trackName: name,
      artistName: 'by $name',
      albumName: 'Album',
      previewUrl: '',
    );

/// The real user queue; the collection and the station are stand-ins, since
/// only playback and the network fill them.
class _Fake extends MusicProvider {
  _Fake({
    List<String> picks = const [],
    List<String> collection = const [],
    List<String> station = const [],
  }) {
    for (final name in picks) {
      super.addToQueue(_song(name));
    }
    this.collection = [for (final n in collection) _song(n)];
    this.station = [for (final n in station) _song(n)];
  }

  Track? now = _song('Now');
  final mix = ValueNotifier<UpcomingMix?>(null);
  @override
  ValueListenable<UpcomingMix?> get upcomingMix => mix;
  List<Track> collection = [];
  List<Track> station = [];
  bool autoplay = true;
  final played = <(String, bool, bool)>[];

  @override
  Track? get currentTrack => now;
  @override
  bool get isPlaying => false;
  @override
  List<Track> get upcomingCollection => List.unmodifiable(collection);
  @override
  List<Track> get autoplayQueue => List.unmodifiable(station);
  @override
  bool get autoplayEnabled => autoplay;
  @override
  String get queueSourceLabel => 'Playlist';
  @override
  bool get canClearQueue => queue.isNotEmpty || station.isNotEmpty;

  @override
  Future<void> playTrack(
    Track track, {
    String? playlistId,
    List<Track>? playlistTracks,
    bool setContext = true,
    bool clearQueue = true,
    bool prefetchMetadata = true,
    bool recordHistory = true,
    bool byListener = true,
  }) async =>
      played.add((track.trackName, setContext, clearQueue));

  static void _reorder(List<Track> list, int from, int to) {
    final at = to > from ? to - 1 : to;
    list.insert(at, list.removeAt(from));
  }

  @override
  void reorderCollectionItem(int oldIndex, int newIndex) {
    _reorder(collection, oldIndex, newIndex);
    notifyListeners();
  }

  @override
  VoidCallback? removeCollectionItem(int index) {
    final track = collection.removeAt(index);
    notifyListeners();
    return () {
      collection.insert(index, track);
      notifyListeners();
    };
  }

  @override
  void reorderAutoplayItem(int oldIndex, int newIndex) {
    _reorder(station, oldIndex, newIndex);
    notifyListeners();
  }

  @override
  VoidCallback? removeStationItem(int index) {
    final track = station.removeAt(index);
    notifyListeners();
    return () {
      station.insert(index, track);
      notifyListeners();
    };
  }

  @override
  Future<void> setAutoplayEnabled(bool enabled) async {
    autoplay = enabled;
    if (!autoplay) station.clear();
    notifyListeners();
  }

  @override
  void clearQueue() {
    station.clear();
    super.clearQueue();
    notifyListeners();
  }

  void change(VoidCallback edit) {
    edit();
    notifyListeners();
  }
}

List<String> _names(List<Track> tracks) =>
    [for (final t in tracks) t.trackName];

Future<void> _settle(WidgetTester tester, [int frames = 90]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

Future<void> _show(
  WidgetTester tester,
  _Fake music, {
  Size size = const Size(360, 1400),
  double textScale = 1,
  bool rtl = false,
  bool reduced = false,
  EdgeInsets padding = EdgeInsets.zero,
  Widget Function(Widget)? wrap,
}) async {
  Widget view = M3QueueView(padding: padding);
  if (wrap != null) view = wrap(view);
  await pumpHost(
    tester,
    ChangeNotifierProvider<MusicProvider>.value(
      value: music,
      child: Scaffold(body: view),
    ),
    size: size,
    textScale: textScale,
    rtl: rtl,
    reduced: reduced,
  );
  await _settle(tester);
}

Finder _row(String name) =>
    find.byWidgetPredicate((w) => w is M3TrackRow && w.title == name,
        description: 'row $name');

/// Every row's title, top to bottom as painted.
List<String> _shown(WidgetTester tester) {
  final rows = find.byType(M3TrackRow).evaluate().toList();
  double top(Element e) =>
      (e.renderObject! as RenderBox).localToGlobal(Offset.zero).dy;
  rows.sort((a, b) => top(a).compareTo(top(b)));
  return [for (final e in rows) (e.widget as M3TrackRow).title];
}

Future<void> _swipeAway(WidgetTester tester, String name) async {
  await tester.drag(_row(name), const Offset(-300, 0));
  await _settle(tester, 60);
}

Finder _handle(String name) => find.descendant(
    of: _row(name), matching: find.byIcon(Icons.drag_handle_rounded));

/// Picks [name] up by its handle and moves it [rows] places.
Future<TestGesture> _lift(WidgetTester tester, String name, int rows) async {
  final gesture = await tester.startGesture(tester.getCenter(_handle(name)));
  await tester.pump();
  await gesture.moveBy(Offset(0, rows.sign * 20));
  await tester.pump();
  await gesture.moveBy(Offset(0, rows * 66.0 - rows.sign * 20));
  await _settle(tester, 30);
  return gesture;
}

Future<void> _dragBy(WidgetTester tester, String name, int rows) async {
  final gesture = await _lift(tester, name, rows);
  await gesture.up();
  await _settle(tester);
}

void main() {
  final felt = <M3Haptic>[];
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    felt.clear();
    M3Haptics.debugReset();
    M3Haptics.perform = felt.add;
  });
  tearDown(M3Haptics.debugReset);

  _Fake full() => _Fake(
        picks: ['Q1', 'Q2', 'Q3'],
        collection: ['C1', 'C2', 'C3'],
        station: ['A1', 'A2', 'A3'],
      );

  testWidgets('the transition is one short line, the rest behind a tap',
      (tester) async {
    final music = full();
    music.transitionSettings
      ..setStyle(TransitionStyle.automix)
      ..setEnabled(true);
    music.mix.value = const UpcomingMix(
      currentId: 'Now',
      nextId: 'Q1',
      durationMs: 200000,
      kind: PlanKind.beatmatched,
      reason: '',
      endAtMs: 8000,
      incomingRate: 1.02,
      analysed: true,
    );
    await _show(tester, music, size: const Size(360, 640), textScale: 1.3);
    expect(find.textContaining('Tempo matched'), findsNothing);
    expect(find.text('AutoMix · on the beat'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.info_outline_rounded));
    await _settle(tester);
    expect(find.textContaining('Tempo matched'), findsOneWidget);
    expect(find.text('Transition settings'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a song without a cover shows its initials', (tester) async {
    await _show(tester, _Fake(picks: ['Blue Monday']));
    expect(
        find.descendant(of: _row('Blue Monday'), matching: find.text('BM')),
        findsOneWidget);
  });

  testWidgets('sections in playing order, with their counts', (tester) async {
    await _show(tester, full());
    expect(find.text('Next in queue'), findsOneWidget);
    expect(find.text('Next from Playlist'), findsOneWidget);
    expect(find.text('Autoplay'), findsOneWidget);
    expect(find.bySemanticsLabel('Next in queue, 3 songs'), findsOneWidget);
    expect(find.text('Clear'), findsOneWidget);
    expect(_shown(tester),
        ['Q1', 'Q2', 'Q3', 'C1', 'C2', 'C3', 'A1', 'A2', 'A3']);
  });

  testWidgets('a tap in any section plays that song in place', (tester) async {
    final music = full();
    await _show(tester, music);
    for (final name in ['Q2', 'C2', 'A2']) {
      await tester.tap(find.text(name));
      await _settle(tester, 20);
    }
    expect(music.played, [
      ('Q2', false, false),
      ('C2', false, false),
      ('A2', false, false),
    ]);
  });

  testWidgets('swipe removes with a haptic, undo puts it back in place',
      (tester) async {
    final music = full();
    await _show(tester, music);
    await _swipeAway(tester, 'Q2');
    expect(_names(music.queue), ['Q1', 'Q3']);
    expect(felt, contains(M3Haptic.commit));
    expect(find.text('Removed Q2'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await _settle(tester);
    expect(_names(music.queue), ['Q1', 'Q2', 'Q3']);
    expect(_shown(tester).sublist(0, 3), ['Q1', 'Q2', 'Q3']);
  });

  testWidgets('three quick removals, each undone to where it was',
      (tester) async {
    final music = _Fake(picks: ['Q1', 'Q2', 'Q3', 'Q4', 'Q5']);
    await _show(tester, music);
    for (final name in ['Q2', 'Q4', 'Q1']) {
      await tester.drag(_row(name), const Offset(-300, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await _settle(tester);
    expect(_names(music.queue), ['Q3', 'Q5']);
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.text('Undo'));
      await _settle(tester);
    }
    expect(_names(music.queue), ['Q1', 'Q2', 'Q3', 'Q4', 'Q5']);
    expect(find.text('Undo'), findsNothing);
  });

  testWidgets('a station song is out at once, and undone to where it was',
      (tester) async {
    final music = full();
    await _show(tester, music);
    await _swipeAway(tester, 'A2');
    expect(_row('A2'), findsNothing);
    expect(_names(music.station), ['A1', 'A3'],
        reason: 'it must not play while the undo is offered');
    await tester.tap(find.text('Undo'));
    await _settle(tester);
    expect(_shown(tester).sublist(6), ['A1', 'A2', 'A3']);

    await _swipeAway(tester, 'A1');
    await tester.pump(const Duration(seconds: 5));
    await _settle(tester);
    expect(_names(music.station), ['A2', 'A3']);
  });

  testWidgets('an album song is removed, and undone to where it was',
      (tester) async {
    final music = full();
    await _show(tester, music);
    await _swipeAway(tester, 'C2');
    expect(_names(music.collection), ['C1', 'C3']);
    expect(find.text('Removed C2'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await _settle(tester);
    expect(_shown(tester).sublist(3, 6), ['C1', 'C2', 'C3']);
  });

  testWidgets('swiping the other way plays next', (tester) async {
    final music = full();
    await _show(tester, music);
    await tester.drag(_row('Q3'), const Offset(300, 0));
    await _settle(tester);
    expect(_names(music.queue), ['Q3', 'Q1', 'Q2']);
    await tester.drag(_row('A2'), const Offset(300, 0));
    await _settle(tester);
    expect(_names(music.queue), ['A2', 'Q3', 'Q1', 'Q2']);
    expect(_names(music.station), ['A1', 'A3']);
  });

  testWidgets('reorder maps to the right places in each section',
      (tester) async {
    final music = full();
    await _show(tester, music);
    await _dragBy(tester, 'Q1', 2);
    expect(_names(music.queue), ['Q2', 'Q3', 'Q1']);
    await _dragBy(tester, 'C3', -1);
    expect(_names(music.collection), ['C1', 'C3', 'C2']);
    await _dragBy(tester, 'A3', -2);
    expect(_names(music.station), ['A3', 'A1', 'A2']);
    expect(_shown(tester),
        ['Q2', 'Q3', 'Q1', 'C1', 'C3', 'C2', 'A3', 'A1', 'A2']);
    expect(felt, contains(M3Haptic.step));
  });

  testWidgets('a drag stays in its section', (tester) async {
    final music = full();
    await _show(tester, music);
    await _dragBy(tester, 'Q1', 7);
    expect(_names(music.queue), ['Q2', 'Q3', 'Q1']);
    expect(_names(music.collection), ['C1', 'C2', 'C3']);
  });

  testWidgets('the ends of a group stay round while a row is held',
      (tester) async {
    await _show(tester, full());
    M3RowPosition? of(String name) =>
        tester.widget<M3TrackRow>(_row(name).first).position;
    final gesture = await _lift(tester, 'Q1', 1);
    expect(of('Q2'), M3RowPosition.first);
    expect(of('Q3'), M3RowPosition.last);
    await gesture.up();
    await _settle(tester);
    expect(of('Q1'), M3RowPosition.middle);
  });

  testWidgets('a long press picks a row up too', (tester) async {
    final music = full();
    await _show(tester, music);
    final gesture =
        await tester.startGesture(tester.getCenter(find.text('Q3')));
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveBy(const Offset(0, -132));
    await _settle(tester, 20);
    await gesture.up();
    await _settle(tester);
    expect(_names(music.queue), ['Q3', 'Q1', 'Q2']);
    expect(music.played, isEmpty);
  });

  testWidgets('the first song ending under a drag does not send it astray',
      (tester) async {
    final music = _Fake(picks: ['Q1', 'Q2', 'Q3', 'Q4']);
    await _show(tester, music);
    final gesture = await _lift(tester, 'Q3', 1);
    music.change(() => music.removeFromQueue(0));
    await _settle(tester, 30);
    await gesture.moveBy(const Offset(0, 1));
    await _settle(tester, 30);
    await gesture.up();
    await _settle(tester);
    // Q3 stays under the finger, which is over the last place.
    expect(_names(music.queue), ['Q2', 'Q4', 'Q3']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the dragged song leaving the queue ends the drag',
      (tester) async {
    final music = full();
    await _show(tester, music);
    final gesture = await _lift(tester, 'Q2', 1);
    music.change(() => music.removeFromQueue(1));
    await _settle(tester, 30);
    await gesture.up();
    await _settle(tester);
    expect(_names(music.queue), ['Q1', 'Q3']);
    expect(_shown(tester).sublist(0, 2), ['Q1', 'Q3']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the autoplay switch, also with nothing queued', (tester) async {
    final music = _Fake(station: ['A1', 'A2']);
    await _show(tester, music);
    await tester.tap(find.byType(M3Switch));
    await _settle(tester);
    expect(music.autoplay, isFalse);
    expect(music.queue, isEmpty);
    expect(_row('A1'), findsNothing);
    expect(
        find.text('Off. Nothing is added after your songs.'), findsOneWidget);
    expect(find.text('Queue is empty'), findsOneWidget);

    await tester.tap(find.byType(M3Switch));
    await _settle(tester);
    expect(music.autoplay, isTrue);
    expect(find.text('Finding similar songs'), findsOneWidget);
    expect(find.text('Queue is empty'), findsNothing);
  });

  testWidgets('clear asks first', (tester) async {
    final music = full();
    await _show(tester, music);
    await tester.tap(find.text('Clear'));
    await _settle(tester);
    await tester.tap(find.text('Cancel'));
    await _settle(tester);
    expect(music.queue, hasLength(3));
    await tester.tap(find.text('Clear'));
    await _settle(tester);
    await tester.tap(find.widgetWithText(Center, 'Clear').last);
    await _settle(tester);
    expect(music.queue, isEmpty);
    expect(music.station, isEmpty);
    expect(find.text('Queue cleared'), findsOneWidget);
  });

  testWidgets('the same song twice stays two rows', (tester) async {
    final music = _Fake();
    final twin = _song('Twin');
    music
      ..addToQueue(twin)
      ..addToQueue(_song('Mid'))
      ..addToQueue(twin)
      ..addToQueue(_song('End'));
    await _show(tester, music);
    expect(_row('Twin'), findsNWidgets(2));

    await tester.drag(_row('Twin').last, const Offset(-300, 0));
    await _settle(tester);
    expect(_names(music.queue), ['Twin', 'Mid', 'End']);
    await tester.tap(find.text('Undo'));
    await _settle(tester);
    expect(_names(music.queue), ['Twin', 'Mid', 'Twin', 'End']);

    final gesture =
        await tester.startGesture(tester.getCenter(_handle('Twin').last));
    await tester.pump();
    await gesture.moveBy(const Offset(0, 20));
    await gesture.moveBy(const Offset(0, 46));
    await _settle(tester, 30);
    await gesture.up();
    await _settle(tester);
    expect(_names(music.queue), ['Twin', 'Mid', 'End', 'Twin']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('undo goes back beside the right one of two twins',
      (tester) async {
    final music = _Fake();
    final twin = _song('Twin');
    music
      ..addToQueue(twin)
      ..addToQueue(_song('Mid'))
      ..addToQueue(twin)
      ..addToQueue(_song('End'));
    await _show(tester, music);
    await _swipeAway(tester, 'End');
    await tester.tap(find.text('Undo'));
    await _settle(tester);
    expect(_names(music.queue), ['Twin', 'Mid', 'Twin', 'End']);
  });

  testWidgets('removing the first row in view closes the gap from below',
      (tester) async {
    final music = _Fake(picks: [for (var i = 1; i < 30; i++) 'Q$i']);
    await _show(tester, music, size: const Size(360, 640));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -700));
    await _settle(tester);
    ScrollPosition position() =>
        tester.state<ScrollableState>(find.byType(Scrollable).first).position;
    final at = position().pixels;
    final name =
        _shown(tester).firstWhere((n) => tester.getTopLeft(_row(n)).dy >= 0);
    music.change(() => music
        .removeFromQueue(music.queue.indexWhere((t) => t.trackName == name)));
    await _settle(tester);
    expect(position().pixels, at);
  });

  testWidgets('a row the queue gives up before the song starts still leaves',
      (tester) async {
    final music = _Fake(picks: ['Q1', 'Q2', 'Q3']);
    await _show(tester, music);
    music.change(() => music.removeFromQueue(0));
    await tester.pump();
    expect(find.byKey(const ValueKey('leaving')), findsOneWidget);
    await _settle(tester);
    expect(find.byKey(const ValueKey('leaving')), findsNothing);
  });

  testWidgets('a screen reader can scroll the list', (tester) async {
    final handle = tester.ensureSemantics();
    final music = _Fake(picks: [for (var i = 1; i < 30; i++) 'Q$i']);
    await _show(tester, music, size: const Size(360, 640));
    expect(find.semantics.byAction(SemanticsAction.scrollUp), findsAtLeast(1));
    handle.dispose();
  });

  testWidgets('a screen reader has the rows by name, with their actions',
      (tester) async {
    final handle = tester.ensureSemantics();
    final music = full();
    await _show(tester, music);

    SemanticsNode node(String name) =>
        tester.getSemantics(find.bySemanticsLabel('$name, by $name'));
    List<String> actions(String name) => [
          for (final id
              in node(name).getSemanticsData().customSemanticsActionIds ??
                  const <int>[])
            CustomSemanticsAction.getAction(id)!.label!,
        ];
    Future<void> act(String name, String label) async {
      node(name).owner!.performAction(
          node(name).id,
          SemanticsAction.customAction,
          CustomSemanticsAction.getIdentifier(
              CustomSemanticsAction(label: label)));
      await _settle(tester);
    }

    expect(actions('Q2'),
        containsAll(['Remove', 'Play next', 'Move up', 'Move down']));
    expect(actions('Q1'), isNot(contains('Move up')));
    expect(actions('C2'), contains('Remove'));

    await act('Q2', 'Move up');
    expect(_names(music.queue), ['Q2', 'Q1', 'Q3']);
    await act('Q2', 'Move down');
    expect(_names(music.queue), ['Q1', 'Q2', 'Q3']);
    await act('Q3', 'Play next');
    expect(_names(music.queue), ['Q3', 'Q1', 'Q2']);
    await act('Q1', 'Remove');
    expect(_names(music.queue), ['Q3', 'Q2']);
    await act('A1', 'Move down');
    expect(_names(music.station), ['A2', 'A1', 'A3']);
    handle.dispose();
  });

  testWidgets('empty queue with autoplay off', (tester) async {
    final music = _Fake()..autoplay = false;
    await _show(tester, music, size: const Size(360, 640));
    expect(find.text('Queue is empty'), findsOneWidget);
    expect(find.byType(M3Switch), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final rtl in [false, true]) {
    testWidgets('fits 360 by 640 with large text, rtl $rtl', (tester) async {
      final music = _Fake(
        picks: ['A very long song title that cannot possibly fit on a line'],
        collection: ['C1', 'C2'],
        station: ['A1'],
      );
      await _show(tester, music,
          size: const Size(360, 640), textScale: 1.3, rtl: rtl);
      expect(tester.takeException(), isNull);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -600));
      await _settle(tester);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('reduced motion still removes, undoes and reorders',
      (tester) async {
    final music = full();
    await _show(tester, music, reduced: true);
    await _swipeAway(tester, 'Q1');
    expect(_names(music.queue), ['Q2', 'Q3']);
    await tester.tap(find.text('Undo'));
    await _settle(tester);
    await _dragBy(tester, 'Q1', 1);
    expect(_names(music.queue), ['Q2', 'Q1', 'Q3']);
    expect(_shown(tester).sublist(0, 3), ['Q2', 'Q1', 'Q3']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('500 songs build only what is near the screen', (tester) async {
    final music = _Fake(picks: [for (var i = 0; i < 500; i++) 'S$i']);
    await _show(tester, music, size: const Size(360, 640));
    expect(tester.widgetList(find.byType(M3TrackRow)).length, lessThan(20));
    await tester.fling(
        find.byType(CustomScrollView), const Offset(0, -3000), 5000);
    await _settle(tester, 300);
    expect(tester.widgetList(find.byType(M3TrackRow)).length, lessThan(25));
  });

  testWidgets('the song moving on leaves the rows where the eye is',
      (tester) async {
    final music = _Fake(picks: [for (var i = 1; i < 30; i++) 'Q$i']);
    await _show(tester, music, size: const Size(360, 640));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -700));
    await _settle(tester);
    final name = _shown(tester)[4];
    final before = tester.getTopLeft(_row(name)).dy;
    music.change(() {
      music.now = music.queue.first;
      music.removeFromQueue(0);
    });
    await tester.pump();
    expect(tester.getTopLeft(_row(name)).dy, closeTo(before, .5));
    await _settle(tester);
    expect(tester.getTopLeft(_row(name)).dy, closeTo(before, .5));
  });

  testWidgets('at the top the rows close up on a spring, not a jump',
      (tester) async {
    final music = _Fake(picks: ['Q1', 'Q2', 'Q3']);
    await _show(tester, music);
    final before = tester.getTopLeft(_row('Q2')).dy;
    music.change(() {
      music.now = music.queue.first;
      music.removeFromQueue(0);
    });
    await tester.pump();
    expect(tester.getTopLeft(_row('Q2')).dy, closeTo(before, .5));
    // The row that became the current one is seen leaving.
    expect(find.byKey(const ValueKey('leaving')), findsOneWidget);
    await _settle(tester);
    expect(find.byKey(const ValueKey('leaving')), findsNothing);
    expect(tester.getTopLeft(_row('Q2')).dy, closeTo(before - 66, .5));
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('a downward drag at the top is left to the player',
      (tester) async {
    var pulled = 0.0;
    final music = _Fake(picks: [for (var i = 1; i < 30; i++) 'Q$i']);
    await _show(tester, music,
        size: const Size(360, 640),
        wrap: (view) => GestureDetector(
              onVerticalDragUpdate: (d) => pulled += d.delta.dy,
              child: view,
            ));
    ScrollPosition position() =>
        tester.state<ScrollableState>(find.byType(Scrollable).first).position;

    Future<void> drag(double dy) async {
      final gesture = await tester.startGesture(const Offset(180, 400));
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy(Offset(0, dy / 10));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await _settle(tester);
    }

    await drag(200);
    expect(pulled, greaterThan(100));
    expect(position().pixels, 0);

    pulled = 0;
    await drag(-300);
    expect(pulled, 0);
    expect(position().pixels, greaterThan(100));

    final at = position().pixels;
    await drag(100);
    expect(pulled, 0);
    expect(position().pixels, lessThan(at));
  });

  testWidgets('a held row scrolls the list at the end', (tester) async {
    final music = _Fake(picks: [for (var i = 1; i < 30; i++) 'Q$i']);
    await _show(tester, music, size: const Size(360, 640));
    final gesture = await tester.startGesture(tester.getCenter(_handle('Q1')));
    await tester.pump();
    await gesture.moveBy(const Offset(0, 20));
    await gesture.moveTo(const Offset(320, 635));
    await _settle(tester, 120);
    await gesture.up();
    await _settle(tester);
    expect(_names(music.queue).indexOf('Q1'), greaterThan(8));
    expect(tester.takeException(), isNull);
  });

  testWidgets('leaving the view in the middle of things is safe',
      (tester) async {
    final music = full();
    await _show(tester, music);
    await _swipeAway(tester, 'A1');
    await _lift(tester, 'Q1', 1);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(_names(music.station), ['A2', 'A3']);
    expect(tester.takeException(), isNull);
  });
}
