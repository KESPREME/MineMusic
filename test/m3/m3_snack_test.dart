import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/components/m3_mini_player.dart';
import 'package:music_streaming_app/m3/components/m3_nav_bar.dart';
import 'package:music_streaming_app/m3/components/m3_snack.dart';
import 'package:music_streaming_app/m3/tokens/m3_haptics.dart';

import 'host.dart';

int _undone = 0;

Widget _button(String label, String message, {bool undo = true}) => Builder(
      builder: (context) => TextButton(
        onPressed: () => showM3Snack(context,
            message: message, onUndo: undo ? () => _undone++ : null),
        child: Text(label),
      ),
    );

Widget _page({String message = 'Removed from queue', bool undo = true}) =>
    Scaffold(
      body: Column(children: [
        _button('remove', message, undo: undo),
        _button('again', 'Added to queue', undo: undo),
      ]),
    );

Widget _stack() => M3BottomStack(
      body: _page(
          message: 'A long title of a song that was just taken off the queue'),
      mini: M3MiniPlayer(
        title: 'Song',
        artist: 'Artist',
        playing: false,
        cover: const SizedBox(),
      ),
      nav: M3NavBar(
        destinations: const [
          M3NavDestination(
              icon: Icons.home, selectedIcon: Icons.home, label: 'Home'),
        ],
        selectedIndex: 0,
        onSelected: (_) {},
      ),
    );

void main() {
  final felt = <M3Haptic>[];
  setUp(() {
    _undone = 0;
    felt.clear();
    M3Haptics.perform = felt.add;
  });
  tearDown(M3Haptics.debugReset);

  testWidgets('says what happened and undoes it', (tester) async {
    await pumpHost(tester, _page());
    await tester.tap(find.text('remove'));
    await tester.pumpAndSettle();
    expect(find.text('Removed from queue'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(_undone, 1);
    expect(felt, [M3Haptic.commit]);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('has no action when nothing can be undone', (tester) async {
    await pumpHost(tester, _page(undo: false));
    await tester.tap(find.text('remove'));
    await tester.pumpAndSettle();
    expect(find.text('Undo'), findsNothing);
  });

  testWidgets('a new one replaces the old at once', (tester) async {
    await pumpHost(tester, _page());
    await tester.tap(find.text('remove'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('again'));
    await tester.pumpAndSettle();
    expect(find.text('Removed from queue'), findsNothing);
    expect(find.text('Added to queue'), findsOneWidget);
  });

  testWidgets('leaves by itself, action or not', (tester) async {
    await pumpHost(tester, _page());
    await tester.tap(find.text('remove'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('sits above the mini player and the nav bar', (tester) async {
    for (final scale in [1.0, 1.3]) {
      await pumpHost(tester, _stack(), bottom: 24, textScale: scale);
      await tester.tap(find.text('remove'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final snack = tester.getRect(find
          .descendant(
              of: find.byType(SnackBar), matching: find.byType(Material))
          .first);
      expect(snack.bottom,
          lessThanOrEqualTo(tester.getRect(find.byType(M3MiniPlayer)).top));
      expect(find.byType(SnackBar), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }
  });
}
