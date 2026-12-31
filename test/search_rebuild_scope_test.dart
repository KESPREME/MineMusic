// How much of Search rebuilds when the provider announces something.
//
// The results list and the header both listened to the whole provider, so while
// the search overlay was open every announcement (about six per track start, and
// one per suggestion fetched while typing) rebuilt the header and every visible
// result row. They now select what they read. The numbers are the cost of the
// same scripted track start Home is measured with (see
// `home_rebuild_scope_test.dart`); the tests after them pin that what Search
// shows still follows the provider.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:palette_generator/palette_generator.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/providers/theme_provider.dart';
import 'package:music_streaming_app/screens/search_screen.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';
import 'package:music_streaming_app/utils/color_utils.dart';
import 'package:music_streaming_app/widgets/search_glass_pills.dart';
import 'package:music_streaming_app/widgets/search_result_row.dart';

import 'muzo_enhancements_test.dart' show MockMusicProvider;

String vid(int n) => 'vid${n.toString().padLeft(8, '0')}'; // 11 chars

Track track(int n) => Track(
      id: vid(n),
      trackName: 'Title $n',
      artistName: 'Artist $n',
      albumName: 'Album',
      albumArtUrl: '',
      previewUrl: '',
    );

/// A provider whose every field Search's results and header read can be changed
/// from the test, and which can announce a change to none of them.
class _Search extends MockMusicProvider {
  _Search() : super(loggedIn: true);

  bool playing = false;
  List<Track> results = [for (var i = 1; i <= 8; i++) track(i)];
  SearchPhase phase = SearchPhase.results;
  String query = 'tame';
  String? error;
  PaletteGenerator? palette;

  @override
  bool get isPlaying => playing;
  @override
  List<Track> get searchedTracks => results;
  @override
  SearchPhase get searchPhase => phase;
  @override
  String get activeSearchQuery => query;
  @override
  String? get errorMessage => error;
  @override
  PaletteGenerator? get paletteGenerator => palette;

  /// A notification that changed nothing Search shows (a lyric lookup, a queue
  /// top-up, a download's progress).
  void unrelated() => notifyListeners();

  void change(void Function() edit) {
    edit();
    notifyListeners();
  }
}

/// Element rebuilds by widget type name since [install].
class _Rebuilds {
  final Map<String, int> counts = {};

  void install() {
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      final name = element.widget.runtimeType.toString();
      counts[name] = (counts[name] ?? 0) + 1;
    };
  }

  void uninstall() => debugOnRebuildDirtyWidget = null;
  int operator [](String name) => counts[name] ?? 0;
}

Future<void> pumpSearch(WidgetTester tester, MusicProvider p) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(1200, 2600);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MultiProvider(
    providers: [
      ChangeNotifierProvider<MusicProvider>.value(value: p),
      ChangeNotifierProvider<ThemeProvider>(create: (_) => ThemeProvider()),
    ],
    child: MaterialApp(
      theme: GlassTheme.build(AccentColors.peach),
      home: const SearchScreen(embedded: true),
    ),
  ));
  await settle(tester);
}

/// Past the staged entrance of the rows (each waits for its turn).
Future<void> settle(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 600));
}

