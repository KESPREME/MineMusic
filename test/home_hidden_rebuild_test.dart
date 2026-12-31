// Home under a page pushed over it.
//
// A page opened from Home (an artist, an album) goes onto the shell's nested
// navigator, and Home stays mounted underneath it. Scrolling that page minimizes
// the nav bar, and `Scaffold(extendBody: true)` hands its body the bar's height
// as `MediaQuery.padding.bottom`, so the padding moves on every frame of the bar's
// animation. Home read that padding in its screen build, which rebuilt the whole
// feed (hero, every shelf, the regex that tidies each title) several times a
// second, on a page nobody could see. The profile of an artist page scrolling
// over Home showed it as 5% of all samples and build times of 8.5-9.2 ms.
//
// `MainScreen` is too heavy to mount, so this builds the same composition: the
// scaffold with `extendBody`, the scroll listener that feeds the real
// `GlassTabBarMinimizeController`, the nested navigator and a bottom bar that
// follows the controller. Rebuilds are counted by widget type name through the
// framework's hook; Home's private widgets are matched as text.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lgw;
import 'package:provider/provider.dart';

import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/presentation/home/home_view_mode.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/screens/home_screen.dart';
import 'package:music_streaming_app/services/auth_service.dart';
import 'package:music_streaming_app/services/home/home_models.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';

import 'muzo_enhancements_test.dart' show MockMusicProvider;

String _vid(int n) => 'vid${n.toString().padLeft(8, '0')}'; // 11 chars

Track _track(int n) => Track(
      id: _vid(n),
      trackName: 'Title $n',
      artistName: 'Artist $n',
      albumName: 'Album',
      albumArtUrl: 'https://example.com/$n.jpg',
      previewUrl: '',
    );

HomeItem _item(int n) => HomeItem(
      id: _vid(n),
      videoId: _vid(n),
      title: 'Feed $n',
      subtitle: 'Feed Artist $n',
      artworkUrl: 'https://example.com/feed$n.jpg',
      contentType: HomeContentType.song,
    );

HomeSection _shelf(String title, List<int> ns) => HomeSection(
      id: 'id_$title',
      title: title,
      items: [for (final n in ns) _item(n)],
      presentation: HomePresentation.artworkRail,
    );

/// Home's provider as on a typical signed-in start: a hero, Quick picks, history
/// and two feed shelves, with a track playing so the mini pill exists.
MockMusicProvider _populated() => MockMusicProvider(loggedIn: true, playing: true)
  ..initialTrack = _track(21)
  ..setTestHomeFeed(HomeFeed(
    sections: [
      _shelf('New releases', [7, 8, 9]),
      _shelf('Trending', [1, 2, 3]),
    ],
    fetchedAt: DateTime.now(),
    source: 'ytm_home',
  ))
  ..setTestRecommendedTracks([_track(30), _track(31), _track(32)])
  ..setTestQuickPicks([_track(20), _track(21), _track(22)])
  ..setTestRecentlyPlayed([_track(10), _track(11)]);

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

const _homeWidgets = [
  'HomeScreen',
  '_HomeBody',
  '_RealHomeBody',
  '_LowerSections',
  '_FeedSection',
  '_SquareRailSection',
  '_QuickPicksSection',
  'StaggerIn',
];

/// The shell's shape: `Scaffold(extendBody)` over a nested navigator whose first
/// route is Home, a scroll listener feeding the minimize controller, and a bottom
/// bar whose height follows it (the real bar's height changes as it minimizes).
class _Shell extends StatefulWidget {
  const _Shell({required this.navKey, required this.barHeight});

  final GlobalKey<NavigatorState> navKey;

  /// The bar's height when it is not minimized; minimized it is 10 less.
  final double barHeight;

  @override
  State<_Shell> createState() => _ShellState();
}

class _ShellState extends State<_Shell> {
  final minimize = lgw.GlassTabBarMinimizeController(
    behavior: lgw.GlassBarMinimizeBehavior.onScrollDown,
  );

