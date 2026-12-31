// A page over the shell has the mini player floating on its foot, and must end
// above it.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/core/navigation/root_navigator.dart';
import 'package:music_streaming_app/m3/components/m3_mini_player.dart';
import 'package:music_streaming_app/m3/pages/detail/m3_detail_frame.dart';
import 'package:music_streaming_app/m3/pages/m3_page.dart';
import 'package:music_streaming_app/m3/player/m3_mini_host.dart';
import 'package:music_streaming_app/m3/theme/m3_theme.dart';
import 'package:music_streaming_app/m3/tokens/m3_color.dart';

const _system = 34.0;
const _mini = Key('mini');
const _end = Key('end');

final _playing = ValueNotifier<bool>(true);

Widget _app({double scale = 1}) => MaterialApp(
      navigatorKey: rootNavigatorKey,
      navigatorObservers: [AppRouteObserver.instance],
      theme: M3Theme.build(
          scheme: schemeFromSeed(M3Color.fallbackSeed, Brightness.dark),
          black: false),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: Stack(children: [
          child!,
          ValueListenableBuilder<bool>(
            valueListenable: _playing,
            builder: (context, playing, _) => playing
                ? Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: SafeArea(
                      top: false,
                      child: M3MiniAtFoot(
                        child: Material(
                          type: MaterialType.transparency,
                          child: M3MiniPlayer(
                            key: _mini,
                            title: 'Song',
                            artist: 'Artist',
                            playing: false,
                            cover: const ColoredBox(color: Colors.black),
                          ),
                        ),
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ]),
      ),
      home: const Scaffold(body: Text('shell')),
    );

Widget _page() => const M3Page(title: 'Settings', slivers: [
      SliverToBoxAdapter(child: SizedBox(height: 1500)),
      SliverToBoxAdapter(child: SizedBox(key: _end, height: 20)),
    ]);

Future<void> _open(WidgetTester tester, Widget page,
    {NavigatorState? on}) async {
  (on ?? rootNavigatorKey.currentState!)
      .push(MaterialPageRoute<void>(builder: (_) => page));
  await tester.pumpAndSettle();
}

Future<void> _toEnd(WidgetTester tester) async {
  final scroll = tester.state<ScrollableState>(find.byType(Scrollable).last);
  scroll.position.jumpTo(scroll.position.maxScrollExtent);
  await tester.pumpAndSettle();
}

/// What the page sees as covered at its foot.
double _covered(WidgetTester tester) =>
    MediaQuery.paddingOf(tester.element(find.byType(CustomScrollView))).bottom;

void main() {
  setUp(() {
    _playing.value = true;
    AppRouteObserver.instance.isAtRoot.value = true;
  });

  void view(WidgetTester tester, {double keyboard = 0}) {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    tester.view.padding =
        FakeViewPadding(bottom: keyboard > 0 ? 0 : _system);
    tester.view.viewPadding = const FakeViewPadding(bottom: _system);
    tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
    addTearDown(tester.view.reset);
  }

  for (final scale in [1.0, 2.0]) {
    testWidgets('the height it is taken to have is its height, at $scale',
        (tester) async {
      view(tester);
      await tester.pumpWidget(_app(scale: scale));
      await _open(tester, _page());
      expect(M3MiniPlayer.heightFor(tester.element(find.byKey(_mini))),
          moreOrLessEquals(tester.getSize(find.byKey(_mini)).height,
              epsilon: 1));
    });
  }

  testWidgets('a page over the shell ends above the mini player',
      (tester) async {
    view(tester);
    await tester.pumpWidget(_app());
    await _open(tester, _page());
    await _toEnd(tester);
    expect(tester.getBottomLeft(find.byKey(_end)).dy,
        lessThanOrEqualTo(tester.getTopLeft(find.byKey(_mini)).dy));
  });

  testWidgets('its floating button clears the mini player too', (tester) async {
    view(tester);
    await tester.pumpWidget(_app());
    await _open(
        tester,
        M3ClearOfMini(
            child: Scaffold(
                floatingActionButton:
                    FloatingActionButton(onPressed: () {}))));
    expect(tester.getBottomLeft(find.byType(FloatingActionButton)).dy,
        lessThanOrEqualTo(tester.getTopLeft(find.byKey(_mini)).dy));
  });

  testWidgets('frames inside frames add it once', (tester) async {
    view(tester);
    await tester.pumpWidget(_app());
    await _open(tester, M3ClearOfMini(child: _page()));
    final height = tester.getSize(find.byKey(_mini)).height;
    expect(_covered(tester), moreOrLessEquals(_system + height, epsilon: 1));
  });

  testWidgets('nothing while the keyboard is up', (tester) async {
    view(tester, keyboard: 300);
    await tester.pumpWidget(_app());
    await _open(tester, _page());
    expect(_covered(tester), 0);
  });

  testWidgets('follows the mini player coming and going', (tester) async {
    view(tester);
    _playing.value = false;
    await tester.pumpWidget(_app());
    await _open(tester, _page());
    expect(_covered(tester), _system);
    _playing.value = true;
    await tester.pumpAndSettle();
    expect(_covered(tester), greaterThan(_system + 50));
    _playing.value = false;
    await tester.pumpAndSettle();
    expect(_covered(tester), _system);
  });

  testWidgets('does not jump while the page slides in or out', (tester) async {
    view(tester);
    await tester.pumpWidget(_app());
    await tester.pump();
    rootNavigatorKey.currentState!
        .push(MaterialPageRoute<void>(builder: (_) => _page()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    final first = _covered(tester);
    expect(first, greaterThan(_system + 50));
    await tester.pumpAndSettle();
    expect(_covered(tester), first);
    rootNavigatorKey.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(_covered(tester), first);
    await tester.pumpAndSettle();
  });

  testWidgets('a page inside the shell is left as it was', (tester) async {
    view(tester);
    final shell = GlobalKey<NavigatorState>();
    await tester.pumpWidget(_app());
    await _open(
        tester,
        Navigator(
            key: shell,
            onGenerateRoute: (_) =>
                MaterialPageRoute<void>(builder: (_) => const Scaffold())));
    await _open(tester, _page(), on: shell.currentState);
    expect(_covered(tester), _system);
  });

  testWidgets('a detail page over the shell ends above it too', (tester) async {
    view(tester);
    await tester.pumpWidget(_app());
    await _open(
        tester,
        M3DetailFrame(
          title: 'Album',
          cover: const ColoredBox(color: Colors.black),
          floating: const SizedBox(key: Key('floating'), height: 20),
          slivers: const [
            SliverToBoxAdapter(child: SizedBox(height: 900)),
            SliverToBoxAdapter(child: SizedBox(key: _end, height: 20)),
          ],
        ));
    final top = tester.getTopLeft(find.byKey(_mini)).dy;
    expect(tester.getBottomLeft(find.byKey(const Key('floating'))).dy,
        lessThanOrEqualTo(top));
    await _toEnd(tester);
    expect(
        tester.getBottomLeft(find.byKey(_end)).dy, lessThanOrEqualTo(top));
  });
}
