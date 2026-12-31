// Between the mini player and the nav bar the ground is the bar's own: no strip
// of the page shows there, and nothing of the ground stays when the player goes.

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/core/navigation/root_navigator.dart';
import 'package:music_streaming_app/m3/components/m3_mini_player.dart';
import 'package:music_streaming_app/m3/components/m3_nav_bar.dart';
import 'package:music_streaming_app/m3/player/m3_mini_bar.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/mini_player_visibility.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../muzo_enhancements_test.dart' show MockMusicProvider;
import 'host.dart';

const _destinations = [
  M3NavDestination(
      icon: Icons.home_outlined, selectedIcon: Icons.home, label: 'Home'),
  M3NavDestination(
      icon: Icons.library_music_outlined,
      selectedIcon: Icons.library_music,
      label: 'Library'),
];

/// The page: nothing else is this colour.
const _page = Color(0xFFFF0000);

final _shot = GlobalKey();
var _taps = 0;

Widget _player() => M3MiniPlayer(
      title: 'Song',
      artist: 'Artist',
      playing: true,
      cover: const ColoredBox(color: Colors.orange),
      onPlayPause: () {},
      onNext: () {},
    );

Widget _stack({Widget? mini}) => RepaintBoundary(
      key: _shot,
      child: M3BottomStack(
        mini: mini == null ? null : StepAsideForModals(child: mini),
        nav: StepAsideForModals(
          child: M3NavBar(
            destinations: _destinations,
            selectedIndex: 0,
            onSelected: (_) {},
            onSearch: () {},
          ),
        ),
        body: ListView.builder(
          padding: EdgeInsets.zero,
          itemCount: 40,
          itemBuilder: (_, __) => GestureDetector(
            onTap: () => _taps++,
            child: const ColoredBox(color: _page, child: SizedBox(height: 56)),
          ),
        ),
      ),
    );

Future<Color> _pixel(WidgetTester tester, double x, double y) async {
  final boundary =
      _shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  return (await tester.runAsync(() async {
    final image = await boundary.toImage();
    final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    final i = (y.floor() * image.width + x.floor()) * 4;
    image.dispose();
    return Color.fromARGB(data.getUint8(i + 3), data.getUint8(i),
        data.getUint8(i + 1), data.getUint8(i + 2));
  }))!;
}

double _bar(WidgetTester tester) =>
    tester.getRect(find.byType(M3NavBar)).top;

Color _barColour(WidgetTester tester) =>
    Theme.of(tester.element(find.byType(M3NavBar)))
        .colorScheme
        .surfaceContainer;

/// Under the middle of the mini player, under its two rounded corners and
/// beside it: all just above the bar.
List<Offset> _strip(WidgetTester tester) => [
      for (final x in [2.0, 10.0, 180.0, 350.0, 358.0])
        Offset(x, _bar(tester) - 4),
      Offset(10, _bar(tester) - 10),
    ];

Future<void> _expectGround(WidgetTester tester, {String? reason}) async {
  for (final at in _strip(tester)) {
    expect(await _pixel(tester, at.dx, at.dy), _barColour(tester),
        reason: '${reason ?? 'ground'} at $at');
  }
}

