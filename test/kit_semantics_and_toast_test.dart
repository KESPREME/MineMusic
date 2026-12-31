import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/providers/theme_provider.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';
import 'package:music_streaming_app/theme/glass_tokens.dart';
import 'package:music_streaming_app/widgets/collection/collection_kit.dart';
import 'package:music_streaming_app/widgets/glass_snackbar.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The shared collection controls can be activated by a screen reader, and a
/// toast sits where it covers neither the rows nor the mini player.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late MusicProvider p;
  late ThemeProvider themes;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    final ready = Completer<void>();
    final original = debugPrint;
    debugPrint = (msg, {wrapWidth}) {
      if (msg != null && msg.contains('Initialization complete') && !ready.isCompleted) ready.complete();
    };
    p = MusicProvider();
    themes = ThemeProvider();
    await ready.future.timeout(const Duration(seconds: 20), onTimeout: () {});
    debugPrint = original;
  });

  tearDown(() async {
    p.setPlayerExpanded(false);
    await themes.switchTheme(AppThemeMode.glassmorphism);
  });

  Widget app(Widget home) => MultiProvider(
        providers: [
          ChangeNotifierProvider<MusicProvider>.value(value: p),
          ChangeNotifierProvider<ThemeProvider>.value(value: themes),
        ],
        child: MaterialApp(theme: GlassTheme.build(AccentColors.peach), home: home),
      );

  group('a screen reader can press', () {
    Future<void> check(WidgetTester tester, Widget control, Pattern label, {bool longPress = false}) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(app(Scaffold(body: Center(child: control))));
      final data = tester.getSemantics(find.bySemanticsLabel(label)).getSemanticsData();
      expect(data.hasAction(SemanticsAction.tap), isTrue, reason: '$label cannot be activated');
      expect(data.hasAction(SemanticsAction.longPress), longPress, reason: '$label long press');
      handle.dispose();
    }

    testWidgets('a pill', (tester) async {
      await check(tester, CollectionPill(label: 'Play', icon: Icons.play_arrow, filled: true, onTap: () {}), 'Play');
    });

    testWidgets('the sort button', (tester) async {
      await check(tester, CollectionSortRow(label: 'Name', onSort: () {}), 'Sort: Name');
    });

    testWidgets('a filter chip', (tester) async {
      await check(
        tester,
        CollectionChips(
            chips: const [CollectionChipData(id: 'a', label: 'All')], selectedId: 'a', onTap: (_) {}),
        'Filter: All',
      );
    });

    Widget row({bool selecting = false}) => CollectionTrackRow(
          track: Track(id: 't', trackName: 'Song', artistName: 'Artist', albumName: 'B', previewUrl: ''),
          current: false,
          playing: false,
          downloaded: false,
          selecting: selecting,
          selected: false,
          last: true,
          onTap: () {},
          onLongPress: () {},
          onOptions: () {},
          onQueue: () {},
          onRemove: () {},
        );

    testWidgets('a song row, with its long press', (tester) async {
      await check(tester, row(), RegExp('^Song, Artist'), longPress: true);
    });

    testWidgets('a song row being selected has no long press', (tester) async {
      await check(tester, row(selecting: true), RegExp('^Song, Artist'));
    });

    testWidgets('a selection action', (tester) async {
      await check(
        tester,
        CollectionSelectionBar(visible: true, actions: [SelectionAction(Icons.add, 'Queue', () {})]),
        'Queue',
      );
    });
  });

  group('a toast', () {
    const size = Size(360, 640);
    const inset = 24.0; // a gesture bar
    // The mini player floating over a pushed page (and, in Material You, over
    // the shell too).
    final pillTop = size.height - GlassTokens.playerBottomInset - GlassTokens.playerPillHeight;

    /// Shows a toast from a page in the shell's shape (a bottom bar [nav] tall),
    /// or from a page of its own, and returns where the bar of it landed.
    Future<Rect> toast(
      WidgetTester tester,
      void Function(BuildContext) show,
      Finder bar, {
      double? nav,
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      const insets = FakeViewPadding(top: 24, bottom: inset);
      tester.view.padding = insets;
      tester.view.viewPadding = insets;
      addTearDown(tester.view.reset);

      Widget page() => Scaffold(
            body: Builder(
              builder: (c) => Center(child: TextButton(onPressed: () => show(c), child: const Text('go'))),
            ),
          );
      await tester.pumpWidget(app(nav == null
          ? page()
          : Scaffold(
              extendBody: true,
              body: Navigator(onGenerateRoute: (_) => MaterialPageRoute<void>(builder: (_) => page())),
              bottomNavigationBar: SafeArea(top: false, child: SizedBox(height: nav, width: double.infinity)),
            )));
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      return tester.getRect(bar);
    }

    void glass(BuildContext c) => showGlassSnackBar(c, 'Added');
    final glassBar = find.byType(GlassSnackBar);
    void collection(BuildContext c) => showCollectionToast(c, 'Added');
    final collectionBar = find.descendant(of: find.byType(SnackBar), matching: find.byType(Material)).first;

    testWidgets('glass, in the shell: on the nav bar, not among the rows', (tester) async {
      const nav = 140.0;
      final r = await toast(tester, glass, glassBar, nav: nav);
      final navTop = size.height - inset - nav;
      expect(r.bottom, lessThanOrEqualTo(navTop));
      expect(r.bottom, greaterThanOrEqualTo(navTop - 24));
    });

    testWidgets('glass, on a pushed page: clear of the mini player', (tester) async {
      final r = await toast(tester, glass, glassBar);
      expect(r.bottom, lessThanOrEqualTo(pillTop));
    });

    testWidgets('glass, over the full player: where it always was', (tester) async {
      p.setPlayerExpanded(true);
      final r = await toast(tester, glass, glassBar);
      expect(r.bottom, size.height - inset - 88);
    });

    testWidgets('Material You, in the shell: its mini player does not cover it', (tester) async {
      await tester.runAsync(() => themes.switchTheme(AppThemeMode.materialYou));
      // That theme's nav bar does not carry the mini player, which floats above.
      final r = await toast(tester, collection, collectionBar, nav: 80);
      expect(r.bottom, lessThanOrEqualTo(pillTop));
    });
  });
}
