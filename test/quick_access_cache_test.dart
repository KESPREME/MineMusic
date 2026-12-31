// What the Quick Access screens keep between rebuilds must never be old: each
// test changes what a list was worked out from and looks at the screen again.
// Also the four faults found on the way.

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/components/m3_chip.dart';
import 'package:music_streaming_app/m3/pages/library/m3_downloads_page.dart';
import 'package:music_streaming_app/m3/pages/library/m3_playlists_page.dart';
import 'package:music_streaming_app/m3/theme/m3_theme.dart';
import 'package:music_streaming_app/m3/tokens/m3_color.dart';
import 'package:music_streaming_app/models/bitchord_page_models.dart';
import 'package:music_streaming_app/models/playlist.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/providers/theme_provider.dart';
import 'package:music_streaming_app/screens/downloaded_songs_screen.dart';
import 'package:music_streaming_app/screens/liked_songs_screen.dart';
import 'package:music_streaming_app/screens/local_music_screen.dart';
import 'package:music_streaming_app/screens/playlist_detail_screen.dart';
import 'package:music_streaming_app/screens/user_playlist_detail_screen.dart';
import 'package:music_streaming_app/screens/user_playlist_screen.dart';
import 'package:music_streaming_app/services/downloads/download_manager.dart';
import 'package:music_streaming_app/services/listening_stats.dart';
import 'package:music_streaming_app/services/local_music_service.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';
import 'package:music_streaming_app/utils/artwork_palette_resolver.dart';
import 'package:music_streaming_app/utils/last_result.dart';
import 'package:music_streaming_app/widgets/bitchord_detail/bitchord_detail.dart';
import 'package:music_streaming_app/widgets/collection/collection_kit.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'quick_access_perf_test.dart' show Lib;

Track song(String name, {String? album, String source = 'youtube'}) => Track(
      id: 'id_$name',
      trackName: name,
      artistName: 'Artist',
      albumName: album ?? 'Album',
      previewUrl: '/music/a/$name.mp3',
      source: source,
      duration: const Duration(minutes: 3),
    );

Playlist list(String id, String name, List<Track> songs) =>
    Playlist(id: id, name: name, imageUrl: '', tracks: songs);

class _Lib extends Lib {
  PlaylistDetailData? page;

  @override
  Future<PlaylistDetailData> fetchPlaylistPageData(String browseId) async =>
      page!;
}

class _File implements File {
  _File(this.path);
  @override
  final String path;
  @override
  Future<int> length() async => 1000 * 1000;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

base class _Files extends IOOverrides {
  @override
  File createFile(String path) => _File(path);
}

/// A picture that fails when the test says so.
class _Broken extends ImageProvider<_Broken> {
  final Completer<ui.Codec> codec = Completer<ui.Codec>();

  @override
  Future<_Broken> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<_Broken>(this);

  @override
  ImageStreamCompleter loadImage(_Broken key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: codec.future, scale: 1);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Lib music;
  late ThemeProvider themes;

  setUpAll(() async {
    UserPlaylistDetailScreen.defaultUsePalette = false;
    SharedPreferences.setMockInitialValues({});
    final ready = Completer<void>();
    final original = debugPrint;
    debugPrint = (msg, {wrapWidth}) {
      if (msg != null &&
          msg.contains('Initialization complete') &&
          !ready.isCompleted) {
        ready.complete();
      }
    };
    music = _Lib();
    themes = ThemeProvider();
    await ready.future.timeout(const Duration(seconds: 20), onTimeout: () {});
    debugPrint = original;
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    music
      ..lists = []
      ..liked = []
      ..downloaded = []
      ..local = []
      ..running = []
      ..waiting = []
      ..onPhone = {}
      ..page = null;
    music.downloads.metadata.clear();
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  Future<void> pump(WidgetTester tester, Widget home, {bool m3 = false}) async {
    tester.view
      ..physicalSize = const Size(400, 900)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<MusicProvider>.value(value: music),
        ChangeNotifierProvider<ThemeProvider>.value(value: themes),
      ],
      child: MaterialApp(
        theme: m3
            ? M3Theme.build(
                scheme: schemeFromSeed(M3Color.fallbackSeed, Brightness.dark),
                black: false)
            : GlassTheme.build(AccentColors.peach),
        home: home,
      ),
    ));
    await settle(tester);
  }

