import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/providers/theme_provider.dart';
import 'package:music_streaming_app/screens/search_screen.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';
import 'package:music_streaming_app/widgets/search_browse_grid.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'muzo_enhancements_test.dart' show MockMusicProvider;

/// The shell removes the search screen while a result is open. Back from it the
/// box still held the words, over the start page and dead filter chips.
class _Provider extends MockMusicProvider {
  _Provider() : super(loggedIn: true);

  final List<String> committed = [];
  String _active = '';

  @override
  String get activeSearchQuery => _active;
  @override
  SearchKind get activeSearchKind => SearchKind.videos;
  @override
  SearchPhase get searchPhase => SearchPhase.results;
  @override
  List<Track> get videoSearchResults => [
        for (var i = 0; i < 40; i++)
          Track(
            id: 'video$i',
            trackName: 'Video $i',
            artistName: 'Artist',
            albumName: '',
            albumArtUrl: '',
            previewUrl: '',
          ),
      ];

  @override
  Future<void> commitSearch(String query, SearchKind kind,
      {bool forceRefresh = false}) async {
    _active = query;
    committed.add('${kind.name}:$query');
  }

  @override
  Future<void> fetchSearchSuggestions(String query) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('back from a result, the search is where it was', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final provider = _Provider();
    final words = TextEditingController();
    addTearDown(words.dispose);
    final place = PageStorageBucket();

    Future<void> show(bool search, {PageStorageBucket? bucket}) async {
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<MusicProvider>.value(value: provider),
          ChangeNotifierProvider<ThemeProvider>(create: (_) => ThemeProvider()),
        ],
        child: MaterialApp(
          theme: GlassTheme.build(AccentColors.peach),
          home: search
              ? PageStorage(
                  bucket: bucket ?? place,
                  child: SearchScreen(embedded: true, externalController: words),
                )
              : const SizedBox(),
        ),
      ));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await show(true);
    expect(find.byType(SearchBrowseGrid), findsOneWidget);
    words.text = 'coldplay';
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.text('Videos'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Video 0'), findsOneWidget);
    await tester.drag(find.text('Video 3'), const Offset(0, -900));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Video 0'), findsNothing);
    final seen = tester
        .widgetList<Text>(find.textContaining('Video '))
        .map((t) => t.data)
        .toList();
    final searches = provider.committed.length;

    await show(false);
    await show(true);

    expect(find.byType(SearchBrowseGrid), findsNothing);
    expect(
        tester
            .widgetList<Text>(find.textContaining('Video '))
            .map((t) => t.data)
            .toList(),
        seen,
        reason: 'the same rows, at the same scroll');
    expect(provider.committed.length, searches, reason: 'nothing is asked again');

    // A search that was closed leaves nothing behind.
    await show(false);
    words.clear();
    await show(true, bucket: PageStorageBucket());
    expect(find.byType(SearchBrowseGrid), findsOneWidget);
  });
}