Future<void> _expectPage(WidgetTester tester, {String? reason}) async {
  for (final x in [2.0, 180.0, 358.0]) {
    expect(await _pixel(tester, x, _bar(tester) - 4), _page,
        reason: '${reason ?? 'page'} at x $x');
  }
}

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized()
        .defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('dev.fluttercommunity.plus/connectivity_status'),
            (call) async => null);
  });
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    MiniPlayerVisibility.instance.debugReset();
    ModalRouteTracker.debugReset();
    _taps = 0;
  });

  testWidgets('no strip of the page shows under the mini player',
      (tester) async {
    await pumpHost(tester, _stack(mini: _player()), bottom: 24);
    await tester.pumpAndSettle();
    await _expectGround(tester);
    // It floats: over its ground the page goes on beside it.
    final mini = tester.getRect(find.byType(M3MiniPlayer));
    expect(await _pixel(tester, 2, mini.top + 4), _page);

    // With no mini player there is no ground for it.
    await pumpHost(tester, _stack(), bottom: 24);
    await tester.pumpAndSettle();
    await _expectPage(tester, reason: 'no mini player');
  });

  testWidgets('the ground folds away with the mini player and comes back',
      (tester) async {
    await pumpHost(tester, _stack(mini: _player()), bottom: 24);
    await tester.pumpAndSettle();
    await _expectGround(tester);

    await tester.dragFrom(const Offset(180, 200), const Offset(0, -300));
    await tester.pumpAndSettle();
    await _expectPage(tester, reason: 'folded');

    await tester.dragFrom(const Offset(180, 200), const Offset(0, 100));
    await tester.pumpAndSettle();
    await _expectGround(tester, reason: 'unfolded');
  });

  testWidgets('the ground is the bar\'s to the finger too', (tester) async {
    await pumpHost(tester, _stack(mini: _player()), bottom: 24);
    await tester.pumpAndSettle();
    await tester.tapAt(Offset(180, _bar(tester) - 4));
    await tester.pump();
    expect(_taps, 0);
  });

  testWidgets('a sheet takes the ground away with the bar', (tester) async {
    await pumpHost(tester, _stack(mini: _player()), bottom: 24);
    await tester.pumpAndSettle();
    await _expectGround(tester);
    final y = _bar(tester) - 4;

    final popup = DialogRoute<void>(
        context: tester.element(find.byType(M3NavBar)),
        builder: (_) => const SizedBox.shrink());
    ModalRouteTracker.shell.didPush(popup, null);
    await tester.pumpAndSettle();
    expect(await _pixel(tester, 180, y), _page);
    await tester.tapAt(Offset(180, y));
    await tester.pump();
    expect(_taps, 1, reason: 'nothing of the bar is left to take the tap');
    ModalRouteTracker.shell.didPop(popup, null);
    await tester.pumpAndSettle();
    await _expectGround(tester, reason: 'back');
  });

  testWidgets('swiped down, the ground goes down with it and then for good',
      (tester) async {
    final music = (await tester.runAsync(() async => MockMusicProvider(
        initialTrack: Track(
          id: 'one',
          trackName: 'Song',
          artistName: 'Artist',
          albumName: 'Record',
          previewUrl: '',
          albumArtUrl: '',
        ),
        playing: true)))!;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      music.dispose();
    });
    Widget app({required bool mini}) =>
        ChangeNotifierProvider<MusicProvider>.value(
          value: music,
          child: _stack(mini: mini ? const M3MiniBar() : null),
        );
    await pumpHost(tester, app(mini: true), bottom: 24);
    await tester.pumpAndSettle();
    await _expectGround(tester);
    final bar = _bar(tester);
    final foot = tester.getRect(find.byType(M3MiniPlayer)).bottom - 8;

    final finger = await tester
        .startGesture(tester.getCenter(find.byType(M3MiniPlayer)));
    await finger.moveBy(const Offset(0, 20));
    // The first move only tells the gesture apart.
    await finger.moveBy(const Offset(0, 24));
    await tester.pump();
    // The ground began a corner above the foot of the strip.
    expect(await _pixel(tester, 2, foot - 16), _page,
        reason: 'where the ground stood');
    expect(await _pixel(tester, 2, bar - 2), _barColour(tester));

    await finger.moveBy(const Offset(0, 60));
    await finger.up();
    await tester.pumpAndSettle();
    expect(MiniPlayerVisibility.instance.dismissed, isTrue);
    await pumpHost(tester, app(mini: false), bottom: 24);
    await tester.pumpAndSettle();
    await _expectPage(tester, reason: 'dismissed');
    MiniPlayerVisibility.instance.debugReset();
  });
}