  Future<void> announce(WidgetTester tester) async {
    music.announce();
    await settle(tester);
  }

  /// A download finished or was removed, as the manager records it.
  void onPhoneNow(Set<String> ids) {
    music.onPhone = ids;
    DownloadManager.libraryRevision++;
  }

  double y(WidgetTester tester, String text) =>
      tester.getTopLeft(find.text(text)).dy;

  for (final m3 in [false, true]) {
    final look = m3 ? 'Material You' : 'glass';

    testWidgets('$look Your playlists follows every change', (tester) async {
      final alpha = list('a', 'Alpha', [song('one')]);
      final mine = list('b', 'Beta', [song('two', source: 'local')]);
      music.lists = [alpha, mine];
      await pump(
          tester, m3 ? const M3PlaylistsPage() : const UserPlaylistScreen(),
          m3: m3);
      expect(find.text('Alpha'), findsOneWidget);

      // Renamed, added, removed.
      music.lists = [alpha.copyWith(name: 'Gamma'), mine];
      await announce(tester);
      expect(find.text('Gamma'), findsOneWidget);
      expect(find.text('Alpha'), findsNothing);
      music.lists = [...music.lists, list('c', 'Delta', [])];
      await announce(tester);
      expect(find.text('Delta'), findsOneWidget);
      // Reordered: equal dates fall back to the later one first.
      expect(y(tester, 'Delta') < y(tester, 'Gamma'), isTrue);
      music.lists = music.lists.reversed.toList();
      await announce(tester);
      expect(y(tester, 'Gamma') < y(tester, 'Delta'), isTrue);
      music.lists = [alpha, mine];
      await announce(tester);
      expect(find.text('Delta'), findsNothing);

      // Search.
      await tester.enterText(find.byType(EditableText).first, 'bet');
      await settle(tester);
      expect(find.text('Alpha'), findsNothing);
      await tester.enterText(find.byType(EditableText).first, '');
      await settle(tester);
      expect(find.text('Alpha'), findsOneWidget);

      // "Downloaded": files already on the phone count.
      Finder chip(String label) => m3
          ? find.widgetWithText(M3Chip, label)
          : find.descendant(
              of: find.byType(CollectionChips), matching: find.text(label));
      await tester.tap(chip('Downloaded'));
      await settle(tester);
      expect(find.text('Beta'), findsOneWidget);
      expect(find.text('Alpha'), findsNothing);

      // A download finishes, and is then removed.
      await tester.tap(chip('All'));
      await settle(tester);
      onPhoneNow({'id_one'});
      await tester.tap(chip('Downloaded'));
      await settle(tester);
      expect(find.text('Alpha'), findsOneWidget);
      await tester.tap(chip('All'));
      await settle(tester);
      onPhoneNow({});
      await tester.tap(chip('Downloaded'));
      await settle(tester);
      expect(find.text('Alpha'), findsNothing);

      // And with the filter on all along.
      onPhoneNow({'id_one'});
      await announce(tester);
      expect(find.text('Alpha'), findsOneWidget);
      onPhoneNow({});
      await announce(tester);
      expect(find.text('Alpha'), findsNothing);
    });
  }

