import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/pages/home/m3_recents_page.dart';
import 'package:music_streaming_app/models/playlist.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/screens/recently_played_screen.dart'
    show kHistoryContextId;
import 'package:shared_preferences/shared_preferences.dart';

import 'pages_fake.dart';

/// The real history, with playing and saving written down.
class _Recents extends MusicProvider {
  final List<(String, List<String>, String?)> played = [];
  String? saved;

  @override
  Future<void> playTrack(Track track,
      {String? playlistId,
      List<Track>? playlistTracks,
      bool setContext = true,
      bool clearQueue = true,
      bool prefetchMetadata = true,
      bool recordHistory = true,
      bool byListener = true}) async {
    played.add((
      track.trackName,
      [for (final t in playlistTracks ?? const <Track>[]) t.trackName],
      playlistId
    ));
  }

  @override
  Future<Playlist?> createPlaylistWith(
      {required String name,
      List<Track>? tracks,
      String? imageUrl,
      String? description}) async {
    saved = '$name ${tracks?.length}';
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  late _Recents music;

  setUpAll(() => music = _Recents());

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    music.debugSetRecentlyPlayed([song(1), song(2), song(3)]);
    music.played.clear();
    music.saved = null;
  });

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
  }

  Future<void> pump(WidgetTester tester,
      {Size size = const Size(400, 900),
      double textScale = 1,
      bool rtl = false}) async {
    await pumpPage(tester, music, const M3RecentsPage(),
        size: size, textScale: textScale, rtl: rtl);
    await settle(tester);
  }

  List<String> names() => [for (final t in music.recentlyPlayed) t.trackName];

  testWidgets('empty history invites to find music', (tester) async {
    music.debugSetRecentlyPlayed(const []);
    await pump(tester);
    expect(find.text('Nothing played yet'), findsOneWidget);
    await tester.tap(find.text('Find music'));
    expect(music.requestedTab, 1);
  });

  testWidgets('a tap plays on through History', (tester) async {
    await pump(tester);
    expect(find.text('3 songs'), findsOneWidget);
    expect(find.text('Earlier'), findsOneWidget);
    await tester.tap(find.text('Title 2'));
    await settle(tester);
    expect(music.played.single.$1, 'Title 2');
    expect(music.played.single.$2, ['Title 1', 'Title 2', 'Title 3']);
    expect(music.played.single.$3, kHistoryContextId);
  });

  testWidgets('search narrows what plays', (tester) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField), 'artist 3');
    await settle(tester);
    expect(find.text('1 of 3 songs'), findsOneWidget);
    expect(find.text('Title 1'), findsNothing);
    await tester.tap(find.text('Play'));
    await settle(tester);
    expect(music.played.single.$2, ['Title 3']);

    await tester.enterText(find.byType(TextField), 'nothing like it');
    await settle(tester);
    expect(find.text('No songs match'), findsOneWidget);
  });

  testWidgets('a swipe removes, and Undo puts it back in place',
      (tester) async {
    await pump(tester);
    await tester.drag(find.text('Title 2'), const Offset(-380, 0));
    await tester.pumpAndSettle();
    expect(names(), ['Title 1', 'Title 3']);
    expect(find.text('Title 2'), findsNothing);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(names(), ['Title 1', 'Title 2', 'Title 3']);
    expect(find.text('Title 2'), findsOneWidget);
  });

  testWidgets('Clear history empties it, and Undo brings it back',
      (tester) async {
    await pump(tester);
    await tester.tap(find.bySemanticsLabel('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear history'));
    await tester.pumpAndSettle();
    expect(names(), isEmpty);
    expect(find.text('History cleared'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(names(), hasLength(3));
  });

  testWidgets('the shown songs can be saved as a playlist', (tester) async {
    await pump(tester);
    await tester.tap(find.bySemanticsLabel('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save as playlist'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, ' Late ');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(music.saved, 'Late 3');
  });

  testWidgets('a hold picks songs out; back stops picking', (tester) async {
    await pump(tester);
    await tester.longPress(find.text('Title 1'));
    await settle(tester);
    await tester.tap(find.text('Title 3'));
    await settle(tester);
    expect(find.text('2 selected'), findsWidgets);
    await tester.tap(find.bySemanticsLabel('Remove'));
    await tester.pumpAndSettle();
    expect(names(), ['Title 2']);

    await tester.longPress(find.text('Title 2'));
    await settle(tester);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.text('1 selected'), findsNothing);
    expect(find.text('History'), findsWidgets);
  });

  testWidgets('fits a small phone, larger text, right to left',
      (tester) async {
    await pump(tester,
        size: const Size(360, 640), textScale: 1.3, rtl: true);
    await tester.longPress(find.text('Title 1'));
    await settle(tester);
    expect(tester.takeException(), isNull);
  });
}
