import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/providers/theme_provider.dart';
import 'package:music_streaming_app/screens/search_screen.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';
import 'package:music_streaming_app/widgets/search_browse_grid.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'muzo_enhancements_test.dart' show MockMusicProvider;

/// Before anything is typed Search offers places to go instead of one grey line:
/// recent searches when there are some, then browse tiles.
class _Recording extends MockMusicProvider {
  _Recording() : super(loggedIn: true);

  final List<String> committed = [];

  @override
  Future<void> commitSearch(String query, SearchKind kind,
      {bool forceRefresh = false}) async {
    committed.add('${kind.name}:$query');
  }

  @override
  Future<void> fetchSearchSuggestions(String query) async {}
}

const double _chrome = 140;

Future<_Recording> _pump(WidgetTester tester, {List<String>? history}) async {
  SharedPreferences.setMockInitialValues(
      history == null ? {} : {'recent_searches': history});
  tester.view.physicalSize = const Size(360, 780);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final provider = _Recording();
  await tester.pumpWidget(MultiProvider(
    providers: [
      ChangeNotifierProvider<MusicProvider>.value(value: provider),
      ChangeNotifierProvider<ThemeProvider>(create: (_) => ThemeProvider()),
    ],
    child: MaterialApp(
      theme: GlassTheme.build(AccentColors.peach),
      // The shell's chrome arrives as bottom padding.
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(padding: const EdgeInsets.only(bottom: _chrome)),
        child: child!,
      ),
      home: const SearchScreen(embedded: true),
    ),
  ));
  await tester.pump(const Duration(milliseconds: 400));
  return provider;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('with no history there is somewhere to go', (tester) async {
    await _pump(tester);
    expect(find.text('Browse'), findsOneWidget);
    expect(find.text('Trending now'), findsOneWidget);
    expect(find.text('Top artists'), findsOneWidget);
    expect(find.text('Recent Searches'), findsNothing);
  });

  testWidgets('recent searches sit above the tiles', (tester) async {
    await _pump(tester, history: ['hozier']);
    expect(tester.getTopLeft(find.text('Recent Searches')).dy,
        lessThan(tester.getTopLeft(find.text('Browse')).dy));
    expect(find.text('hozier'), findsOneWidget);
  });

  testWidgets('a genre tile runs that search', (tester) async {
    final provider = await _pump(tester);
    await tester.tap(find.text('Pop'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(provider.committed, contains('songs:${SearchBrowseGrid.queryFor('Pop')}'));
  });

  testWidgets('every tab starts on the same page', (tester) async {
    await _pump(tester);
    await tester.tap(find.text('Albums'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Trending now'), findsOneWidget);
  });

  testWidgets('the last tile scrolls clear of the chrome', (tester) async {
    await _pump(tester);
    await tester.scrollUntilVisible(find.text('Reggae'), 300,
        scrollable: find
            .descendant(
                of: find.byType(ListView), matching: find.byType(Scrollable))
            .first);
    await tester.drag(find.byType(ListView).first, const Offset(0, -2000));
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(find.text('Reggae')).dy,
        lessThan(780 - _chrome));
  });
}