  testWidgets('glass Liked songs: like, unlike, sort and search',
      (tester) async {
    music.liked = [song('Zed'), song('Ant')];
    await pump(tester, const LikedSongsScreen());
    expect(y(tester, 'Zed') < y(tester, 'Ant'), isTrue);

    music.liked.insert(0, song('Mid'));
    await announce(tester);
    expect(find.text('Mid'), findsOneWidget);
    music.liked.removeAt(0);
    await announce(tester);
    expect(find.text('Mid'), findsNothing);

    await tester.tap(find.text('Recently added'));
    await settle(tester);
    await tester.tap(find.text('Title'));
    await settle(tester);
    expect(y(tester, 'Ant') < y(tester, 'Zed'), isTrue);

    await tester.enterText(find.byType(EditableText).first, 'ze');
    await settle(tester);
    expect(find.text('Ant'), findsNothing);
    expect(find.text('Zed'), findsOneWidget);
  });

  testWidgets('glass Local files follows a rescan and the search',
      (tester) async {
    music.local = [song('First', source: 'local')];
    await pump(tester, const LocalMusicScreen());
    music.local = [...music.local, song('Second', source: 'local')];
    await announce(tester);
    expect(find.text('Second'), findsOneWidget);
    await tester.enterText(find.byType(EditableText).first, 'sec');
    await settle(tester);
    expect(find.text('First'), findsNothing);
  });

  testWidgets('glass playlist page: add, remove and search', (tester) async {
    final songs = [for (var i = 0; i < 9; i++) song('Song $i')];
    music.lists = [list('p', 'Mine', songs)];
    await pump(tester, const UserPlaylistDetailScreen(playlistId: 'p'));
    music.lists = [
      music.lists.first.copyWith(tracks: [song('Added'), ...songs])
    ];
    await announce(tester);
    expect(find.text('Added'), findsOneWidget);
    await tester.enterText(find.byType(EditableText).first, 'added');
    await settle(tester);
    expect(find.text('Song 0'), findsNothing);
    music.lists = [music.lists.first.copyWith(tracks: songs)];
    await announce(tester);
    expect(find.text('Added'), findsNothing);
  });

  testWidgets('Material You Downloads: removed and finished', (tester) async {
    final one = song('One'), two = song('Two');
    for (final t in [one, two]) {
      music.downloads.metadata[t.id] = {'filePath': '/dl/${t.id}.mp3'};
    }
    music.downloaded = [one, two];
    music.onPhone = {one.id, two.id};
    await IOOverrides.runWithIOOverrides(() async {
      await pump(tester, const M3DownloadsPage(), m3: true);
      expect(find.textContaining('2.0 MB'), findsOneWidget);

      music.downloaded = [one];
      onPhoneNow({one.id});
      await announce(tester);
      expect(find.text('Two'), findsNothing);
      expect(find.textContaining('1.0 MB'), findsOneWidget);

      music.running = [two];
      await announce(tester);
      music.running = [];
      music.downloaded = [one, two];
      onPhoneNow({one.id, two.id});
      await announce(tester);
      expect(find.text('Two'), findsOneWidget);
      expect(find.textContaining('2.0 MB'), findsOneWidget);
    }, _Files());
  });

  testWidgets('glass Downloaded: one finishes as the next starts',
      (tester) async {
    final old = song('Old'), done = song('Done'), next = song('Next');
    music.downloaded = [old];
    music.running = [done];
    await pump(tester, const DownloadedSongsScreen());
    music.downloaded = [old, done];
    music.running = [next];
    await announce(tester);
    expect(find.byKey(const ValueKey('dl_id_Done')), findsOneWidget);
    music.running = [];
    await announce(tester);
  });