  @override
  void dispose() {
    minimize.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBody: true,
      backgroundColor: Colors.transparent,
      body: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          minimize.handleNotification(n);
          return false;
        },
        child: Stack(
          children: [
            Navigator(
              key: widget.navKey,
              onGenerateRoute: (settings) => MaterialPageRoute(
                settings: settings,
                builder: (_) => const IndexedStack(
                  children: [
                    TickerMode(enabled: true, child: HomeScreen()),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: ListenableBuilder(
          listenable: minimize,
          builder: (context, _) => AnimatedContainer(
            duration: const Duration(milliseconds: 250),
            height: minimize.minimized ? widget.barHeight - 10 : widget.barHeight,
          ),
        ),
      ),
    );
  }
}

Future<void> _pumpShell(
  WidgetTester tester,
  MusicProvider provider,
  GlobalKey<NavigatorState> navKey, {
  double barHeight = 62,
  Size surface = const Size(400, 900),
}) async {
  await tester.binding.setSurfaceSize(surface);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    ChangeNotifierProvider<MusicProvider>.value(
      value: provider,
      child: ChangeNotifierProvider<AuthService>.value(
        value: AuthService(),
        child: ChangeNotifierProvider<HomeViewModeStore>.value(
          value: HomeViewModeStore(),
          child: MaterialApp(
            theme: GlassTheme.build(AccentColors.peach),
            home: _Shell(navKey: navKey, barHeight: barHeight),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// An artist-page stand-in: a long vertical list under the shell's scroll
/// listener.
Future<void> _pushList(WidgetTester tester, GlobalKey<NavigatorState> navKey) async {
  navKey.currentState!.push(MaterialPageRoute<void>(
    builder: (_) => Scaffold(
      body: ListView.builder(
        key: const ValueKey('pushed_list'),
        itemCount: 200,
        itemBuilder: (_, i) => SizedBox(height: 56, child: Text('Row $i')),
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Rebuilds rebuilds;
  late GlobalKey<NavigatorState> navKey;

  setUp(() {
    rebuilds = _Rebuilds();
    navKey = GlobalKey<NavigatorState>();
  });
  tearDown(() => rebuilds.uninstall());

  String report() => {for (final n in _homeWidgets) n: rebuilds[n]}.toString();

  testWidgets('scrolling a page pushed over Home rebuilds none of Home',
      (tester) async {
    await _pumpShell(tester, _populated(), navKey);
    await _pushList(tester, navKey);
    rebuilds.install();

    // Down the list and back up: the bar minimizes, then expands again.
    final list = find.byKey(const ValueKey('pushed_list'));
    for (var i = 0; i < 6; i++) {
      await tester.drag(list, const Offset(0, -120));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pumpAndSettle();
    for (var i = 0; i < 6; i++) {
      await tester.drag(list, const Offset(0, 120));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pumpAndSettle();

    final minimizedAtSomePoint = rebuilds['AnimatedContainer'];
    expect(minimizedAtSomePoint, greaterThan(0),
        reason: 'the bar must have animated, or the test proves nothing');
    // ignore: avoid_print
    print('PUSHED PAGE SCROLL: ${report()}');
    for (final name in _homeWidgets) {
      expect(rebuilds[name], 0, reason: '$name rebuilt under the pushed page: ${report()}');
    }
  });

  testWidgets('what Home lays out against the bar still follows the bar',
      (tester) async {
    // The inset is read where it is used now, not by the screen; the space under
    // the last shelf (and so how far Home scrolls) has to move with the bar
    // exactly as it did.
    final provider = _populated();

    Future<double> extentWithBar(double barHeight) async {
      await _pumpShell(tester, provider, navKey,
          barHeight: barHeight, surface: const Size(400, 500));
      final scrollable = tester.state<ScrollableState>(
        find.descendant(
          of: find.byType(HomeScreen),
          matching: find.byType(Scrollable),
        ).first,
      );
      return scrollable.position.maxScrollExtent;
    }

    final at62 = await extentWithBar(62);
    final at72 = await extentWithBar(72);
    expect(at72 - at62, closeTo(10, 0.001));
  });
}
