import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/core/navigation/root_navigator.dart';
import 'package:music_streaming_app/models/playlist.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/providers/theme_provider.dart';
import 'package:music_streaming_app/screens/liked_songs_screen.dart';
import 'package:music_streaming_app/screens/user_playlist_detail_screen.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';
import 'package:music_streaming_app/widgets/collection_options_sheet.dart';
import 'package:music_streaming_app/widgets/glass_options_sheet.dart';
import 'package:music_streaming_app/widgets/playlist/add_to_playlist_sheet.dart';
import 'package:music_streaming_app/widgets/song_sheet_plan.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Glass sheets that open another stay under it: they step back and dim, and
/// come forward again when it closes.

const _shot = ValueKey('shot');

Track _t(String id, {String artist = 'Artist'}) => Track(
      id: id,
      trackName: 'Song $id',
      artistName: artist,
      albumName: 'Record',
      albumArtUrl: '',
      previewUrl: '',
    );

class _P extends MusicProvider {
  final log = <String>[];
  int? sleep;

  @override
  int? get sleepTimerChoice => sleep;

  @override
  void setSleepTimer(int minutes) {
    log.add('sleep $minutes');
    sleep = minutes < 0 ? null : minutes;
    notifyListeners();
  }

  @override
  Future<void> downloadTracks(List<Track> tracks,
          {bool skipDownloaded = true}) async =>
      log.add('download ${tracks.length}');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _P p;
  late ThemeProvider themes;

  setUpAll(() async {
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
    p = _P();
    themes = ThemeProvider();
    await ready.future.timeout(const Duration(seconds: 20), onTimeout: () {});
    debugPrint = original;
  });