  testWidgets('a slow palette for an older picture does not replace the newer',
      (tester) async {
    ArtworkPaletteResolver.debugClear();
    final old = _Broken();
    ArtworkPaletteResolver.debugProvider = (_) => old;
    addTearDown(() => ArtworkPaletteResolver.debugProvider = null);
    const fresh = ArtworkPalette(
      background: Color(0xFF102030),
      wash: Color(0xFF203040),
      elevated: Color(0xFF304050),
      accent: Color(0xFF80C0FF),
      onBackground: Colors.white,
      onBackgroundVariant: Colors.white70,
      divider: Colors.white24,
    );
    ArtworkPaletteResolver.putCached('https://example.com/new.jpg', fresh);
    music.page = PlaylistDetailData(
      title: 'Remote',
      curatorName: 'Someone',
      coverUrl: 'https://example.com/new.jpg',
      tracks: [song('one')],
    );
    await pump(
        tester,
        const PlaylistDetailScreen(
            playlistId: 'PLx',
            playlistName: 'Remote',
            playlistImage: 'https://example.com/old.jpg'));
    Color wash() => tester
        .widget<ArtworkWash>(find.byType(ArtworkWash))
        .backgroundColor;
    expect(wash(), fresh.background);
    old.codec.completeError(StateError('gone'));
    await settle(tester);
    expect(wash(), fresh.background);
    // The broken test picture is reported by the image cache.
    tester.takeException();
  });

  testWidgets('the selection bar reveals its glass without fading it',
      (tester) async {
    for (final visible in [false, true]) {
      await pump(
          tester,
          Scaffold(
              body: CollectionSelectionBar(
                  visible: visible,
                  actions: [SelectionAction(Icons.add, 'Queue', () {})])));
      expect(
          find.descendant(
              of: find.byType(CollectionSelectionBar),
              matching: find.byWidgetPredicate((w) =>
                  w is Opacity || w is AnimatedOpacity || w is FadeTransition)),
          findsNothing);
      final scale = tester.widget<AnimatedScale>(find.descendant(
          of: find.byType(CollectionSelectionBar),
          matching: find.byType(AnimatedScale)));
      expect(scale.scale, visible ? 1 : 0);
    }
  });

  test('a list changed in place is worked out again', () {
    final items = ['a'];
    final last = LastResult<String>();
    var runs = 0;
    String ask([List<Object?> args = const []]) => last.of(items, args, () {
          runs++;
          return items.join();
        });
    expect(ask(), 'a');
    expect(ask(), 'a');
    expect(runs, 1);
    items.add('b');
    expect(ask(), 'ab');
    items[0] = 'c';
    expect(ask(), 'cb');
    ask([1]);
    expect(runs, 4);
  });

  test('play counts and last played follow the log', () {
    var now = DateTime(2026, 6);
    final stats = ListeningStats(clock: () => now);
    void play(Track t) {
      stats.onTrackChanged(t);
      stats.onPlayingChanged(true);
      now = now.add(const Duration(minutes: 2));
      stats.onPlayingChanged(false);
    }

    play(song('a'));
    expect(stats.playCounts(), {'id_a': 1});
    final before = stats.revision;
    play(song('b'));
    expect(stats.revision, greaterThan(before));
    expect(stats.playCounts(), {'id_a': 1, 'id_b': 1});
    expect(stats.lastPlayedAt().keys, containsAll(['id_a', 'id_b']));
    stats.clear();
    expect(stats.playCounts(), isEmpty);
    expect(stats.lastPlayedAt(), isEmpty);
  });

  test('a large library sorts the same on the other isolate', () async {
    final tracks = [
      for (var i = 0; i < 1200; i++)
        Track(
          id: '$i',
          trackName: 'Name ${(i * 7919) % 100}',
          artistName: 'artist ${i % 7}',
          albumName: 'Album ${i % 11}',
          previewUrl: '/music/f${i % 13}/$i.mp3',
          source: 'local',
          duration: Duration(seconds: (i * 31) % 400),
        ),
    ];
    for (final criteria in SortCriteria.values) {
      final here = LocalMusicService.sortTracks(tracks, criteria);
      final there =
          await LocalMusicService.sortTracksInBackground(tracks, criteria);
      expect(there.map((t) => t.id), here.map((t) => t.id), reason: '$criteria');
      expect(identical(there.first, here.first), isTrue);
    }
  });
}
