// Material You's search and the pages opened over it, in the real shell.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/core/navigation/root_navigator.dart';
import 'package:music_streaming_app/m3/components/m3_search_field.dart';
import 'package:music_streaming_app/m3/pages/search/m3_search_page.dart';
import 'package:music_streaming_app/m3/theme/m3_theme.dart';
import 'package:music_streaming_app/m3/tokens/m3_color.dart';
import 'package:music_streaming_app/main.dart' show MainScreen;
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/providers/theme_provider.dart';
import 'package:music_streaming_app/services/auth_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../muzo_enhancements_test.dart' show MockMusicProvider;
import 'm3_screens_host.dart' show settle;

class _Music extends MockMusicProvider {
  String words = '';
  SearchPhase phase = SearchPhase.idle;
  final List<Track> results = [
    for (var i = 0; i < 30; i++)
      Track(
          id: 'vid${i.toString().padLeft(8, '0')}',
          trackName: 'Result $i',
          artistName: 'Artist $i',
          albumName: 'Album',
          previewUrl: ''),
  ];

  @override
  List<Track> get searchedTracks => words.isEmpty ? const [] : results;
  @override
  SearchPhase get searchPhase => phase;
  @override
  SearchKind get activeSearchKind => SearchKind.songs;
  @override
  String get activeSearchQuery => words;
  @override
  Future<void> commitSearch(String query, SearchKind kind,
      {bool forceRefresh = false}) async {
    words = query;
    phase = SearchPhase.results;
    notifyListeners();
  }

  @override
  void clearSearchResults() {
    words = '';
    phase = SearchPhase.idle;
    notifyListeners();
  }

  @override
  Future<void> fetchSearchSuggestions(String query) async {}
  @override
  void rememberSearchQuery(String raw) {}
  @override
  Future<void> loadYouTubeLibraryPlaylists({bool force = false}) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Music music;
  late ThemeProvider themes;
  late AuthService auth;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues(
        {'app_theme_mode': AppThemeMode.materialYou.index});
    final ready = Completer<void>();
    final original = debugPrint;
    debugPrint = (message, {wrapWidth}) {
      if (message != null &&
          message.contains('Initialization complete') &&
          !ready.isCompleted) {
        ready.complete();
      }
    };
    music = _Music();
    themes = ThemeProvider();
    auth = AuthService();
    await themes.initialize();
    await ready.future
        .timeout(const Duration(seconds: 20), onTimeout: () {});
    debugPrint = original;
  });

  setUp(() {
    ShellPageTracker.debugReset();
    ModalRouteTracker.debugReset();
    music.clearSearchResults();
  });

  Future<void> show(WidgetTester tester) async {
    tester.view
      ..physicalSize = const Size(400, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<MusicProvider>.value(value: music),
        ChangeNotifierProvider<ThemeProvider>.value(value: themes),
        ChangeNotifierProvider<AuthService>.value(value: auth),
      ],
      child: MaterialApp(
        navigatorKey: rootNavigatorKey,
        theme: M3Theme.build(
            scheme: schemeFromSeed(M3Color.fallbackSeed, Brightness.dark),
            black: false),
        home: const MainScreen(),
      ),
    ));
    await settle(tester);
  }

  Finder field() => find.descendant(
      of: find.byType(M3SearchField), matching: find.byType(TextField));

  Future<void> search(WidgetTester tester) async {
    await tester.tap(find.bySemanticsLabel('Search').last);
    await settle(tester);
    await tester.enterText(field(), 'song');
    await tester.pump(const Duration(milliseconds: 600));
    await settle(tester);
  }

  Finder results() => find.descendant(
      of: find.byType(M3SearchPage),
      matching: find.byWidgetPredicate((w) =>
          w is CustomScrollView && w.scrollDirection == Axis.vertical));

  double offset(WidgetTester tester) => tester
      .state<ScrollableState>(find
          .descendant(of: results(), matching: find.byType(Scrollable))
          .first)
      .position
      .pixels;

  /// As the player does it, from "Go to album" and the like.
  Future<void> openFromOutside(WidgetTester tester) async {
    mainNavigatorKey.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('Album page'))));
    await settle(tester);
  }

  Future<void> back(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await settle(tester);
  }

  testWidgets('a page opened by anyone is over search; back returns to it',
      (tester) async {
    await show(tester);
    await search(tester);
    await tester.drag(results(), const Offset(0, -300));
    await settle(tester);
    final scrolled = offset(tester);
    expect(scrolled, greaterThan(100));
    final screen = tester.state(find.byType(M3SearchPage));

    await openFromOutside(tester);
    expect(find.text('Album page').hitTestable(), findsOneWidget);
    expect(find.byType(M3SearchPage).hitTestable(), findsNothing);

    await back(tester);
    expect(find.text('Album page'), findsNothing);
    expect(find.byType(M3SearchPage).hitTestable(), findsOneWidget);
    expect(tester.state(find.byType(M3SearchPage)), same(screen));
    expect(tester.widget<TextField>(field()).controller!.text, 'song');
    expect(offset(tester), scrolled);

    await back(tester);
    expect(find.byType(M3SearchPage), findsNothing);
  });

  testWidgets('the back button of the field leaves search', (tester) async {
    await show(tester);
    await search(tester);
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.tap(find.byTooltip('Back').evaluate().isEmpty
        ? find.bySemanticsLabel('Back')
        : find.byTooltip('Back'));
    await settle(tester);
    expect(find.byType(M3SearchPage), findsNothing);
  });

  testWidgets('a tab leaves search and the page over it', (tester) async {
    await show(tester);
    await search(tester);
    await openFromOutside(tester);
    await tester.tap(find.text('Library').last);
    await settle(tester);
    expect(find.text('Album page'), findsNothing);
    expect(find.byType(M3SearchPage), findsNothing);
  });

  testWidgets('search opened again from a page over search comes over it',
      (tester) async {
    await show(tester);
    await search(tester);
    await openFromOutside(tester);
    await tester.tap(find.bySemanticsLabel('Search').last);
    await settle(tester);
    expect(find.byType(M3SearchPage).hitTestable(), findsOneWidget);
    await openFromOutside(tester);
    expect(find.text('Album page').hitTestable(), findsOneWidget);
  });

  testWidgets('a result opened from search is over it too', (tester) async {
    await show(tester);
    await search(tester);
    tester.widget<M3SearchPage>(find.byType(M3SearchPage)).onPushDetail!(
        const Scaffold(body: Text('Result page')));
    await settle(tester);
    expect(find.text('Result page').hitTestable(), findsOneWidget);
    await back(tester);
    expect(find.byType(M3SearchPage).hitTestable(), findsOneWidget);
    expect(tester.widget<TextField>(field()).controller!.text, 'song');
  });

  testWidgets('landing does not take the keyboard from the field',
      (tester) async {
    await show(tester);
    await tester.tap(find.bySemanticsLabel('Search').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.showKeyboard(field());
    await settle(tester);
    expect(ShellPageTracker.canPop.value, isTrue, reason: 'it has landed');
    expect(tester.testTextInput.isVisible, isTrue);
    expect(
        tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus,
        isTrue);
  });
}