/// The row's key is on its staging wrapper, so look under it.
bool rowPlaying(WidgetTester tester, int n) => tester
    .widget<SearchResultRow>(find.descendant(
      of: find.byKey(ValueKey(vid(n))),
      matching: find.byType(SearchResultRow),
    ))
    .isPlaying;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Rebuilds rebuilds;
  setUp(() => rebuilds = _Rebuilds());
  tearDown(() => rebuilds.uninstall());

  group('the cost of announcements Search does not show', () {
    testWidgets('a notification that changes nothing rebuilds neither the '
        'header nor the results', (tester) async {
      final p = _Search();
      await pumpSearch(tester, p);
      rebuilds.install();

      for (var i = 0; i < 4; i++) {
        p.unrelated();
        await tester.pump();
      }

      expect(rebuilds['SearchScopeSegmented'], 0);
      expect(rebuilds['SearchResultRow'], 0);
    });

    testWidgets('a track start: only the playing row and the history change',
        (tester) async {
      final p = _Search();
      await pumpSearch(tester, p);
      rebuilds.install();

      // The same four frames as Home's scripted start: the track with two more
      // announcements, then one each for the palette, the lyric and the history.
      p.change(() => p.initialTrack = track(3));
      p.unrelated();
      p.unrelated();
      await tester.pump();
      p.unrelated();
      await tester.pump();
      p.unrelated();
      await tester.pump();
      p.unrelated();
      await tester.pump();

      // ignore: avoid_print
      print('TRACK START (4 frames): SearchScreen=${rebuilds['SearchScreen']} '
          'Consumer<MusicProvider>=${rebuilds['Consumer<MusicProvider>']} '
          'SearchScopeSegmented=${rebuilds['SearchScopeSegmented']} '
          'SearchResultRow=${rebuilds['SearchResultRow']}');
      expect(rebuilds['SearchScreen'], 0);
      expect(rebuilds['SearchScopeSegmented'], 0, reason: 'the header shows only the accent');
      expect(rebuilds['SearchResultRow'], lessThanOrEqualTo(8),
          reason: 'one frame, for the row that is now playing, at most each row');
    });
  });

  group('what Search shows still follows the provider', () {
    testWidgets('the playing row moves with the playing track', (tester) async {
      final p = _Search();
      await pumpSearch(tester, p);
      expect(rowPlaying(tester, 3), isFalse);

      p.change(() {
        p.initialTrack = track(3);
        p.playing = true;
      });
      await settle(tester);
      expect(rowPlaying(tester, 3), isTrue);

      p.change(() => p.initialTrack = track(5));
      await settle(tester);
      expect(rowPlaying(tester, 3), isFalse);
      expect(rowPlaying(tester, 5), isTrue);
    });

    testWidgets('pausing clears the playing mark', (tester) async {
      final p = _Search()
        ..initialTrack = track(2)
        ..playing = true;
      await pumpSearch(tester, p);
      expect(rowPlaying(tester, 2), isTrue);

      p.change(() => p.playing = false);
      await settle(tester);

      expect(rowPlaying(tester, 2), isFalse);
    });

    testWidgets('new results replace the old', (tester) async {
      final p = _Search();
      await pumpSearch(tester, p);
      expect(find.text('Title 1'), findsOneWidget);

      p.change(() => p.results = [track(21), track(22)]);
      await settle(tester);

      expect(find.text('Title 21'), findsOneWidget);
      expect(find.text('Title 1'), findsNothing);
    });

    testWidgets('a search with no results says so, with the query',
        (tester) async {
      final p = _Search();
      await pumpSearch(tester, p);

      p.change(() {
        p.results = [];
        p.phase = SearchPhase.empty;
        p.query = 'zzz';
      });
      await settle(tester);

      expect(find.text('No results for "zzz"'), findsOneWidget);
    });

    testWidgets('a failed search says so', (tester) async {
      final p = _Search();
      await pumpSearch(tester, p);

      p.change(() {
        p.results = [];
        p.phase = SearchPhase.error;
        p.error = 'No connection.';
      });
      await settle(tester);

      expect(find.text("Couldn't complete the search"), findsOneWidget);
    });

    testWidgets('the header\'s accent follows the palette', (tester) async {
      final p = _Search();
      await pumpSearch(tester, p);
      Color accent() =>
          tester.widget<SearchScopeSegmented>(find.byType(SearchScopeSegmented)).accent;
      final before = accent();

      final palette = PaletteGenerator.fromColors([
        PaletteColor(const Color(0xFF2266DD), 100),
      ]);
      p.change(() => p.palette = palette);
      await settle(tester);

      expect(accent(), ColorUtils.getVibrantAccent(palette, before));
      expect(accent(), isNot(before));
    });
  });}
