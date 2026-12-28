// V4-U: when a mix hands off, the outgoing song's lyric must not be cut by a snap: the panel
// cross-fades from the picture it was showing to the incoming song's.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import 'package:music_streaming_app/models/lyrics_entry.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/screens/lyrics_screen.dart';

class _Provider extends MusicProvider {
  String id = 'aaaaaaaaaaa';
  List<LyricsEntry>? lines;

  _Provider(this.lines);

  void advance(String next, List<LyricsEntry>? nextLines) {
    id = next;
    lines = nextLines;
    notifyListeners();
  }

  @override
  Track? get currentTrack =>
      Track(id: id, trackName: 'T', artistName: 'A', albumName: 'B', previewUrl: '');
  @override
  Duration get duration => const Duration(minutes: 3);
  @override
  Duration get position => Duration.zero;
  @override
  Stream<Duration> get positionStream => const Stream<Duration>.empty();
  @override
  bool get isPlaying => true;
  @override
  bool get isLoadingLyrics => lines == null;
  @override
  List<LyricsEntry>? get currentLyrics => lines;
  @override
  bool get hasSyncedLyrics => true;
  @override
  double get playbackSpeed => 1.0;
}

List<LyricsEntry> _lines(String word) => [
      for (var i = 0; i < 4; i++) LyricsEntry(timeMs: i * 1000, endMs: (i + 1) * 1000, text: '$word $i'),
    ];

const _ghost = ValueKey<String>('lyrics-outgoing');

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  Widget tree(_Provider p, {bool reduce = false}) => ChangeNotifierProvider<MusicProvider>.value(
        value: p,
        child: MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(size: const Size(800, 600), disableAnimations: reduce),
            child: const Scaffold(
              body: LyricsScreen(isEmbedded: true, showHeader: false, showBottomScrubber: false),
            ),
          ),
        ),
      );

  testWidgets('a new song cross-fades from the outgoing lyric, then drops it', (tester) async {
    final p = _Provider(_lines('old'));
    await tester.pumpWidget(tree(p));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(_ghost), findsNothing);

    p.advance('bbbbbbbbbbb', _lines('new'));
    await tester.pump();
    expect(find.byKey(_ghost), findsOneWidget, reason: 'the outgoing picture is still there');
    await tester.pump(const Duration(milliseconds: 190));
    expect(find.byKey(_ghost), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.byKey(_ghost), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reduced motion swaps at once', (tester) async {
    final p = _Provider(_lines('old'));
    await tester.pumpWidget(tree(p, reduce: true));
    await tester.pump(const Duration(milliseconds: 100));
    p.advance('bbbbbbbbbbb', _lines('new'));
    await tester.pump();
    expect(find.byKey(_ghost), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('new words for the same song do not cross-fade', (tester) async {
    final p = _Provider(_lines('old'));
    await tester.pumpWidget(tree(p));
    await tester.pump(const Duration(milliseconds: 100));
    p.advance(p.id, _lines('other'));
    await tester.pump();
    expect(find.byKey(_ghost), findsNothing);
  });
}
