import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/providers/theme_provider.dart';
import 'package:music_streaming_app/screens/search_screen.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'muzo_enhancements_test.dart' show MockMusicProvider;

/// Before anything is typed Search shows the recent searches, or one quiet line.
/// No browse tiles: the owner does not want them (PRINCIPLES P7).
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

  const hint = 'Search songs, artists and albums';

  testWidgets('with no history, one quiet line and nothing to browse',
      (tester) async {
    await _pump(tester);
    expect(find.text(hint), findsOneWidget);
    expect(find.text('Browse'), findsNothing);
    expect(find.text('Trending now'), findsNothing);
    expect(find.text('Recent Searches'), findsNothing);
    expect(tester.getBottomLeft(find.text(hint)).dy, lessThan(780 - _chrome));
    expect(tester.getCenter(find.text(hint)).dx, 180);
  });

  testWidgets('the line stays above the keyboard, at large text too',
      (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _pump(tester);
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.getBottomLeft(find.text(hint)).dy, lessThan(780 - 320));
    expect(tester.takeException(), isNull);
  });

  testWidgets('with history, just the recent searches', (tester) async {
    await _pump(tester, history: ['hozier']);
    expect(find.text('Recent Searches'), findsOneWidget);
    expect(find.text('hozier'), findsOneWidget);
    expect(find.text(hint), findsNothing);
    expect(find.text('Browse'), findsNothing);
  });

  testWidgets('clearing the history leaves the quiet line', (tester) async {
    await _pump(tester, history: ['hozier']);
    await tester.tap(find.text('Clear All'));
    await tester.pumpAndSettle();
    expect(find.text('Recent Searches'), findsNothing);
    expect(find.text(hint), findsOneWidget);
  });

  testWidgets('a recent search runs again', (tester) async {
    final provider = await _pump(tester, history: ['hozier']);
    await tester.tap(find.text('hozier'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(provider.committed, contains('songs:hozier'));
  });

  testWidgets('every tab starts on the same page', (tester) async {
    await _pump(tester);
    await tester.tap(find.text('Albums'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text(hint), findsOneWidget);
  });

  testWidgets('the last recent search scrolls clear of the chrome',
      (tester) async {
    await _pump(tester, history: [for (var i = 0; i < 10; i++) 'search $i']);
    await tester.drag(find.byType(ListView).first, const Offset(0, -2000));
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(find.text('search 9')).dy,
        lessThan(780 - _chrome));
  });
}
