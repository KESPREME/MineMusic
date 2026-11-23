// How much of Home rebuilds when the provider announces something.
//
// The provider is one big notifier, and a track start announces about six times
// (measured on the real start: at +10, +10, +11, +16, +19 and +55 ms, which a
// 120 Hz display draws as four frames). Home's body, its hero and every shelf
// under it used to rebuild on each frame, whatever had changed. They now watch
// what they read, so the numbers below are the cost of a track start, and each
// test after them pins that what Home shows still follows the provider.
//
// Counted per element, by widget type name, through the framework's own rebuild
// hook; the private names are matched as text because the tests cannot import
// them.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:music_streaming_app/models/playlist.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/presentation/home/home_view_mode.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/screens/home_screen.dart';
import 'package:music_streaming_app/services/auth_service.dart';
import 'package:music_streaming_app/services/home/home_models.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';
import 'package:music_streaming_app/widgets/home_skeleton.dart';

import 'muzo_enhancements_test.dart' show MockMusicProvider;

String vid(int n) => 'vid${n.toString().padLeft(8, '0')}'; // 11 chars

Track track(int n) => Track(
      id: vid(n),
      trackName: 'Title $n',
      artistName: 'Artist $n',
      albumName: 'Album',
      albumArtUrl: 'https://example.com/$n.jpg',
      previewUrl: '',
    );

HomeItem item(int n) => HomeItem(
      id: vid(n),
      videoId: vid(n),
      title: 'Feed $n',
      subtitle: 'Feed Artist $n',
      artworkUrl: 'https://example.com/feed$n.jpg',
      contentType: HomeContentType.song,
    );

HomeSection shelf(String title, List<int> ns) => HomeSection(
      id: 'id_$title',
      title: title,
      items: [for (final n in ns) item(n)],
      presentation: HomePresentation.artworkRail,
    );

HomeFeed feedOf(List<HomeSection> s) =>
    HomeFeed(sections: s, fetchedAt: DateTime.now(), source: 'ytm_home');

/// A provider whose every field Home reads can be changed from the test, and
/// which can announce a change to none of them.
class _Home extends MockMusicProvider {
  _Home() : super(loggedIn: true);

  bool playing = false;
  bool loading = false;
  bool exhausted = false;
  bool loadingMore = false;

  @override
  bool get isPlaying => playing;
  @override
  bool get isHomeLoading => loading;
  @override
  bool get isHomeLoadExhausted => exhausted;
  @override
  bool get isLoadingMoreHome => loadingMore;

  /// A notification that changed nothing Home shows (a palette, the lyric
  /// lookup, a queue top-up).
  void unrelated() => notifyListeners();

  void change(void Function() edit) {
    edit();
    notifyListeners();
  }
}

/// Element rebuilds by widget type name since [reset].
class _Rebuilds {
  final Map<String, int> counts = {};

  void install() {
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      final name = element.widget.runtimeType.toString();
      counts[name] = (counts[name] ?? 0) + 1;
    };
  }

  void uninstall() => debugOnRebuildDirtyWidget = null;
  void reset() => counts.clear();
  int operator [](String name) => counts[name] ?? 0;
}

Future<void> pumpHome(
  WidgetTester tester,
  MusicProvider provider,
  HomeViewModeStore modes, {
  bool settle = true,
}) async {
  await tester.binding.setSurfaceSize(const Size(400, 3200));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    ChangeNotifierProvider<MusicProvider>.value(
      value: provider,
      child: ChangeNotifierProvider<AuthService>.value(
        value: AuthService(),
        child: MaterialApp(
          theme: GlassTheme.build(AccentColors.peach),
          home: ChangeNotifierProvider<HomeViewModeStore>.value(
            value: modes,
            child: const HomeScreen(),
          ),
        ),
      ),
    ),
  );
  // A skeleton never settles (its shimmer repeats) and gives up after 12 s.
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// The skeleton's rail is `two and a bit cards` in a Row, which the debug
/// overflow check reports at any width (release clips it). Nothing to do with
/// the listening under test, so only that report is let through.
void ignoreSkeletonOverflow() {
  final original = FlutterError.onError;
  FlutterError.onError = (details) {
    if (details.exceptionAsString().contains('overflowed')) return;
    original?.call(details);
  };
  addTearDown(() => FlutterError.onError = original);
}