  setUp(() {
    // Looked for by the image cache once real time runs, for a screenshot.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => '.dart_tool/test_tmp');
    ModalRouteTracker.debugReset();
    p.log.clear();
    p.sleep = null;
    p.setHideMiniPlayer(false);
    for (final pl in List<Playlist>.of(p.userPlaylists)) {
      p.deletePlaylistWithUndo(pl.id);
    }
    for (final t in List<Track>.of(p.likedSongs)) {
      p.unlikeSong(t.id);
    }
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
  }

  Future<void> page(WidgetTester tester, WidgetBuilder builder,
      {Size size = const Size(400, 900),
      double textScale = 1,
      bool reduced = false}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures(disableAnimations: reduced);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<MusicProvider>.value(value: p),
        ChangeNotifierProvider<ThemeProvider>.value(value: themes),
      ],
      child: MaterialApp(
        navigatorKey: nav,
        theme: GlassTheme.build(AccentColors.peach),
        builder: (context, child) =>
            RepaintBoundary(key: _shot, child: child!),
        home: const Scaffold(body: Text('below')),
      ),
    ));
    unawaited(nav.currentState!.push(MaterialPageRoute<void>(builder: builder)));
    await settle(tester);
  }

  Future<void> opener(WidgetTester tester, void Function(BuildContext) open,
      {Size size = const Size(400, 900),
      double textScale = 1,
      bool reduced = false}) async {
    await page(
      tester,
      (_) => Scaffold(
        backgroundColor: Colors.white,
        body: Builder(
          builder: (context) => Center(
            child: TextButton(
                onPressed: () => open(context), child: const Text('open')),
          ),
        ),
      ),
      size: size,
      textScale: textScale,
      reduced: reduced,
    );
    await tester.tap(find.text('open'));
    await settle(tester);
  }

  Future<void> song(WidgetTester tester,
          {Track? track,
          Size size = const Size(400, 900),
          double textScale = 1,
          bool reduced = false}) =>
      opener(
        tester,
        (c) => GlassOptionsSheet.show(c,
            track: track ?? _t('a'), origin: SongSheetOrigin.generic),
        size: size,
        textScale: textScale,
        reduced: reduced,
      );

  Future<void> tap(WidgetTester tester, Finder what) async {
    await tester.ensureVisible(what);
    await settle(tester);
    await tester.tap(what);
    await settle(tester);
  }

  Future<void> back(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await settle(tester);
  }

  Finder sheets() => find.byType(BottomSheet);

  /// The song's name at the head of its sheet.
  Rect head(WidgetTester tester) => tester.getRect(find.text('Song a').first);

  Future<double> pixel(WidgetTester tester, Offset at) async {
    final boundary =
        tester.renderObject<RenderRepaintBoundary>(find.byKey(_shot));
    var red = 0.0;
    await tester.runAsync(() async {
      final image = await boundary.toImage();
      final data = (await image.toByteData())!;
      red = data
          .getUint8((at.dy.round() * image.width + at.dx.round()) * 4)
          .toDouble();
      image.dispose();
    });
    return red;
  }

  group('the song sheet', () {
    testWidgets('steps back under the sleep timer, and shows the choice',
        (tester) async {
      await song(tester);
      await tester.ensureVisible(find.text('Sleep Timer'));
      await settle(tester);
      // Taking a picture lets real time run, and fonts arrive: measure after.
      final page = await pixel(tester, const Offset(20, 10));
      await settle(tester);
      final rest = head(tester);
      await tap(tester, find.text('Sleep Timer'));
      expect(sheets(), findsNWidgets(2));
      expect(head(tester).width, closeTo(rest.width * (1 - 0.064), 0.5));
      expect(head(tester).top, lessThan(rest.top));
      expect(await pixel(tester, const Offset(20, 10)), closeTo(page, 1),
          reason: 'the page must not be darkened twice');

      await tap(tester, find.text('30 Minutes'));
      expect(p.log, ['sleep 30']);
      expect(sheets(), findsOneWidget);
      // Full size again; the new line on the row makes the sheet a bit taller.
      expect(head(tester).size, rest.size);
      expect(head(tester).left, rest.left);
      expect(find.text('30 min'), findsOneWidget);
      await tester.pump(const Duration(seconds: 11));
      await settle(tester);
    });

    testWidgets('follows the upper one dragged down', (tester) async {
      await song(tester);
      final rest = head(tester);
      await tap(tester, find.text('Sleep Timer'));
      final upper = tester.getRect(sheets().at(1));
      final drag =
          await tester.startGesture(upper.topCenter + const Offset(0, 30));
      await drag.moveBy(const Offset(0, 24));
      await drag.moveBy(Offset(0, upper.height / 2));
      await tester.pump();
      final top = tester.getTopLeft(find.byType(ListTile).first).dy;
      expect(top, greaterThan(upper.top + upper.height / 3));
      final showing = (900 - tester.getRect(sheets().at(1)).top) /
          tester.getRect(sheets().at(1)).height;
      // Material's sheet box does not move; the sheet inside it does.
      expect(head(tester).width,
          inExclusiveRange(rest.width * (1 - 0.064), rest.width),
          reason: '$showing');
      await drag.up();
      await settle(tester);
    });

    testWidgets('back closes one', (tester) async {
      await song(tester);
      final rest = head(tester);
      await tap(tester, find.text('Sleep Timer'));
      await back(tester);
      expect(sheets(), findsOneWidget);
      expect(head(tester), rest);
    });

    testWidgets('a double tap opens one', (tester) async {
      await song(tester);
      final row = find.text('Sleep Timer');
      await tester.ensureVisible(row);
      await settle(tester);
      await tester.tap(row);
      await tester.tap(row, warnIfMissed: false);
      await settle(tester);
      expect(sheets(), findsNWidgets(2));
      await back(tester);
      expect(sheets(), findsOneWidget);
    });

    testWidgets('with reduced motion it only dims', (tester) async {
      await song(tester, reduced: true);
      final rest = head(tester);
      await tap(tester, find.text('Sleep Timer'));
      expect(sheets(), findsNWidgets(2));
      expect(head(tester), rest);
    });

    testWidgets('closing the upper one brings a screen reader back to the row',
        (tester) async {
      final semantics = tester.ensureSemantics();
      final said = <Map<Object?, Object?>>[];
      tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<Object?>(
          SystemChannels.accessibility, (message) async {
        said.add(message! as Map<Object?, Object?>);
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<Object?>(
              SystemChannels.accessibility, null));
      await song(tester);
      await tap(tester, find.text('Sleep Timer'));
      said.clear();
      await back(tester);
      final row = tester.getSemantics(find.text('Sleep Timer')).id;
      expect([
        for (final m in said)
          if (m['type'] == 'focus') m['nodeId']
      ], [row]);
      semantics.dispose();
    });

    testWidgets('small screen, large text', (tester) async {
      await song(tester, size: const Size(360, 640), textScale: 1.3);
      await tap(tester, find.text('Sleep Timer'));
      expect(sheets(), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    });

    testWidgets('a quick action that closes late leaves the upper sheet',
        (tester) async {
      await song(tester);
      await tester.ensureVisible(find.text('Sleep Timer'));
      await settle(tester);
      await tester.tap(find.text('Add to queue'));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.text('Sleep Timer'));
      await settle(tester);
      expect(find.text('30 Minutes'), findsOneWidget);
      expect(sheets(), findsNWidgets(2));
      await tester.pump(const Duration(seconds: 11));
    });

    testWidgets('song info opens over it', (tester) async {
      await song(tester);
      await tap(tester, find.text('Song Info'));
      expect(find.byType(Dialog), findsOneWidget);
      expect(sheets(), findsOneWidget);
    });

    testWidgets('a song added to a playlist closes both', (tester) async {
      await tester.runAsync(() => p.createPlaylistWith(name: 'Mix'));
      await song(tester);
      await tap(tester, find.text('Add to a playlist...'));
      expect(sheets(), findsNWidgets(2));
      await back(tester);
      expect(sheets(), findsOneWidget);
      await tap(tester, find.text('Add to a playlist...'));
      await tap(tester, find.text('Mix'));
      await tap(tester, find.text('Add to Mix'));
      expect(sheets(), findsNothing);
      expect(find.text('Added to Mix'), findsOneWidget);
    });

    testWidgets('the artist picker opens over it', (tester) async {
      await song(tester, track: _t('a', artist: 'One & Two'));
      await tap(tester, find.text('Go to artist'));
      expect(sheets(), findsNWidgets(2));
      await back(tester);
      expect(sheets(), findsOneWidget);
    });
  });

  group('add to playlist', () {
    testWidgets('a new playlist is named over it', (tester) async {
      await opener(tester, (c) => showAddToPlaylistSheet(c, [_t('a')]));
      await tap(tester, find.text('New playlist'));
      expect(sheets(), findsNWidgets(2));
      await back(tester);
      expect(sheets(), findsOneWidget);
      await tap(tester, find.text('New playlist'));
      await tester.enterText(find.byType(TextField).first, 'Fresh');
      await settle(tester);
      await tap(tester, find.text('Save'));
      expect(p.userPlaylists.single.name, 'Fresh');
      expect(sheets(), findsNothing);
      expect(find.text('Created "Fresh"'), findsOneWidget);
    });
  });

  group('the sheet behind keeps', () {
    testWidgets('what was typed, and its size under the keyboard',
        (tester) async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() => p.createPlaylistWith(name: 'List $i'));
      }
      await opener(tester, (c) => showAddToPlaylistSheet(c, [_t('a')]));
      await tester.enterText(find.byType(TextField), 'list 3');
      await settle(tester);
      await tap(tester, find.text('New playlist'));
      final size = tester.getSize(sheets().at(0));
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await settle(tester);
      expect(tester.getSize(sheets().at(0)), size);
      tester.view.viewInsets = FakeViewPadding.zero;
      await settle(tester);
      await back(tester);
      expect(find.widgetWithText(TextField, 'list 3'), findsOneWidget);
      expect(find.text('List 1'), findsNothing);
    });
  });

  group('an album or playlist sheet', () {
    testWidgets('songs that arrive late do not close what is over it',
        (tester) async {
      final songs = Completer<List<Track>>();
      await opener(
        tester,
        (c) => showCollectionOptionsSheet(c,
            title: 'Album',
            subtitle: '',
            artworkUrl: '',
            collectionId: '',
            artistName: 'One & Two',
            loadTracks: () => songs.future),
      );
      await tester.ensureVisible(find.text('Go to artist'));
      await settle(tester);
      await tester.tap(find.text('Add to queue'));
      await tester.pump();
      await tester.tap(find.text('Go to artist'));
      await settle(tester);
      songs.complete([_t('a')]);
      await settle(tester);
      expect(sheets(), findsNWidgets(2));
      expect(find.text('One'), findsOneWidget);
    });

    testWidgets('adding to a playlist closes both', (tester) async {
      await tester.runAsync(() => p.createPlaylistWith(name: 'Mix'));
      await opener(
        tester,
        (c) => showCollectionOptionsSheet(c,
            title: 'Album',
            subtitle: '',
            artworkUrl: '',
            collectionId: '',
            loadTracks: () async => [_t('a')]),
      );
      await tap(tester, find.text('Add to a playlist...'));
      expect(sheets(), findsNWidgets(2));
      await back(tester);
      expect(sheets(), findsOneWidget);
      await tap(tester, find.text('Add to a playlist...'));
      await tap(tester, find.text('Mix'));
      await tap(tester, find.text('Add to Mix'));
      expect(sheets(), findsNothing);
    });
  });

  group('a playlist page\'s sheet', () {
    testWidgets('choosing what to download opens over it', (tester) async {
      await opener(
          tester,
          (c) => GlassPlaylistOptionsSheet.show(c,
              playlistName: 'Road', tracks: [_t('a')]));
      await tap(tester, find.text('Select to Download'));
      expect(sheets(), findsNWidgets(2));
      await back(tester);
      expect(sheets(), findsOneWidget);
      await tap(tester, find.text('Select to Download'));
      await tap(tester, find.text('Select All'));
      await tap(tester, find.text('Download 1 Tracks'));
      expect(p.log, ['download 1']);
      expect(sheets(), findsNothing);
    });
  });

  group('page menus', () {
    testWidgets('your playlist: edit and add songs open over the menu',
        (tester) async {
      late Playlist pl;
      await tester.runAsync(() async =>
          pl = (await p.createPlaylistWith(name: 'Mix', tracks: [_t('a')]))!);
      await page(tester, (_) => UserPlaylistDetailScreen(playlistId: pl.id));
      await tap(tester, find.bySemanticsLabel('More options').first);
      for (final row in ['Edit details', 'Add songs']) {
        await tap(tester, find.text(row).last);
        expect(sheets(), findsNWidgets(2), reason: row);
        await back(tester);
        expect(sheets(), findsOneWidget, reason: row);
      }
      await tap(tester, find.text('Edit details'));
      await tester.enterText(find.byType(TextField).first, 'Ours');
      await settle(tester);
      await tap(tester, find.text('Save'));
      expect(p.playlistById(pl.id)!.name, 'Ours');
      expect(sheets(), findsNothing);
    });

    testWidgets('liked songs: a sort comes back to the menu', (tester) async {
      p.toggleLike(_t('a'));
      await page(tester, (_) => const LikedSongsScreen());
      await tap(tester, find.bySemanticsLabel('More options').first);
      await tap(tester, find.text('Sort by…'));
      expect(sheets(), findsNWidgets(2));
      await tap(tester, find.text('Title').last);
      expect(sheets(), findsOneWidget);
      expect(
          find.descendant(of: sheets(), matching: find.text('Title')),
          findsOneWidget);
    });
  });
}
