import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:music_streaming_app/providers/accent_controller.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/providers/theme_provider.dart';
import 'package:music_streaming_app/screens/library_screen.dart';
import 'package:music_streaming_app/widgets/stagger_in.dart';

import 'library_screen_parity_test.dart' show FakeLibraryMusicProvider;

/// The Library's cards stagger in once per data set (docs/PLAN-motion-120fps.md
/// 3.6). A lazy grid builds a card again every time it scrolls back into view,
/// and that card must simply be there, not blank for up to 320 ms and then fade.
/// A tab switch is a new data set and staggers again, with no sliver-wide fade
/// stacked on top of the per-card one.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeLibraryMusicProvider music;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    music = FakeLibraryMusicProvider();
    for (var i = 0; i < 40; i++) {
      await music.createPlaylist('P$i');
    }
  });

  Future<void> pumpLibrary(WidgetTester tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AccentController>.value(value: AccentController()),
        ChangeNotifierProvider<MusicProvider>.value(value: music),
        ChangeNotifierProvider<ThemeProvider>.value(value: ThemeProvider()),
      ],
      child: const MaterialApp(home: LibraryScreen()),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
  }

  /// The opacity of the entrance around the card titled [name], or null when no
  /// such card is built.
  double? entrance(WidgetTester tester, String name) {
    final stagger = find.ancestor(of: find.text(name), matching: find.byType(StaggerIn));
    if (stagger.evaluate().isEmpty) return null;
    final fade = find.descendant(of: stagger, matching: find.byType(FadeTransition)).first;
    return tester.widget<FadeTransition>(fade).opacity.value;
  }

  ScrollPosition position(WidgetTester tester) => tester
      .state<ScrollableState>(
        find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable)).first,
      )
      .position;

  Future<void> openPlaylists(WidgetTester tester) async {
    await tester.tap(find.text('Playlists'));
    await tester.pump();
  }

  /// Past the longest delay (8 x 40 ms) and the 320 ms fade; two pumps because
  /// a timer fired inside the first starts its ticker on the frame after it.
  Future<void> settle(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('a card that scrolls out and back in is there at once, not replayed', (tester) async {
    await pumpLibrary(tester);
    await openPlaylists(tester);
    expect(entrance(tester, 'P0'), 0.0, reason: 'a new data set staggers in');
    await settle(tester);
    expect(entrance(tester, 'P0'), 1.0);

    position(tester).jumpTo(position(tester).maxScrollExtent);
    await tester.pump();
    expect(find.text('P0'), findsNothing, reason: 'P0 left the lazy grid');

    position(tester).jumpTo(0);
    await tester.pump();
    expect(find.text('P0'), findsOneWidget);
    expect(entrance(tester, 'P0'), 1.0, reason: 'P0 re-entered: no blank, no fade');
  });

  testWidgets('a card first scrolled into view after the entrance is there at once', (tester) async {
    await pumpLibrary(tester);
    await openPlaylists(tester);
    await settle(tester);
    expect(entrance(tester, 'P20'), isNull, reason: 'P20 is far below the fold');

    // Down the grid a screenful at a time, until the lazy grid builds P20.
    var offset = 0.0;
    while (find.text('P20').evaluate().isEmpty) {
      offset += 300;
      expect(offset, lessThan(position(tester).maxScrollExtent), reason: 'P20 is in the grid');
      position(tester).jumpTo(offset);
      await tester.pump();
    }
    expect(entrance(tester, 'P20'), 1.0, reason: 'delayed up to 320 ms and blank until then, today');
  });

  testWidgets('a tab switch is a new data set: its cards stagger in again', (tester) async {
    await pumpLibrary(tester);
    await openPlaylists(tester);
    await settle(tester);
    expect(entrance(tester, 'P0'), 1.0);

    await tester.tap(find.text('All'));
    await tester.pump();
    await settle(tester);

    await openPlaylists(tester);
    expect(entrance(tester, 'P0'), 0.0, reason: 'the playlists are a new data set again');
    await settle(tester);
    expect(entrance(tester, 'P0'), 1.0);
  });

  testWidgets('a tab switch has one fade, the cards\' own, not a sliver-wide one on top', (tester) async {
    await pumpLibrary(tester);
    expect(find.byType(SliverFadeTransition), findsNothing, reason: 'All tab');
    await openPlaylists(tester);
    expect(find.byType(SliverFadeTransition), findsNothing, reason: 'Playlists tab, mid-entrance');
    await settle(tester);
    expect(find.byType(SliverFadeTransition), findsNothing, reason: 'Playlists tab, settled');
  });
}
