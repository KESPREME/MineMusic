import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/playlist.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/providers/theme_provider.dart';
import 'package:music_streaming_app/services/innertube/library_playlists_parser.dart';
import 'package:music_streaming_app/screens/liked_songs_screen.dart';
import 'package:music_streaming_app/screens/recently_played_screen.dart';
import 'package:music_streaming_app/screens/user_playlist_detail_screen.dart';
import 'package:music_streaming_app/screens/user_playlist_screen.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';
import 'package:music_streaming_app/widgets/collection/collection_kit.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Device bug: a toast with Undo or Open never went away. Newer Flutter keeps a
/// snack bar with an action until it is tapped, and the stuck one covered the
/// playlist rows under it, so tapping a playlist hit the toast. It now leaves
/// after five seconds, and its Undo works even when the page that showed it has
/// gone.
Track _t(String id) => Track(
      id: id,
      trackName: 'Song $id',
      artistName: 'Artist',
      albumName: 'Album',
      albumArtUrl: '',
      previewUrl: '',
    );

/// The real provider, with one playlist in the YouTube Music library.
class _P extends MusicProvider {
  static const fromYouTube = YouTubeLibraryPlaylist(
    browseId: 'VLPLgym',
    title: 'Gym',
    subtitle: 'Playlist · 2 songs',
    thumbnailUrl: '',
  );

  @override
  List<YouTubeLibraryPlaylist> get youtubeLibraryPlaylists => const [fromYouTube];

  @override
  YouTubeLibraryStatus get youtubeLibraryStatus => YouTubeLibraryStatus.ready;

  @override
  Future<void> loadYouTubeLibraryPlaylists({bool force = false}) async {}

  @override
  Future<Playlist?> saveYouTubePlaylistCopy(YouTubeLibraryPlaylist yt) =>
      createPlaylistWith(name: yt.title, tracks: [_t('g1'), _t('g2')]);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late MusicProvider p;
  final theme = ThemeProvider();

  setUpAll(() async {
    UserPlaylistDetailScreen.defaultUsePalette = false;
    SharedPreferences.setMockInitialValues({});
    final ready = Completer<void>();
    final original = debugPrint;
    debugPrint = (msg, {wrapWidth}) {
      if (msg != null && msg.contains('Initialization complete') && !ready.isCompleted) ready.complete();
    };
    p = _P();
    await ready.future.timeout(const Duration(seconds: 20), onTimeout: () {});
    debugPrint = original;
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    for (final pl in List<Playlist>.of(p.userPlaylists)) {
      p.deletePlaylistWithUndo(pl.id);
    }
    for (final t in List<Track>.of(p.likedSongs)) {
      p.unlikeSong(t.id);
    }
    p.removeRecentlyPlayed(p.recentlyPlayed.map((t) => t.id).toList());
  });

