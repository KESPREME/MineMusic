// Batch 4a: the letter that stands for a missing cover, and the glass bar over
// a page that was opened from search.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lgw;
import 'package:music_streaming_app/m3/components/m3_initial_art.dart';
import 'package:music_streaming_app/widgets/themed_nav_bar.dart';

import 'host.dart';

void main() {
  Future<Color> art(WidgetTester tester, String text) async {
    await pumpHost(
        tester,
        Center(
            child: SizedBox.square(
                dimension: 48, child: M3InitialArt(text: text))));
    final fill = find.descendant(
        of: find.byType(M3InitialArt), matching: find.byType(ColoredBox));
    expect(tester.getSize(fill), const Size(48, 48));
    return tester.widget<ColoredBox>(fill).color;
  }

  testWidgets('its initials, and a tone that stays with the name',
      (tester) async {
    final first = await art(tester, '  (the) river');
    expect(find.text('TR'), findsOneWidget);
    expect(await art(tester, '  (the) river'), first);

    final tones = <Color>{};
    for (var i = 0; i < 12; i++) {
      tones.add(await art(tester, 'Song $i'));
    }
    expect(tones.length, 3);
  });

  testWidgets('a name in another script, and no letters at all',
      (tester) async {
    await art(tester, '\u0915\u093f\u0924\u093e\u092c');
    expect(find.text('\u0915\u093f'), findsOneWidget);
    await art(tester, '...');
    expect(find.byIcon(Icons.music_note_rounded), findsOneWidget);
  });

  for (final lit in [false, true]) {
    testWidgets('glass bar over a page from search, search lit $lit',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          bottomNavigationBar: ThemedNavBar(
            currentIndex: 0,
            onTap: (_) {},
            searchLit: lit,
            items: const [
              BottomNavigationBarItem(icon: Icon(Icons.home), label: 'Home'),
              BottomNavigationBarItem(
                  icon: Icon(Icons.explore), label: 'Explore'),
            ],
          ),
        ),
      ));
      await tester.pump(const Duration(seconds: 1));
      final bar = tester.widget<lgw.GlassTabBar>(find.byType(lgw.GlassTabBar));
      expect(bar.showIndicator, !lit);
      final search = bar.trailingButton!.icon as Icon;
      if (lit) {
        expect(search.color, isNotNull);
        expect(bar.selectedIconColor, bar.unselectedIconColor);
        expect(bar.selectedLabelColor, bar.unselectedLabelColor);
      } else {
        expect(search.color, isNull);
        expect(bar.selectedIconColor, isNot(bar.unselectedIconColor));
      }
    });
  }
}