/// What the provider holds on a typical Home: a hero carousel, the app's own
/// Quick picks and history, and two feed shelves.
_Home _populated() => _Home()
  ..setTestHomeFeed(feedOf([
    shelf('New releases', [7, 8, 9]),
    shelf('Trending', [1, 2, 3]),
  ]))
  ..setTestRecommendedTracks([track(30), track(31), track(32)])
  ..setTestQuickPicks([track(20), track(21), track(22)])
  ..setTestRecentlyPlayed([track(10), track(11)]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Rebuilds rebuilds;
  late HomeViewModeStore modes;

  setUp(() {
    rebuilds = _Rebuilds();
    modes = HomeViewModeStore()
      ..debugSet(HomeViewSection.quickPicks, HomeSectionViewMode.list);
  });
  tearDown(() => rebuilds.uninstall());

  group('the cost of announcements Home does not show', () {
    testWidgets('a notification that changes nothing rebuilds none of the body',
        (tester) async {
      final p = _populated();
      await pumpHome(tester, p, modes);
      rebuilds.install();

      for (var i = 0; i < 4; i++) {
        p.unrelated();
        await tester.pump();
      }

      expect(rebuilds['HomeScreen'], 0);
      expect(rebuilds['_HomeBody'], 0);
      expect(rebuilds['_RealHomeBody'], 0);
      expect(rebuilds['_LowerSections'], 0);
    });

    testWidgets('a track start: the body and hero stay put, the shelves '
        'rebuild only for the playing row and the history', (tester) async {
      final p = _populated();
      await pumpHome(tester, p, modes);
      rebuilds.install();

      // The real start, as frames: three announcements in one (the track,
      // lyrics loading, a palette clear), then the palette, then the lyric,
      // then the history.
      p.change(() => p.initialTrack = track(21));
      p.unrelated();
      p.unrelated();
      await tester.pump();
      p.unrelated();
      await tester.pump();
      p.unrelated();
      await tester.pump();
      p.change(() => p.setTestRecentlyPlayed([track(21), track(10), track(11)]));
      await tester.pump();

      // ignore: avoid_print
      print('TRACK START (4 frames): HomeScreen=${rebuilds['HomeScreen']} '
          '_HomeBody=${rebuilds['_HomeBody']} '
          '_RealHomeBody=${rebuilds['_RealHomeBody']} '
          '_LowerSections=${rebuilds['_LowerSections']} '
          'HomeSectionHeader=${rebuilds['HomeSectionHeader']}');
      expect(rebuilds['HomeScreen'], 0);
      expect(rebuilds['_HomeBody'], 0);
      expect(rebuilds['_RealHomeBody'], 0, reason: 'the hero shows none of it');
      expect(rebuilds['_LowerSections'], lessThanOrEqualTo(2),
          reason: 'one frame for the playing row, one for the history');
    });
  });

  group('what Home shows still follows the provider', () {
    Color? titleColor(WidgetTester tester, String title) =>
        tester.widget<Text>(find.text(title)).style?.color;

    testWidgets('the playing row moves with the playing track', (tester) async {
      final p = _populated();
      await pumpHome(tester, p, modes);
      final primary =
          Theme.of(tester.element(find.byType(HomeScreen))).colorScheme.primary;
      expect(titleColor(tester, 'Title 20'), isNot(primary));

      p.change(() => p.initialTrack = track(20));
      await tester.pump();
      expect(titleColor(tester, 'Title 20'), primary);

      p.change(() => p.initialTrack = track(22));
      await tester.pump();
      expect(titleColor(tester, 'Title 20'), isNot(primary));
      expect(titleColor(tester, 'Title 22'), primary);
    });

    testWidgets('a new feed replaces the shelves', (tester) async {
      final p = _populated();
      await pumpHome(tester, p, modes);
      expect(find.text('New releases'), findsOneWidget);

      p.setTestHomeFeed(feedOf([
        shelf('Fresh finds', [4, 5, 6]),
        shelf('Trending', [1, 2, 3]),
      ]));
      await tester.pump();

      expect(find.text('Fresh finds'), findsOneWidget);
      expect(find.text('New releases'), findsNothing);
    });

    testWidgets('a play adds itself to Jump back in', (tester) async {
      final p = _populated();
      await pumpHome(tester, p, modes);
      expect(find.text('Title 12'), findsNothing);

      p.setTestRecentlyPlayed([track(12), track(10), track(11)]);
      await tester.pump();

      expect(find.text('Jump back in'), findsOneWidget);
      expect(find.text('Title 12'), findsOneWidget);
    });

    testWidgets('new Quick picks replace the old', (tester) async {
      final p = _populated();
      await pumpHome(tester, p, modes);
      expect(find.text('Title 20'), findsOneWidget);

      p.setTestQuickPicks([track(23), track(24), track(25)]);
      await tester.pump();

      expect(find.text('Title 23'), findsOneWidget);
      expect(find.text('Title 20'), findsNothing);
    });

    testWidgets('the hero follows the recommendations', (tester) async {
      final p = _populated();
      await pumpHome(tester, p, modes);
      expect(find.text('Title 30'), findsOneWidget);

      p.setTestRecommendedTracks([track(40), track(41), track(42)]);
      await tester.pump();

      expect(find.text('Title 40'), findsOneWidget);
      expect(find.text('Title 30'), findsNothing);
    });

    testWidgets('a playlist made appears under Your playlists', (tester) async {
      final p = _populated();
      await pumpHome(tester, p, modes);
      expect(find.text('Your playlists'), findsNothing);

      p.setTestUserPlaylists([
        Playlist(id: 'p1', name: 'Road trip', imageUrl: '', tracks: [track(10)]),
      ]);
      await tester.pump();

      expect(find.text('Your playlists'), findsOneWidget);
      expect(find.text('Road trip'), findsOneWidget);
    });

    testWidgets('the next page loading shows its placeholder', (tester) async {
      ignoreSkeletonOverflow();
      final p = _populated();
      await pumpHome(tester, p, modes);
      expect(find.byType(HomeMoreSkeleton), findsNothing);

      p.change(() => p.loadingMore = true);
      await tester.pump();

      expect(find.byType(HomeMoreSkeleton), findsOneWidget);
    });

    testWidgets('with no feed, the fallback shelves follow the provider',
        (tester) async {
      final p = _Home()..setTestRecommendedTracks([track(30), track(31), track(32)]);
      await pumpHome(tester, p, modes);
      expect(find.text('Trending now'), findsNothing);

      p.setTestTrendingTracks([track(50), track(51)]);
      await tester.pump();

      expect(find.text('Title 50'), findsOneWidget);
    });

    testWidgets('the skeleton gives way to the content when loading ends',
        (tester) async {
      ignoreSkeletonOverflow();
      final p = _populated()..loading = true;
      await pumpHome(tester, p, modes, settle: false);
      expect(find.byType(HomeSkeleton), findsOneWidget);
      expect(find.text('Jump back in'), findsNothing);

      p.change(() => p.loading = false);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(HomeSkeleton), findsNothing);
      expect(find.text('Jump back in'), findsOneWidget);
    });

    testWidgets('a load that came back empty offers a retry', (tester) async {
      ignoreSkeletonOverflow();
      final p = _Home()..loading = true;
      await pumpHome(tester, p, modes, settle: false);
      expect(find.byType(HomeSkeleton), findsOneWidget);

      p.change(() {
        p.loading = false;
        p.exhausted = true;
      });
      await tester.pump();

      expect(find.text('Try again'), findsOneWidget);
    });
  });
}
