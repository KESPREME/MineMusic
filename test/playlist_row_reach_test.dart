import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/core/navigation/root_navigator.dart';
import 'package:music_streaming_app/models/playlist.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/providers/theme_provider.dart';
import 'package:music_streaming_app/screens/user_playlist_screen.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';
import 'package:music_streaming_app/theme/glass_tokens.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The playlist row: the row and its dots are full-size targets, a long press
/// opens the menu, and the last row can be scrolled clear of the nav bar, the
/// pill and the toast.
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

  setUp(() {
    ModalRouteTracker.debugReset();
    for (final pl in List<Playlist>.of(p.userPlaylists)) {
      p.deletePlaylistWithUndo(pl.id);
    }
  });

  const size = Size(360, 640);
  const bar = 48.0; // the system's buttons
  const nav = 140.0; // the nav bar with the pill on it
  const navTop = 640 - bar - nav;

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
  }

  /// The playlist list inside the shell's shape, or ([shell] false) as a page of
  /// its own, with [count] playlists.
  Future<void> show(WidgetTester tester, {bool shell = true, int count = 10, double textScale = 1}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    const insets = FakeViewPadding(top: 24, bottom: bar);
    tester.view.padding = insets;
    tester.view.viewPadding = insets;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      for (var i = 0; i < count; i++) {
        await p.createPlaylistWith(name: 'List ${i.toString().padLeft(2, '0')}');
      }
    });

    Widget list(BuildContext _) => const UserPlaylistScreen();
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<MusicProvider>.value(value: p),
        ChangeNotifierProvider<ThemeProvider>.value(value: themes),
      ],
      child: MaterialApp(
        theme: GlassTheme.build(AccentColors.peach),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: !shell
            ? Builder(builder: list)
            : Scaffold(
                extendBody: true,
                body: Navigator(
                  observers: [ModalRouteTracker.shell],
                  onGenerateRoute: (_) => MaterialPageRoute<void>(builder: list),
                ),
                bottomNavigationBar: const SafeArea(
                  top: false,
                  child: StepAsideForModals(
                    child: ColoredBox(color: Colors.grey, child: SizedBox(height: nav, width: double.infinity)),
                  ),
                ),
              ),
      ),
    ));
    await settle(tester);
  }

  Future<void> toEnd(WidgetTester tester) async {
    final position = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
    for (var i = 0; i < 3; i++) {
      position.jumpTo(position.maxScrollExtent);
      await settle(tester);
    }
  }

  // Sorted by last change: the first one made is the last row.
  final lastRow = find.text('List 00');
  final lastDots = find.byTooltip('More options for List 00');
  final menu = find.text('Delete playlist');

  for (final textScale in [1.0, 1.3]) {
    testWidgets('the last row scrolls clear of the nav bar, text $textScale', (tester) async {
      await show(tester, textScale: textScale);
      await toEnd(tester);
      expect(tester.getRect(lastDots).bottom, lessThanOrEqualTo(navTop));
      expect(lastRow.hitTestable(), findsOneWidget);
      expect(lastDots.hitTestable(), findsOneWidget);

      final dots = tester.getSize(lastDots);
      expect(dots.width, greaterThanOrEqualTo(48));
      expect(dots.height, greaterThanOrEqualTo(48));

      await tester.tap(lastDots);
      await settle(tester);
      expect(menu, findsOneWidget, reason: 'the dots open the menu');
      await tester.tapAt(const Offset(20, 30));
      await settle(tester);

      await tester.longPress(lastRow);
      await settle(tester);
      expect(menu, findsOneWidget, reason: 'so does a long press');
    });
  }

  testWidgets('a screen reader can open the row and its menu', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, count: 1);
    final node = tester.getSemantics(find.bySemanticsLabel(RegExp('^List 00, ')));
    final data = node.getSemanticsData();
    expect(data.hasAction(SemanticsAction.tap), isTrue, reason: 'the row opens');
    expect(data.hasAction(SemanticsAction.longPress), isTrue, reason: 'and has its menu');
    handle.dispose();
  });

  Future<Rect> deleteLastAndFindToast(WidgetTester tester) async {
    await toEnd(tester);
    await tester.tap(lastDots);
    await settle(tester);
    await tester.ensureVisible(menu);
    await tester.tap(menu);
    await settle(tester);
    // The bar itself, without the clear margin around it.
    return tester.getRect(find.descendant(of: find.byType(SnackBar), matching: find.byType(Material)).first);
  }

  testWidgets('inside the shell the toast sits on the nav bar, not over the rows', (tester) async {
    await show(tester);
    final toast = await deleteLastAndFindToast(tester);
    expect(toast.bottom, lessThanOrEqualTo(navTop), reason: 'covers the nav bar');
    expect(toast.bottom, greaterThanOrEqualTo(navTop - 24), reason: 'floating up among the rows');
    await tester.tap(find.text('Undo'));
    await settle(tester);
    expect(lastRow, findsOneWidget);
  });

  testWidgets('on a page of its own the toast still clears the mini player', (tester) async {
    await show(tester, shell: false);
    final toast = await deleteLastAndFindToast(tester);
    final pillTop = size.height - GlassTokens.playerBottomInset - GlassTokens.playerPillHeight;
    expect(toast.bottom, lessThanOrEqualTo(pillTop));
  });
}