  Future<Playlist> seed(String name, [List<String> ids = const []]) async =>
      (await p.createPlaylistWith(name: name, tracks: [for (final i in ids) _t(i)]))!;

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> pump(WidgetTester tester, Widget home, {bool accessible = false}) async {
    tester.view.devicePixelRatio = 3.0;
    tester.view.physicalSize = const Size(1236, 4200);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<MusicProvider>.value(value: p),
        ChangeNotifierProvider<ThemeProvider>.value(value: theme),
      ],
      child: MaterialApp(
        theme: GlassTheme.build(AccentColors.peach),
        builder: (c, child) => MediaQuery(
          data: MediaQuery.of(c).copyWith(accessibleNavigation: accessible),
          child: child!,
        ),
        home: home,
      ),
    ));
    await settle(tester);
  }

  /// Opens [page] over a home page that keeps running under it.
  Future<void> pushOverHome(WidgetTester tester, Widget page) async {
    await pump(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page)),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await settle(tester);
  }

  Future<void> leave(WidgetTester tester) async {
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await settle(tester);
    expect(find.text('open'), findsOneWidget);
  }

  group('a toast with a button', () {
    Future<void> show(WidgetTester tester, {bool accessible = false}) async {
      await pump(
        tester,
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showCollectionToast(
                context,
                'Removed',
                action: SnackBarAction(label: 'Undo', onPressed: () {}),
              ),
              child: const Text('show'),
            ),
          ),
        ),
        accessible: accessible,
      );
      await tester.tap(find.text('show'));
      await settle(tester);
      expect(find.text('Undo'), findsOneWidget);
    }

    testWidgets('stays long enough to use, then leaves on its own', (tester) async {
      await show(tester);
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('Undo'), findsOneWidget, reason: 'still time to tap it');
      await tester.pump(const Duration(seconds: 3));
      await settle(tester);
      expect(find.text('Undo'), findsNothing);
    });

    testWidgets('leaves for a screen reader user too', (tester) async {
      await show(tester, accessible: true);
      await tester.pump(const Duration(seconds: 6));
      await settle(tester);
      expect(find.text('Undo'), findsNothing);
    });
  });

  testWidgets('deleting a playlist from its page: the toast leaves after five seconds', (tester) async {
    final pl = await seed('Mine', ['a', 'b']);
    await pushOverHome(tester, UserPlaylistDetailScreen(playlistId: pl.id));
    await tester.tap(find.bySemanticsLabel('More options').first);
    await settle(tester);
    await tester.tap(find.text('Delete playlist'));
    await settle(tester);
    expect(find.text('open'), findsOneWidget, reason: 'left the deleted page');
    expect(find.text('Deleted "Mine"'), findsOneWidget);

    await tester.pump(const Duration(seconds: 6));
    await settle(tester);

    expect(find.text('Deleted "Mine"'), findsNothing);
    expect(find.text('Undo'), findsNothing);
  });

  testWidgets('Open on a saved copy works after the page that saved it is gone', (tester) async {
    await pushOverHome(tester, const UserPlaylistScreen());
    await tester.longPress(find.text('Gym'));
    await settle(tester);
    await tester.tap(find.text('Save a copy to your playlists'));
    await settle(tester);
    await leave(tester);

    await tester.tap(find.text('Open'));
    await settle(tester);

    expect(tester.takeException(), isNull);
    expect(find.byType(UserPlaylistDetailScreen), findsOneWidget);
  });

  group('Undo after the page that showed it is gone', () {
    Future<void> undo(WidgetTester tester) async {
      await tester.tap(find.text('Undo'));
      await settle(tester);
    }

    testWidgets('a deleted playlist comes back', (tester) async {
      final pl = await seed('Mine', ['a']);
      await pushOverHome(tester, const UserPlaylistScreen());
      await tester.drag(find.text('Mine'), const Offset(-400, 0));
      await settle(tester);
      expect(p.playlistById(pl.id), isNull);
      await leave(tester);

      await undo(tester);

      expect(p.playlistById(pl.id)?.name, 'Mine');
    });

    testWidgets('songs removed from a playlist come back', (tester) async {
      final pl = await seed('Mine', ['a', 'b', 'c']);
      await pushOverHome(tester, UserPlaylistDetailScreen(playlistId: pl.id));
      await tester.drag(find.text('Song b'), const Offset(-400, 0));
      await settle(tester);
      expect(p.playlistById(pl.id)!.tracks.map((t) => t.id), ['a', 'c']);
      await leave(tester);

      await undo(tester);

      expect(p.playlistById(pl.id)!.tracks.map((t) => t.id), ['a', 'b', 'c']);
    });

    testWidgets('a song removed from Liked Songs comes back', (tester) async {
      p.likeSong(_t('a'));
      p.likeSong(_t('b'));
      await pushOverHome(tester, const LikedSongsScreen());
      await tester.drag(find.text('Song a'), const Offset(-400, 0));
      await settle(tester);
      expect(p.isSongLiked('a'), isFalse);
      await leave(tester);

      await undo(tester);

      expect(p.isSongLiked('a'), isTrue);
    });

    testWidgets('a song removed from History comes back', (tester) async {
      p.restoreRecentlyPlayed([RemovedPlaylistTrack(index: 0, track: _t('a'))]);
      await pushOverHome(tester, const RecentlyPlayedScreen());
      await tester.drag(find.text('Song a'), const Offset(-400, 0));
      await settle(tester);
      expect(p.recentlyPlayed, isEmpty);
      await leave(tester);

      await undo(tester);

      expect(p.recentlyPlayed.map((t) => t.id), ['a']);
    });
  });
}
