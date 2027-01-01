// A lyric as a picture: which lines, how many, and the picture itself.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/pages/more/m3_replay_share_page.dart';
import 'package:music_streaming_app/models/lyrics_entry.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/presentation/share_card/lyric_share.dart';
import 'package:music_streaming_app/presentation/share_card/share_card.dart';
import 'package:music_streaming_app/presentation/share_card/share_card_renderer.dart';
import 'package:music_streaming_app/presentation/share_card/share_picture.dart';
import 'package:music_streaming_app/screens/replay_share_screen.dart';

const _out = String.fromEnvironment('OUT');

List<LyricsEntry> _lyrics(List<String> lines) => [
      for (final (i, l) in lines.indexed)
        LyricsEntry(timeMs: i * 1000, text: l),
    ];

final _track = Track(
  id: 'a',
  trackName: 'Slow Tide',
  artistName: 'Harbour Lights',
  albumName: 'Shore',
  albumArtUrl: '',
  previewUrl: '',
);

void main() {
  test('takes the lines from the one held, without gaps, four at most', () {
    final l = _lyrics(['one', '', 'two', 'three', ' four ', 'five']);
    expect(linesToShare(l, 0), ['one', 'two', 'three', 'four']);
    expect(linesToShare(l, 5), ['five']);
    expect(linesToShare(l, 1), isEmpty);
    expect(linesToShare(l, 9), isEmpty);
    expect(lyricPicture(_track, l, 1), isNull);
  });

  test('the words alone name the song', () {
    final p = lyricPicture(_track, _lyrics(['one', 'two']), 0)!;
    expect(p.sizes, 2);
    expect(p.text(1), 'one\n\nSlow Tide, Harbour Lights');
    expect(p.text(2), 'one\ntwo\n\nSlow Tide, Harbour Lights');
  });

  testWidgets('four long lines still fit the picture', (tester) async {
    final png = await tester.runAsync(() => renderShareCard(
        lyricShareCard(_track, [
          for (var i = 0; i < 4; i++)
            'a line that goes on rather longer than most of them ever do',
        ]),
        load: (_) async => null));
    expect(png, isNotEmpty);
    if (_out.isNotEmpty) File('$_out/lyric4.png').writeAsBytesSync(png!);
  });

  for (final m3 in [false, true]) {
    testWidgets('${m3 ? 'm3' : 'glass'}: more lines draw it again',
        (tester) async {
      final png = (await tester.runAsync(() => renderShareCard(
          const ShareCard(
              blocks: [ShareText('x', ShareType.body)], size: Size(90, 160)),
          load: (_) async => null)))!;
      final drawn = <int>[];
      final picture = SharePicture(
        name: 'lyrics',
        description: 'picture',
        sizes: 3,
        text: (n) => '$n',
        render: (n) async {
          drawn.add(n);
          return Uint8List.fromList(png);
        },
      );
      tester.view
        ..physicalSize = const Size(360, 720)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
          home: m3 ? M3SharePicturePage(picture) : SharePictureScreen(picture)));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('3 lines'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(drawn, [1, 3]);
      expect(find.byType(Image), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
